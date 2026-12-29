import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/domain/jev_coach.dart';

Future<void> observeThrough(
  JevCoach coach,
  DateTime start,
  int first,
  int last,
  Map<String, num> scores,
) async {
  for (var second = first; second <= last; second++) {
    await coach.observe(
      start.add(Duration(seconds: second)),
      scores,
      active: true,
    );
  }
}

void main() {
  test(
    'sustained mismatch asks once, emits only a supported cue, and cools down',
    () async {
      final requests = <Map<String, Object?>>[];
      final spoken = <String>[];
      final time = DateTime(2026, 1, 1);
      final coach = JevCoach(
        (request) async {
          requests.add(request);
          return {
            'answers': {
              'reminder': {'type': 'choice', 'choice': 'arms'},
            },
          };
        },
        (message) async => spoken.add(message),
        clock: () => time.add(const Duration(seconds: 8)),
      );
      await coach.observe(time, {'arms': 35, 'legs': 40}, active: true);
      await observeThrough(coach, time, 1, 7, {'arms': 35, 'legs': 40});
      expect(requests, isEmpty);
      await coach.observe(time.add(const Duration(seconds: 8)), {
        'arms': 35,
        'legs': 40,
      }, active: true);
      expect(requests, hasLength(1));
      expect(spoken.single, contains('手臂'));
      expect((requests.single['state'] as Map).keys.toSet(), {
        'arms_score',
        'legs_score',
        'torso_score',
        'mismatch_seconds',
        'seconds_since_reminder',
      });
      await observeThrough(coach, time, 9, 20, {'arms': 35, 'legs': 40});
      expect(requests, hasLength(1));
    },
  );

  test('no feedback while paused, on uncertain or stale response', () async {
    final response = Completer<Map<String, dynamic>>();
    final spoken = <String>[];
    final coach = JevCoach(
      (_) => response.future,
      (text) async => spoken.add(text),
    );
    final time = DateTime(2026, 1, 1);
    await coach.observe(time, {'arms': 30}, active: true);
    await observeThrough(coach, time, 1, 7, {'arms': 30});
    final pending = coach.observe(time.add(const Duration(seconds: 8)), {
      'arms': 30,
    }, active: true);
    coach.reset();
    response.complete({
      'answers': {
        'reminder': {'type': 'choice', 'choice': 'arms'},
      },
    });
    await pending;
    expect(spoken, isEmpty);
    await coach.observe(time.add(const Duration(seconds: 30)), {
      'arms': 20,
    }, active: false);
    expect(spoken, isEmpty);
  });
  test(
    'a delayed decision is discarded when the indicated area has recovered',
    () async {
      final response = Completer<Map<String, dynamic>>();
      final spoken = <String>[];
      final coach = JevCoach(
        (_) => response.future,
        (text) async => spoken.add(text),
      );
      final start = DateTime(2026, 1, 1);
      await coach.observe(start, {'arms': 30, 'legs': 80}, active: true);
      await observeThrough(coach, start, 1, 7, {'arms': 30, 'legs': 80});
      final pending = coach.observe(start.add(const Duration(seconds: 8)), {
        'arms': 30,
        'legs': 80,
      }, active: true);
      await observeThrough(coach, start, 9, 12, {'arms': 90, 'legs': 30});
      response.complete({
        'answers': {
          'reminder': {'type': 'choice', 'choice': 'arms'},
        },
      });
      await pending;
      expect(spoken, isEmpty);
    },
  );

  test(
    'the interval is measured from when the delayed reminder is delivered',
    () async {
      final response = Completer<Map<String, dynamic>>();
      var calls = 0;
      final start = DateTime(2026, 1, 1);
      final coach = JevCoach(
        (_) {
          calls++;
          return response.future;
        },
        (_) async {},
        clock: () => start.add(const Duration(seconds: 25)),
      );
      await coach.observe(start, {'arms': 30}, active: true);
      await observeThrough(coach, start, 1, 7, {'arms': 30});
      final pending = coach.observe(start.add(const Duration(seconds: 8)), {
        'arms': 30,
      }, active: true);
      await observeThrough(coach, start, 9, 25, {'arms': 30});
      response.complete({
        'answers': {
          'reminder': {'type': 'choice', 'choice': 'arms'},
        },
      });
      await pending;
      await observeThrough(coach, start, 26, 40, {'arms': 30});
      expect(calls, 1);
    },
  );
  test('each body area must have its own sustained mismatch', () async {
    var calls = 0;
    final coach = JevCoach((_) async {
      calls++;
      return {
        'answers': {
          'reminder': {'type': 'choice', 'choice': 'legs'},
        },
      };
    }, (_) async {});
    final start = DateTime(2026, 1, 1);
    await coach.observe(start, {'arms': 30, 'legs': 90}, active: true);
    await observeThrough(coach, start, 1, 7, {'arms': 30, 'legs': 90});
    await coach.observe(start.add(const Duration(seconds: 8)), {
      'arms': 90,
      'legs': 30,
    }, active: true);
    expect(calls, 0);
    await observeThrough(coach, start, 9, 16, {'arms': 90, 'legs': 30});
    expect(calls, 1);
  });
  test('a camera gap restarts the sustained mismatch timer', () async {
    var calls = 0;
    final coach = JevCoach((_) async {
      calls++;
      return <String, dynamic>{};
    }, (_) async {});
    final start = DateTime(2026, 1, 1);
    await coach.observe(start, {'arms': 30}, active: true);
    await coach.observe(start.add(const Duration(seconds: 1)), {
      'arms': 30,
    }, active: true);
    await coach.observe(start.add(const Duration(seconds: 9)), {
      'arms': 30,
    }, active: true);
    expect(calls, 0);
    for (var second = 10; second <= 17; second++) {
      await coach.observe(start.add(Duration(seconds: second)), {
        'arms': 30,
      }, active: true);
    }
    expect(calls, 1);
  });
  test('a pending decision is discarded after a camera gap', () async {
    final response = Completer<Map<String, dynamic>>();
    final spoken = <String>[];
    final coach = JevCoach(
      (_) => response.future,
      (text) async => spoken.add(text),
    );
    final start = DateTime(2026, 1, 1);
    await observeThrough(coach, start, 0, 7, {'arms': 30});
    final pending = coach.observe(start.add(const Duration(seconds: 8)), {
      'arms': 30,
    }, active: true);
    await coach.observe(start.add(const Duration(seconds: 12)), {
      'arms': 30,
    }, active: true);
    response.complete({
      'answers': {
        'reminder': {'type': 'choice', 'choice': 'arms'},
      },
    });
    await pending;
    expect(spoken, isEmpty);
  });
  test(
    'cooldown begins at the actual delivery time between camera frames',
    () async {
      final response = Completer<Map<String, dynamic>>();
      var calls = 0;
      final start = DateTime(2026, 1, 1);
      var clockNow = start;
      final coach = JevCoach(
        (_) {
          calls++;
          return calls == 1
              ? response.future
              : Future.value(<String, dynamic>{});
        },
        (_) async {},
        clock: () => clockNow,
      );
      await observeThrough(coach, start, 0, 7, {'arms': 30});
      final pending = coach.observe(start.add(const Duration(seconds: 8)), {
        'arms': 30,
      }, active: true);
      await observeThrough(coach, start, 9, 25, {'arms': 30});
      clockNow = start.add(const Duration(seconds: 26, milliseconds: 400));
      response.complete({
        'answers': {
          'reminder': {'type': 'choice', 'choice': 'arms'},
        },
      });
      await pending;
      await observeThrough(coach, start, 26, 56, {'arms': 30});
      expect(calls, 1);
      await coach.observe(start.add(const Duration(seconds: 57)), {
        'arms': 30,
      }, active: true);
      expect(calls, 2);
    },
  );
}
