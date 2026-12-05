import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:team_frontend/core/widgets/app_button.dart';
import 'package:team_frontend/core/location/location_repository.dart';
import 'package:team_frontend/core/models/purpose.dart';
import 'package:team_frontend/core/utils/geo.dart';
import 'package:team_frontend/features/search/models/search_condition.dart';
import 'package:team_frontend/features/search/models/search_result.dart';
import 'package:team_frontend/features/search/viewmodels/search_flow_view_model.dart';
import 'package:team_frontend/features/search/views/search_steps_page.dart';

import '../../../helpers/pump_test_app.dart';
import '../../../fakes/fake_location_repository.dart';
import '../../../fakes/fake_search_repository.dart';
import '../../../fakes/sample_space.dart';

void main() {
  late FakeLocationRepository location;
  late SearchFlowViewModel vm;
  bool? chooseBuildingUnavailable;
  SearchResult? searched;
  var exited = 0;

  setUp(() {
    location = FakeLocationRepository(
      fix: LocationFix(point: engineering.point, accuracyMeters: 20),
    );
    vm = SearchFlowViewModel(
      searchRepository: FakeSearchRepository(
        buildings: const [engineering, centralLibrary],
        onSearch: (_) => [1, 2],
      ),
      locationRepository: location,
    )..startWithPurpose(Purpose.solo);
    chooseBuildingUnavailable = null;
    searched = null;
    exited = 0;
  });

  /// [chooseCurrentLocation]이면 출발점 단계에서 '현재 위치에서 출발'까지 누른다.
  Future<void> pumpPage(WidgetTester tester, {bool chooseCurrentLocation = true}) async {
    await tester.pumpTestApp(
      SearchStepsPage(
        viewModel: vm,
        onExit: () => exited++,
        onChooseBuilding: ({required bool locationUnavailable}) =>
            chooseBuildingUnavailable = locationUnavailable,
        onSearched: (r) => searched = r,
      ),
    );
    await tester.pumpAndSettle();
    if (chooseCurrentLocation) {
      await tester.tap(find.text('현재 위치'));
      await tester.pumpAndSettle();
    }
  }

  AppButton cta(WidgetTester tester, String label) =>
      tester.widget<AppButton>(find.widgetWithText(AppButton, label));

  testWidgets('들어오면 위치를 조회하지 않고 현재 위치와 건물 선택을 함께 보여준다', (tester) async {
    await pumpPage(tester, chooseCurrentLocation: false);

    expect(find.text('어디서 출발할까요?'), findsOneWidget);
    expect(find.text('현재 위치'), findsOneWidget);
    expect(find.text('건물 선택'), findsOneWidget);
    expect(location.locateCount, 0);
    expect(cta(tester, '다음').onPressed, isNull);
  });

  testWidgets('건물 선택은 위치를 조회하지 않고 US-03을 연다', (tester) async {
    await pumpPage(tester, chooseCurrentLocation: false);

    await tester.tap(find.text('건물 선택'));

    expect(chooseBuildingUnavailable, isFalse);
    expect(location.locateCount, 0);
  });

  testWidgets('위치를 얻으면 가장 가까운 건물 카드를 보여준다', (tester) async {
    await pumpPage(tester);

    expect(location.locateCount, 1);
    expect(find.text('공학관 앞 · 정확도 ±20m'), findsOneWidget);
    expect(cta(tester, '이 위치에서 시작').onPressed, isNotNull);
  });

  testWidgets('가까운 건물이 없으면 건물 이름 없이 현재 위치 카드를 보여준다', (tester) async {
    // 공학관에서 북쪽으로 약 390m
    location.fix = const LocationFix(point: GeoPoint(37.2500, 127.0802), accuracyMeters: 20);

    await pumpPage(tester);

    expect(find.text('현재 위치 · 정확도 ±20m'), findsOneWidget);
    expect(find.textContaining('공학관'), findsNothing);
    expect(cta(tester, '이 위치에서 시작').onPressed, isNotNull);
    expect(chooseBuildingUnavailable, isNull);
  });

  testWidgets('위치를 얻었으면 건물 목록이 비어도 US-03으로 보내지 않는다', (tester) async {
    vm = SearchFlowViewModel(searchRepository: FakeSearchRepository(), locationRepository: location)
      ..startWithPurpose(Purpose.solo);

    await pumpPage(tester);

    expect(chooseBuildingUnavailable, isNull);
    expect(find.text('현재 위치 · 정확도 ±20m'), findsOneWidget);
  });

  testWidgets('위치를 못 가져오면 바로 US-03으로 보낸다', (tester) async {
    location.failure = LocationFailure.permissionDenied;

    await pumpPage(tester);

    expect(chooseBuildingUnavailable, isTrue);
    // US-03에서 뒤로 돌아오면 두 선택지와 실패 이유를 다시 보여준다.
    expect(find.text('브라우저에서 위치 권한을 허용해주세요'), findsOneWidget);
    expect(find.text('건물 선택'), findsOneWidget);
  });

  testWidgets('위치를 찾는 동안에도 다른 건물에서 출발할 수 있다', (tester) async {
    final lookup = Completer<void>();
    location.pending = lookup.future;
    await tester.pumpTestApp(
      SearchStepsPage(
        viewModel: vm,
        onExit: () {},
        onChooseBuilding: ({required bool locationUnavailable}) =>
            chooseBuildingUnavailable = locationUnavailable,
        onSearched: (_) {},
      ),
    );
    await tester.pump();
    await tester.tap(find.text('현재 위치'));
    await tester.pump();
    expect(find.text('위치를 찾는 중'), findsOneWidget);

    await tester.tap(find.text('건물 선택'));
    expect(chooseBuildingUnavailable, isFalse);

    lookup.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('다른 건물에서 출발할래요는 위치 있음 상태로 US-03을 연다', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('다른 건물에서 출발할래요'));

    expect(chooseBuildingUnavailable, isFalse);
  });

  testWidgets('목적 단계를 건너뛰고 인원 단계로 간다', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.text('이 위치에서 시작'));
    await tester.pumpAndSettle();

    expect(find.text('몇 명이 이용하나요?'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('늘리기'));
    await tester.pump();
    expect(find.text('2명'), findsOneWidget);
  });

  testWidgets('정렬 단계에서 공간 찾기를 누르면 결과를 넘긴다', (tester) async {
    await pumpPage(tester);
    vm
      ..next()
      ..next()
      ..next();
    await tester.pumpAndSettle();
    expect(vm.step, SearchStep.sort);

    await tester.tap(find.text('공간 찾기'));
    await tester.pumpAndSettle();

    expect(searched!.candidates.map((c) => c.spaceId), ['1', '2']);
  });

  testWidgets('첫 단계에서 뒤로 가면 퍼널을 닫는다', (tester) async {
    await pumpPage(tester);

    await tester.tap(find.bySemanticsLabel('뒤로'));

    expect(exited, 1);
  });
}
