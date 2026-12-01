import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:team_frontend/core/location/location_repository.dart';
import 'package:team_frontend/core/models/purpose.dart';
import 'package:team_frontend/features/search/models/origin.dart';
import 'package:team_frontend/features/search/viewmodels/search_flow_view_model.dart';
import 'package:team_frontend/features/search/views/building_select_page.dart';

import '../../../helpers/pump_test_app.dart';
import '../../../fakes/fake_location_repository.dart';
import '../../../fakes/fake_search_repository.dart';
import '../../../fakes/sample_space.dart';

void main() {
  late FakeLocationRepository location;
  late SearchFlowViewModel vm;
  var selected = 0;

  setUp(() {
    location = FakeLocationRepository(failure: LocationFailure.permissionDenied);
    vm = SearchFlowViewModel(
      searchRepository: FakeSearchRepository(
        buildings: const [lifeScience, engineering, centralLibrary],
      ),
      locationRepository: location,
    )..startWithPurpose(Purpose.solo);
    selected = 0;
  });

  Future<void> pumpPage(WidgetTester tester, {required bool unavailable}) async {
    await tester.pumpTestApp(
      BuildingSelectPage(
        viewModel: vm,
        locationUnavailable: unavailable,
        onSelected: () => selected++,
        onLocated: () {},
        onBack: () {},
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('위치가 없으면 안내 줄과 그에 맞는 제목을 보여준다', (tester) async {
    await pumpPage(tester, unavailable: true);

    expect(find.text('어느 건물에서 출발하시나요?'), findsOneWidget);
    expect(find.text('위치 권한이 필요해요'), findsOneWidget);
  });

  testWidgets('허용하기를 누르면 바로 조회 중으로 바뀌고 그동안에도 건물을 고를 수 있다', (tester) async {
    final lookup = Completer<void>();
    location
      ..failure = null
      ..fix = LocationFix(point: engineering.point, accuracyMeters: 20)
      ..pending = lookup.future;
    await pumpPage(tester, unavailable: true);

    await tester.tap(find.text('허용하기'));
    await tester.pump();

    expect(find.text('현재 위치를 찾고 있어요'), findsOneWidget);
    expect(find.text('허용하기'), findsNothing);

    await tester.tap(find.text('중앙도서관(대학본부)'));
    expect(selected, 1);
    expect(vm.condition.origin, BuildingOrigin(centralLibrary));

    lookup.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('권한이 차단돼 있으면 허용하기 후 브라우저 설정 안내를 보여준다', (tester) async {
    await pumpPage(tester, unavailable: true);

    await tester.tap(find.text('허용하기'));
    await tester.pumpAndSettle();

    expect(find.text('브라우저 설정에서 위치 권한을 허용해주세요'), findsOneWidget);
    expect(find.text('다시 시도'), findsOneWidget);
  });

  testWidgets('위치를 찾지 못하면 허용하기 후 실패 안내를 보여준다', (tester) async {
    location.failure = null;
    await pumpPage(tester, unavailable: true);

    await tester.tap(find.text('허용하기'));
    await tester.pumpAndSettle();

    expect(find.text('현재 위치를 찾지 못했어요'), findsOneWidget);
  });

  testWidgets('허용하기 후 위치를 얻으면 현재 위치 화면으로 돌아간다', (tester) async {
    location
      ..failure = null
      ..fix = LocationFix(point: engineering.point, accuracyMeters: 20);
    var located = 0;
    await tester.pumpTestApp(
      BuildingSelectPage(
        viewModel: vm,
        locationUnavailable: true,
        onSelected: () {},
        onLocated: () => located++,
        onBack: () {},
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('허용하기'));
    await tester.pumpAndSettle();

    expect(located, 1);
    expect(vm.condition.origin, isA<CurrentLocationOrigin>());
  });

  testWidgets('다른 건물에서 출발이면 안내 줄이 없다', (tester) async {
    await pumpPage(tester, unavailable: false);

    expect(find.text('출발할 건물을 선택해주세요'), findsOneWidget);
    expect(find.text('위치 권한이 필요해요'), findsNothing);
  });

  testWidgets('입력하면 이름으로 거르고 지우면 전체로 돌아온다', (tester) async {
    await pumpPage(tester, unavailable: false);

    await tester.enterText(find.byType(TextField), '공학');
    await tester.pump();
    expect(find.text('공학관'), findsOneWidget);
    expect(find.text('생명과학대학관'), findsNothing);

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(find.text('생명과학대학관'), findsOneWidget);
  });

  testWidgets('행을 누르면 확인 없이 출발점이 된다', (tester) async {
    await pumpPage(tester, unavailable: false);

    await tester.tap(find.text('공학관'));

    expect(selected, 1);
    expect(vm.condition.origin, BuildingOrigin(engineering));
  });
}
