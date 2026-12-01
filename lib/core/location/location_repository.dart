import '../utils/geo.dart';

/// 위치 한 번 조회한 결과.
class LocationFix {
  const LocationFix({required this.point, required this.accuracyMeters});

  final GeoPoint point;

  /// 정확도 반경(m). US-01 A '정확도 ±20m'.
  final double accuracyMeters;
}

enum LocationFailure {
  /// 권한 팝업에서 거부했거나 브라우저 설정에서 이미 차단했다.
  permissionDenied,

  /// 권한은 있지만 시간 초과 등으로 위치를 얻지 못했다.
  unavailable,
}

sealed class LocationResult {
  const LocationResult();
}

final class LocationFound extends LocationResult {
  const LocationFound(this.fix);

  final LocationFix fix;
}

final class LocationFailed extends LocationResult {
  const LocationFailed(this.reason);

  final LocationFailure reason;
}

/// 브라우저 위치 API 접근. 검색(US-01 출발점)과 길찾기(US-06)가 함께 쓴다.
abstract class LocationRepository {
  /// 현재 위치를 한 번 조회한다. 권한이 정해지지 않았으면 이때 브라우저가 권한 팝업을 띄운다.
  Future<LocationResult> locate();

  /// [interval]마다 현재 위치를 흘려보낸다. 조회에 실패한 회차는 건너뛴다.
  Stream<LocationFix> watch({Duration interval = const Duration(seconds: 10)});
}
