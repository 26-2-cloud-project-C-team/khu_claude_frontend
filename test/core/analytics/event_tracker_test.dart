import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:team_frontend/core/analytics/event_tracker.dart';
import 'package:team_frontend/core/errors/app_exception.dart';

void main() {
  group('uuidV7', () {
    test('버전 7 · RFC 9562 variant 형식이고 앞 48비트가 밀리초 시각이다', () {
      final time = DateTime.utc(2026, 11, 30, 1, 2, 3, 456);

      final id = uuidV7(time, Random(1));

      expect(
        id,
        matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')),
      );
      final hexTime = id.replaceAll('-', '').substring(0, 12);
      expect(int.parse(hexTime, radix: 16), time.millisecondsSinceEpoch);
    });

    test('같은 시각이어도 매번 다른 값을 만든다', () {
      final time = DateTime.utc(2026, 11, 30);
      final random = Random(1);

      expect(uuidV7(time, random), isNot(uuidV7(time, random)));
    });
  });

  group('EventTracker', () {
    late List<List<Map<String, Object?>>> sent;
    final now = DateTime.utc(2026, 11, 30, 1, 2, 3);

    EventTracker tracker({SendEvents? send, Duration flushDelay = const Duration(hours: 1)}) {
      final t = EventTracker(
        send: send ?? (events) async => sent.add(events),
        flushDelay: flushDelay,
        now: () => now,
        random: Random(1),
      );
      addTearDown(t.dispose);
      return t;
    }

    setUp(() => sent = []);

    test('이벤트마다 순번·경로·페이지 로드 id·UTC 시각을 붙여 한 묶음으로 보낸다', () async {
      final t = tracker();

      t.route = '/search';
      t.track('search_step_viewed', properties: {'step': 'origin'});
      t.track('search_step_viewed', properties: {'step': 'headcount'});
      await t.flush();

      expect(sent, hasLength(1));
      final [first, second] = sent.single;
      expect(first['seq'], 0);
      expect(second['seq'], 1);
      expect(first['route'], '/search');
      expect(first['pageLoadId'], t.pageLoadId);
      expect(second['pageLoadId'], t.pageLoadId);
      expect(first['id'], isNot(second['id']));
      expect(first['properties'], {'step': 'origin'});
      expect(first['occurredAt'], '2026-11-30T01:02:03.000Z');
    });

    test('flush를 켜면 지연 없이 바로 보낸다', () async {
      final t = tracker();

      t.track('page_view', flush: true);
      await pumpEventQueue();

      expect(sent, hasLength(1));
    });

    test('flushDelay가 지나면 모아 둔 이벤트를 보낸다', () async {
      final t = tracker(flushDelay: const Duration(milliseconds: 10));

      t.track('search_started');
      t.track('search_step_viewed');
      expect(sent, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(sent, hasLength(1));
      expect(sent.single, hasLength(2));
    });

    test('앞선 전송이 끝나기 전에는 다음 묶음을 보내지 않는다', () async {
      final first = Completer<void>();
      var calls = 0;
      final t = tracker(
        send: (events) {
          calls++;
          sent.add(events);
          return calls == 1 ? first.future : Future.value();
        },
      );

      t.track('page_view', flush: true);
      t.track('search_started', flush: true);
      await pumpEventQueue();
      expect(calls, 1);

      first.complete();
      await pumpEventQueue();

      expect(calls, 2);
      expect(sent[1].single['name'], 'search_started');
    });

    test('응답을 받지 못하면 같은 이벤트를 다음에 다시 보낸다', () async {
      var fail = true;
      final t = tracker(
        send: (events) async {
          sent.add(events);
          if (fail) throw const AppException();
        },
      );

      t.track('page_view');
      await t.flush();
      fail = false;
      await t.flush();

      expect(sent, hasLength(2));
      expect(sent[1].single['id'], sent[0].single['id']);
    });

    test('4xx로 거절된 묶음은 버린다', () async {
      final t = tracker(
        send: (events) async {
          sent.add(events);
          throw const AppException(statusCode: 400);
        },
      );

      t.track('page_view');
      await t.flush();
      await t.flush();

      expect(sent, hasLength(1));
    });

    test('한 번에 최대 maxBatchSize개씩 나눠 보낸다', () async {
      final t = tracker();

      for (var i = 0; i < EventTracker.maxBatchSize + 1; i++) {
        t.track('directions_heartbeat');
      }
      await t.flush();

      expect(sent.map((b) => b.length), [EventTracker.maxBatchSize, 1]);
    });
  });
}
