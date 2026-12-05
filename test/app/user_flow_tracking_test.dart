import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:team_frontend/app/router.dart';
import 'package:team_frontend/app/user_flow_tracking.dart';
import 'package:team_frontend/app/user_routes.dart';
import 'package:team_frontend/core/analytics/event_tracker.dart';
import 'package:team_frontend/core/location/location_repository.dart';
import 'package:team_frontend/core/theme/app_theme.dart';
import 'package:team_frontend/core/utils/geo.dart';
import 'package:team_frontend/features/admin_spaces/data/admin_space_repository.dart';
import 'package:team_frontend/features/admin_spaces/data/mock_admin_space_repository.dart';
import 'package:team_frontend/features/admin_spaces/viewmodels/admin_space_list_view_model.dart';
import 'package:team_frontend/features/directions/data/directions_repository.dart';
import 'package:team_frontend/features/directions/viewmodels/directions_view_model.dart';
import 'package:team_frontend/features/feedback/data/feedback_repository.dart';
import 'package:team_frontend/features/search/data/search_repository.dart';
import 'package:team_frontend/features/search/models/origin.dart';

import '../fakes/fake_directions_repository.dart';
import '../fakes/fake_feedback_repository.dart';
import '../fakes/fake_location_repository.dart';
import '../fakes/fake_search_repository.dart';
import '../fakes/sample_space.dart';

