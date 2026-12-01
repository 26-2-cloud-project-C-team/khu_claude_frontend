import 'dart:async';

import 'package:team_frontend/core/location/location_repository.dart';

class FakeLocationRepository implements LocationRepository {
  FakeLocationRepository({this.failure, this.fix});

  /// 있으면 조회가 이 이유로 실패한다.
  LocationFailure? failure;

  /// [failure]가 없을 때 돌려줄 위치. null이면 조회 실패(unavailable)로 답한다.
  LocationFix? fix;

  /// 있으면 이 Future가 끝날 때까지 조회 결과를 미룬다. 조회 중 화면을 확인할 때 쓴다.
  Future<void>? pending;

  int locateCount = 0;

  final StreamController<LocationFix> _positions = StreamController.broadcast();
  int watchCount = 0;

  /// watch 구독자에게 위치를 흘려보낸다.
  void emit(LocationFix fix) => _positions.add(fix);

  bool get hasListener => _positions.hasListener;

  @override
  Future<LocationResult> locate() async {
    locateCount++;
    await pending;
    if (failure case final reason?) return LocationFailed(reason);
    if (fix case final fix?) return LocationFound(fix);
    return const LocationFailed(LocationFailure.unavailable);
  }

  @override
  Stream<LocationFix> watch({Duration interval = const Duration(seconds: 10)}) {
    watchCount++;
    return _positions.stream;
  }
}
