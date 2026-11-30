import 'dart:async';
import 'dart:math';

import '../errors/app_exception.dart';

typedef SendEvents = Future<void> Function(List<Map<String, Object?>> events);

/// 화면 이용 흐름 이벤트를 모아 이벤트 수집기(`/collect/events`)로 보낸다.
///
/// 이벤트는 [flushDelay] 동안 모았다가 한 번에 보내고, [track]에서 `flush`를 켜면 바로 보낸다.
/// 전송은 한 번에 하나씩만 한다. 세션 쿠키가 없을 때 요청이 동시에 나가면 수집기가 세션을 요청마다 따로 만들기 때문이다.
class EventTracker {
  EventTracker({
    required this._send,
    this.flushDelay = const Duration(seconds: 5),
    this._now = DateTime.now,
    Random? random,
  }) : _random = random ?? Random.secure() {
    pageLoadId = _newId();
  }

  static const maxBatchSize = 100;

  final SendEvents _send;
  final DateTime Function() _now;
  final Random _random;
  final Duration flushDelay;

  late final String pageLoadId;
  final _queue = <Map<String, Object?>>[];
  var _seq = 0;
  var _route = '/';
  Timer? _timer;
  Future<void>? _sending;
  var _disposed = false;

  /// 이후 이벤트에 붙일 화면 경로 템플릿.
  set route(String value) => _route = value;

  void track(String name, {Map<String, Object?> properties = const {}, bool flush = false}) {
    if (_disposed) return;
    _queue.add({
      'id': _newId(),
      'pageLoadId': pageLoadId,
      'seq': _seq++,
      'name': name,
      'route': _route,
      'properties': properties,
      'occurredAt': _now().toUtc().toIso8601String(),
    });
    if (flush) {
      this.flush();
    } else {
      _timer ??= Timer(flushDelay, this.flush);
    }
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    return _sending ??= _drain().whenComplete(() => _sending = null);
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }

  Future<void> _drain() async {
    while (_queue.isNotEmpty && !_disposed) {
      final batch = _queue.take(maxBatchSize).toList();
      _queue.removeRange(0, batch.length);
      try {
        await _send(batch);
      } on AppException catch (e) {
        // 4xx는 다시 보내도 같은 결과라 버린다. 이벤트 id가 같아 다시 보낸 묶음이 중복 저장되지는 않는다.
        final status = e.statusCode;
        if (status == null || status >= 500) {
          _queue.insertAll(0, batch);
          if (!_disposed) _timer ??= Timer(flushDelay, flush);
          return;
        }
      }
    }
  }

  String _newId() => uuidV7(_now(), _random);
}

/// RFC 9562 UUID v7. 앞 48비트가 밀리초 시각이라 생성 순서대로 정렬된다.
String uuidV7(DateTime time, Random random) {
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  // 웹에서는 비트 연산이 32비트로 잘리므로 48비트 시각은 나눗셈으로 바이트를 뽑는다.
  var ms = time.millisecondsSinceEpoch;
  for (var i = 5; i >= 0; i--) {
    bytes[i] = ms % 256;
    ms ~/= 256;
  }
  bytes[6] = 0x70 | (bytes[6] & 0x0f);
  bytes[8] = 0x80 | (bytes[8] & 0x3f);
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}