void main() {
  late List<Map<String, Object?>> events;

  EventTracker newTracker() {
    final tracker = EventTracker(
      send: (batch) async => events.addAll(batch),
      flushDelay: Duration.zero,
    );
    addTearDown(tracker.dispose);
    return tracker;
  }

  setUp(() => events = []);

  List<(String, String)> namesAndRoutes() => [
    for (final e in events) (e['name']! as String, e['route']! as String),
  ];

  Future<GoRouter> pumpAt(WidgetTester tester, String location, {LocationRepository? locationRepository}) async {
    final adminSpaces = MockAdminSpaceRepository();
    final router = createRouter(initialLocation: location, tracker: newTracker());
    addTearDown(router.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AdminSpaceRepository>.value(value: adminSpaces),
          ChangeNotifierProvider<AdminSpaceListViewModel>(
            create: (_) => AdminSpaceListViewModel(adminSpaces)..load(),
          ),
          Provider<SearchRepository>.value(
            value: FakeSearchRepository(buildings: const [engineering, centralLibrary]),
          ),
          Provider<LocationRepository>.value(
            value: locationRepository ?? FakeLocationRepository(failure: LocationFailure.permissionDenied),
          ),
          Provider<DirectionsRepository>.value(value: FakeDirectionsRepository()),
          Provider<FeedbackRepository>.value(value: FakeFeedbackRepository()),
        ],
        child: MaterialApp.router(theme: AppTheme.light, routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets('시작 화면에서 목적을 고르면 화면 전환과 검색 단계, 위치 조회 시작과 결과를 순서대로 남긴다', (tester) async {
    await pumpAt(tester, AppRoutes.start);

    await tester.tap(find.text('개인 작업'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('현재 위치'));
    await tester.pumpAndSettle();

    expect(namesAndRoutes(), [
      ('page_view', '/'),
      ('search_started', '/'),
      ('page_view', '/search'),
      ('search_step_viewed', '/search'),
      ('location_request_started', '/search'),
      ('location_requested', '/search'),
      ('page_view', '/search/building'),
    ]);
    expect(events[1]['properties'], {'purpose': 'solo'});
    expect(events[3]['properties'], {'step': 'origin', 'entry': 'funnel'});
    expect(events[4]['properties'], isEmpty);
    expect(events[5]['properties'], {'result': 'unavailable', 'reason': 'permissionDenied', 'duration_ms': isA<int>()});
    expect(events.map((e) => e['seq']), [0, 1, 2, 3, 4, 5, 6]);
  });

  testWidgets('위치를 찾으면 실패 사유 없이 결과와 걸린 시간을 남긴다', (tester) async {
    final location = FakeLocationRepository(
      fix: const LocationFix(point: GeoPoint(37.2465, 127.0805), accuracyMeters: 12),
    );
    await pumpAt(tester, AppRoutes.start, locationRepository: location);

    await tester.tap(find.text('개인 작업'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('현재 위치'));
    await tester.pumpAndSettle();

    final requested = events.singleWhere((e) => e['name'] == 'location_requested');
    expect(requested['properties'], {'result': 'located', 'duration_ms': isA<int>()});
  });

  testWidgets('위치 조회 결과가 나오기 전에는 시작만 남긴다', (tester) async {
    final location = FakeLocationRepository()..pending = Completer<void>().future;
    await pumpAt(tester, AppRoutes.start, locationRepository: location);

    await tester.tap(find.text('개인 작업'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('현재 위치'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final names = [for (final e in events) e['name']];
    expect(names, contains('location_request_started'));
    expect(names, isNot(contains('location_requested')));
  });

  testWidgets('출발 건물을 고르고 돌아오면 다음 단계를 검색 화면 경로로 남긴다', (tester) async {
    await pumpAt(tester, AppRoutes.start);
    await tester.tap(find.text('개인 작업'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('건물 선택'));
    await tester.pumpAndSettle();
    events.clear();

    await tester.tap(find.text('공학관'));
    await tester.pumpAndSettle();

    expect(namesAndRoutes(), [('page_view', '/search'), ('search_step_viewed', '/search')]);
    expect(events[1]['properties'], {'step': 'headcount', 'entry': 'funnel'});
  });

  testWidgets('공유 링크로 들어오면 경로 템플릿과 공간 id를 남기고 복구한 후보를 남긴다', (tester) async {
    await pumpAt(tester, AppRoutes.restoreSpace('7'));

    expect(namesAndRoutes(), [
      ('page_view', '/spaces/:spaceId'),
      ('candidate_viewed', '/spaces/:spaceId'),
    ]);
    expect(events[0]['properties'], {'space_id': '7'});
    expect(events[1]['properties'], {'space_id': '7', 'rank': 1, 'total': 1, 'entry': 'restore'});
  });

  testWidgets('관리자 화면은 남기지 않는다', (tester) async {
    await pumpAt(tester, AppRoutes.adminSpaces);

    expect(events, isEmpty);
  });

  testWidgets('후기를 별점만 등록하면 본문 없이 등록했다고 남긴다', (tester) async {
    final router = await pumpAt(tester, AppRoutes.start);
    events.clear();

    router.push(AppRoutes.review, extra: DirectionsArgs(space: sampleCandidate(3)));
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('4점'));
    await tester.pump();
    await tester.tap(find.text('다음'));
    await tester.pump();
    await tester.tap(find.text('후기 없이 별점만 등록'));
    await tester.pumpAndSettle();

    expect(namesAndRoutes(), [
      ('page_view', '/directions/review'),
      ('review_submitted', '/directions/review'),
      ('page_view', '/done'),
    ]);
    expect(events[1]['properties'], {'space_id': '3', 'rating': 4, 'has_text': false});
  });

  testWidgets('길찾기 진입, 단계 전환, 화면이 보이는 동안의 heartbeat를 남긴다', (tester) async {
    final vm = DirectionsViewModel(
      directionsRepository: FakeDirectionsRepository(),
      locationRepository: FakeLocationRepository(),
      origin: const BuildingOrigin(engineering),
      destination: sampleCandidate(5),
    );
    addTearDown(vm.dispose);
    final tracker = newTracker();

    await tester.pumpWidget(
      DirectionsTracking(
        tracker: tracker,
        viewModel: vm,
        originType: originType(const BuildingOrigin(engineering)),
        child: const SizedBox(),
      ),
    );
    vm.arriveAtBuilding();
    vm.startUsing();
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));

    expect(events.map((e) => e['name']), [
      'directions_started',
      'directions_stage_changed',
      'directions_stage_changed',
      'directions_heartbeat',
    ]);
    expect(events.map((e) => e['properties']), [
      {'space_id': '5', 'origin_type': 'building'},
      {'space_id': '5', 'from': 'moving', 'to': 'inBuilding'},
      {'space_id': '5', 'from': 'inBuilding', 'to': 'inUse'},
      {'space_id': '5', 'stage': 'inUse'},
    ]);
  });
}
