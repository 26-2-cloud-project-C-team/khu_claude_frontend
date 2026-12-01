import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import '../utils/geo.dart';
import 'location_repository.dart';

/// `navigator.geolocation`으로 위치를 구한다. 권한 팝업은 첫 조회 때 브라우저가 띄운다.
class BrowserLocationRepository implements LocationRepository {
  /// PositionError.PERMISSION_DENIED
  static const _permissionDenied = 1;

  @override
  Future<LocationResult> locate() async {
    try {
      final p = await _position();
      return LocationFound(
        LocationFix(
          point: GeoPoint(p.coords.latitude, p.coords.longitude),
          accuracyMeters: p.coords.accuracy,
        ),
      );
    } on _LocationError catch (e) {
      return LocationFailed(
        e.code == _permissionDenied
            ? LocationFailure.permissionDenied
            : LocationFailure.unavailable,
      );
    }
  }

  @override
  Stream<LocationFix> watch({Duration interval = const Duration(seconds: 10)}) =>
      Stream.periodic(interval)
          .asyncMap((_) => locate())
          .expand((result) => [if (result case LocationFound(:final fix)) fix]);

  Future<web.GeolocationPosition> _position() {
    final done = Completer<web.GeolocationPosition>();
    web.window.navigator.geolocation.getCurrentPosition(
      ((web.GeolocationPosition p) => done.complete(p)).toJS,
      ((web.GeolocationPositionError e) => done.completeError(_LocationError(e.code))).toJS,
      web.PositionOptions(enableHighAccuracy: true, timeout: 5000, maximumAge: 5000),
    );
    return done.future;
  }
}

class _LocationError implements Exception {
  const _LocationError(this.code);

  final int code;
}
