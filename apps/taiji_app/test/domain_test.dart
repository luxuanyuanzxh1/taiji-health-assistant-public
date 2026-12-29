import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/domain/domain.dart';

import 'fixtures/demo_data.dart';

final today = DateTime.utc(2026, 11, 4);
HealthDay day(
  int ago, {
  double? sleep = 480,
  double? midpoint = 240,
  double? exercise = 30,
  String source = 'watch',
  String zone = 'Asia/Shanghai',
  DataMode mode = DataMode.demo,
}) => HealthDay(
  date: today.subtract(Duration(days: ago)),
  sleepMinutes: sleep,
  sleepMidpointMinutes: midpoint,
  exerciseMinutes: exercise,
  source: source,
  zone: zone,
  mode: mode,
  id: 'day-$ago-$source',
);
List<HealthDay> baseline({
  double sleep = 480,
  double midpoint = 240,
  double recent = 45,
  double historical = 30,
  int historyDays = 28,
  int nights = 14,
}) => [
  day(0, sleep: sleep, midpoint: midpoint),
  for (var i = 1; i <= 3; i++)
    day(i, midpoint: i <= nights ? 240 : null, exercise: recent),
  for (var i = 4; i <= historyDays + 3; i++)
    day(i, midpoint: i <= nights ? 240 : null, exercise: historical),
];
StateSnapshot evaluate(List<HealthDay> days, {int? goal = 480}) =>
    StateEngine().evaluate(days, asOf: today, sleepGoalMinutes: goal);
SleepSample sample(
  String id,
  String start,
  String end, {
  SleepStage stage = SleepStage.asleep,
  String source = 'watch',
  String zone = 'Asia/Shanghai',
}) => SleepSample(
  id: id,
  start: DateTime.parse(start),
  end: DateTime.parse(end),
  stage: stage,
  source: source,
  zone: zone,
);
final window = SleepWindow(
  wakeDate: today,
  startUtc: DateTime.parse('2026-11-03T04:00:00Z'),
  endUtc: DateTime.parse('2026-11-04T04:00:00Z'),
  zone: 'Asia/Shanghai',
);
SleepSummary sleepSummary(
  List<SleepSample> samples, {
  SleepWindow? w,
  DateTime? at,
}) => aggregateSleep(
  samples,
  window: w ?? window,
  source: 'watch',
  asOf: at ?? DateTime.parse('2026-11-04T05:00:00Z'),
);
TrainingSession readySession() {
  final s = TrainingSession(
    id: 's1',
    templateId: 'opening',
    templateVersion: '0.1',
  );
  s.prepare();
  s.markReady();
  return s;
}

void main() {
  final fixtures = jsonDecode(
    File('../../fixtures/eight_states.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  group('official fixture eight states', () {
    for (final c in fixtures['valid_cases'] as List) {
      test(c['case_id'] as String, () {
        final recent = (c['recent_activity_daily_minutes'] as List).cast<num>();
        final historical = (c['baseline_activity_daily_minutes'] as List)
            .cast<num>();
        final nights = c['valid_history_nights'] as int;
        final days = [
          day(
            0,
            sleep: (c['sleep_minutes'] as num).toDouble(),
            midpoint: 240 + (c['schedule_offset_minutes'] as num).toDouble(),
          ),
          for (var i = 1; i <= 3; i++)
            day(
              i,
              exercise: recent[i - 1].toDouble(),
              midpoint: i <= nights ? 240 : null,
            ),
          for (var i = 0; i < historical.length; i++)
            day(
              i + 4,
              exercise: historical[i].toDouble(),
              midpoint: i + 4 <= nights ? 240 : null,
            ),
        ];
        final r = evaluate(days, goal: c['sleep_goal_minutes'] as int);
        expect(r.state?.name, c['expected_state']);
        expect(r.bitsBottomToTop, c['expected_bits_bottom_to_top']);
        expect(
          r.linesTopToBottom,
          (c['expected_bits_bottom_to_top'] as List).reversed.toList(),
        );
        expect(r.sleep.value, closeTo(c['expected_sleep_score'] as num, 1e-9));
        expect(
          r.activity.value,
          closeTo(c['expected_activity_index'] as num, 1e-9),
        );
        expect(
          r.regularity.value,
          closeTo(c['expected_regularity_score'] as num, 1e-9),
        );
      });
    }
  });
  group('state rules', () {
    test('thresholds 480 / 125 / 60 inclusive', () {
      final r = evaluate(baseline(midpoint: 300, recent: 37.5));
      expect(r.bitsBottomToTop, [1, 1, 1]);
      expect(r.regularity.value, closeTo(66.6666666667, 1e-8));
    });
    test('below thresholds and 180 shift score zero', () {
      final r = evaluate(baseline(sleep: 479, recent: 37.49, midpoint: 420));
      expect(r.bitsBottomToTop, [0, 0, 0]);
      expect(r.regularity.value, 0);
    });
    test('goal unknown never invents target', () {
      final r = evaluate(baseline(), goal: null);
      expect(r.state, isNull);
      expect(r.sleep.reason, 'goal_not_set');
      expect(r.activity.bit, 1);
    });
    test('current sleep absent keeps other dimensions', () {
      final r = evaluate([day(0, sleep: null), ...baseline().skip(1)]);
      expect(r.state, isNull);
      expect(r.sleep.reason, 'sleep_missing');
      expect(r.activity.bit, 1);
    });
    test('current midpoint absent remains unknown', () {
      final r = evaluate([day(0, midpoint: null), ...baseline().skip(1)]);
      expect(r.state, isNull);
      expect(r.regularity.reason, 'midpoint_missing');
    });
    test('all three complete recent dates must exist', () {
      final r = evaluate(
        baseline().where((d) => d.date != day(2).date).toList(),
      );
      expect(r.activity.reason, 'recent_activity_missing');
      expect(r.state, isNull);
    });
    test('explicit zero is a valid activity day', () {
      final r = evaluate(baseline(recent: 0));
      expect(r.activity.bit, 0);
      expect(r.activity.raw, 0);
      expect(r.activity.validSamples, 3);
    });
    test('missing activity is not zero', () {
      final r = evaluate([
        day(2, exercise: null),
        ...baseline().where((d) => d.date != day(2).date),
      ]);
      expect(r.activity.reason, 'recent_activity_missing');
    });
    test('13 historical days insufficient; 14 enough', () {
      expect(
        evaluate(baseline(historyDays: 13)).activity.reason,
        'activity_history_insufficient',
      );
      expect(evaluate(baseline(historyDays: 14)).activity.bit, 1);
    });
    test('zero baseline cannot divide', () {
      expect(
        evaluate(baseline(historical: 0)).activity.reason,
        'activity_baseline_nonpositive',
      );
    });
    test('history older than 28-day window does not count', () {
      final rows = baseline(historyDays: 13)..add(day(32));
      expect(evaluate(rows).activity.reason, 'activity_history_insufficient');
    });
    test('today and future activity excluded', () {
      final rows = baseline(recent: 20)..add(day(-1, exercise: 9999));
      expect(evaluate(rows).activity.value, closeTo(66.6666666667, 1e-8));
    });
    test('6 regularity nights insufficient; 7 enough', () {
      expect(
        evaluate(baseline(nights: 6)).regularity.reason,
        'regularity_history_insufficient',
      );
      expect(evaluate(baseline(nights: 7)).regularity.bit, 1);
    });
    test('regularity nights beyond previous14 excluded', () {
      final rows = baseline(nights: 6)..add(day(15, midpoint: 240));
      expect(
        evaluate(rows).regularity.reason,
        'regularity_history_insufficient',
      );
    });
    test('timezone changes degrade comparability', () {
      final rows = [
        day(1, zone: 'America/New_York'),
        ...baseline().where((d) => d.date != day(1).date),
      ];
      expect(evaluate(rows).state, isNull);
      expect(evaluate(rows).activity.reason, 'incomparable_source_or_zone');
    });
    test('source changes degrade comparability', () {
      final rows = [
        day(1, source: 'phone'),
        ...baseline().where((d) => d.date != day(1).date),
      ];
      expect(evaluate(rows).activity.reason, 'incomparable_source_or_zone');
    });
    test('conflicting summaries do not pick arbitrary value', () {
      final rows = baseline()..add(day(1, exercise: 100));
      expect(evaluate(rows).activity.reason, 'conflicting_samples');
    });
    test('identical repeated summaries do not change state', () {
      final rows = baseline()..add(day(1, exercise: 45));
      expect(evaluate(rows).state, EightState.qian);
    });
    test('demo never mixed into real evaluation', () {
      final rows = baseline()
        ..add(day(1, source: 'phone', mode: DataMode.healthkit));
      expect(evaluate(rows).state, EightState.qian);
      expect(evaluate(rows).mode, DataMode.demo);
    });
    test('clock wrap uses shortest distance', () {
      expect(shortestClockDistance(1430, 10), 20);
    });
    test('circular median is robust to an outlier', () {
      expect(circularMedian([240, 240, 240, 240, 240, 240, 840]), 240);
    });
    test('circular median crosses midnight', () {
      expect(circularMedian([1430, 10, 1435, 5]), 0);
    });
    test('regularity uses median, not arithmetic mean', () {
      final rows = baseline(midpoint: 300, nights: 7);
      final index = rows.indexWhere((d) => d.date == day(7).date);
      rows[index] = day(7, midpoint: 840);
      final r = evaluate(rows);
      expect(r.regularity.reference, 240);
      expect(r.regularity.bit, 1);
    });
    test('snapshot includes reproducible provenance and rule version', () {
      final r = evaluate(baseline());
      final json = r.toJson();
      expect(json['rule_version'], 'objective-0.2');
      expect(json['data_mode'], 'demo');
      expect(json['input_ids'], contains('day-0-watch'));
      expect(json['missing_reasons'], isEmpty);
      expect(
        evaluate(baseline(), goal: null).missingReasons,
        contains('goal_not_set'),
      );
    });
    test('health day JSON roundtrip retains explicit zero and missing', () {
      final original = day(3, sleep: null, exercise: 0);
      final r = HealthDay.fromJson(
        jsonDecode(jsonEncode(original.toJson())) as Map<String, dynamic>,
      );
      expect(r.date, day(3).date);
      expect(r.sleepMinutes, isNull);
      expect(r.exerciseMinutes, 0);
      expect(r.mode, DataMode.demo);
      expect(r.source, 'watch');
      expect(r.zone, 'Asia/Shanghai');
    });
  });
  group('sleep aggregation', () {
    test('overlap and UUID repeat union; inBed and awake ignored', () {
      final a = sample('a', '2026-11-03T14:00:00Z', '2026-11-03T18:00:00Z');
      final r = sleepSummary([
        a,
        a,
        sample('b', '2026-11-03T17:00:00Z', '2026-11-03T22:00:00Z'),
        sample(
          'bed',
          '2026-11-03T13:00:00Z',
          '2026-11-03T23:00:00Z',
          stage: SleepStage.inBed,
        ),
        sample(
          'awake',
          '2026-11-03T22:00:00Z',
          '2026-11-03T23:00:00Z',
          stage: SleepStage.awake,
        ),
      ]);
      expect(r.main?.minutes, 480);
      expect(r.main?.midpointUtc, DateTime.parse('2026-11-03T18:00:00Z'));
    });
    test('90 minute gaps group but do not add duration; nap separate', () {
      final r = sleepSummary([
        sample('a', '2026-11-03T14:00:00Z', '2026-11-03T17:00:00Z'),
        sample('b', '2026-11-03T18:30:00Z', '2026-11-03T22:00:00Z'),
        sample('nap', '2026-11-03T05:00:00Z', '2026-11-03T06:00:00Z'),
      ]);
      expect(r.main?.minutes, 390);
      expect(r.naps.single.minutes, 60);
      expect(r.wakeDate, today);
    });
    test('clips to explicit noon-to-noon window and attributes wake date', () {
      final r = sleepSummary([
        sample('a', '2026-11-03T02:00:00Z', '2026-11-03T06:00:00Z'),
      ]);
      expect(r.main?.minutes, 120);
      expect(r.main?.startUtc, window.startUtc);
      expect(r.wakeDate, today);
    });
    test('equal longest candidates are conflict', () {
      final r = sleepSummary([
        sample('a', '2026-11-03T05:00:00Z', '2026-11-03T07:00:00Z'),
        sample('b', '2026-11-03T14:00:00Z', '2026-11-03T16:00:00Z'),
      ]);
      expect(r.main, isNull);
      expect(r.reason, 'ambiguous_main_sleep');
    });
    test(
      'unfinished continuation cannot turn an early fragment into main sleep',
      () {
        final r = sleepSummary([
          sample('early', '2026-11-03T14:00:00Z', '2026-11-03T17:00:00Z'),
          sample('ongoing', '2026-11-03T17:30:00Z', '2026-11-03T22:00:00Z'),
        ], at: DateTime.parse('2026-11-03T20:00:00Z'));
        expect(r.main, isNull);
        expect(r.reason, 'sleep_not_finished');
      },
    );
    test('conflicting same UUID is not silently merged', () {
      final r = sleepSummary([
        sample('same', '2026-11-03T14:00:00Z', '2026-11-03T17:00:00Z'),
        sample('same', '2026-11-03T14:00:00Z', '2026-11-03T22:00:00Z'),
      ]);
      expect(r.main, isNull);
      expect(r.reason, 'conflicting_samples');
    });
    test('source selection excludes another source', () {
      final r = sleepSummary([
        sample('a', '2026-11-03T14:00:00Z', '2026-11-03T22:00:00Z'),
        sample(
          'b',
          '2026-11-03T10:00:00Z',
          '2026-11-04T03:00:00Z',
          source: 'phone',
        ),
      ]);
      expect(r.main?.minutes, 480);
    });
    test('incomparable zone is unknown', () {
      final r = sleepSummary([
        sample(
          'a',
          '2026-11-03T14:00:00Z',
          '2026-11-03T22:00:00Z',
          zone: 'UTC',
        ),
      ]);
      expect(r.reason, 'incomparable_zone');
    });
    test('ongoing candidate not treated as completed', () {
      final r = sleepSummary([
        sample('a', '2026-11-03T14:00:00Z', '2026-11-03T22:00:00Z'),
      ], at: DateTime.parse('2026-11-03T20:00:00Z'));
      expect(r.main, isNull);
      expect(r.reason, 'sleep_not_finished');
    });
    test('no sleep sample is absent, not zero', () {
      expect(sleepSummary([]).reason, 'sleep_missing');
      expect(sleepSummary([]).main, isNull);
    });
    test('spring DST explicit UTC window has23 hours', () {
      final w = SleepWindow(
        wakeDate: DateTime.utc(2026, 3, 8),
        startUtc: DateTime.parse('2026-03-07T17:00:00Z'),
        endUtc: DateTime.parse('2026-03-08T16:00:00Z'),
        zone: 'America/New_York',
      );
      final r = sleepSummary(
        [
          sample(
            'dst',
            '2026-03-08T05:00:00Z',
            '2026-03-08T12:00:00Z',
            zone: w.zone,
          ),
        ],
        w: w,
        at: w.endUtc,
      );
      expect(r.main?.minutes, 420);
      expect(r.wakeDate, DateTime.utc(2026, 3, 8));
    });
    test('fall DST repeated hour counted by UTC elapsed time', () {
      final w = SleepWindow(
        wakeDate: DateTime.utc(2026, 11, 1),
        startUtc: DateTime.parse('2026-10-31T16:00:00Z'),
        endUtc: DateTime.parse('2026-11-01T17:00:00Z'),
        zone: 'America/New_York',
      );
      final r = sleepSummary(
        [
          sample(
            'dst',
            '2026-11-01T04:00:00Z',
            '2026-11-01T13:00:00Z',
            zone: w.zone,
          ),
        ],
        w: w,
        at: w.endUtc,
      );
      expect(r.main?.minutes, 540);
    });
  });
  group('statistics and demo', () {
    test('missing days excluded; explicit0 included; deduplicated dates', () {
      final rows = [
        day(0, sleep: 480, exercise: 0),
        day(1, sleep: 420, exercise: null),
        day(1, sleep: 420, exercise: null),
        day(2, sleep: null, exercise: 30),
      ];
      final r = PeriodStatistics.calculate(
        rows,
        start: today.subtract(const Duration(days: 6)),
        end: today,
        source: 'watch',
        zone: 'Asia/Shanghai',
        mode: DataMode.demo,
      );
      expect(r.calendarDays, 7);
      expect(r.sleepValidDays, 2);
      expect(r.averageSleepMinutes, 450);
      expect(r.totalSleepMinutes, 900);
      expect(r.exerciseValidDays, 2);
      expect(r.averageExerciseMinutes, 15);
      expect(r.totalExerciseMinutes, 30);
    });
    test('empty period averages remain absent', () {
      final r = PeriodStatistics.calculate(
        [],
        start: today,
        end: today,
        source: 'watch',
        zone: 'Asia/Shanghai',
        mode: DataMode.healthkit,
      );
      expect(r.averageSleepMinutes, isNull);
      expect(r.totalExerciseMinutes, isNull);
      expect(r.calendarDays, 1);
    });
    test(
      'report filters source zone mode and dates without summing training',
      () {
        final rows = [
          day(0),
          day(0, source: 'phone', exercise: 100),
          day(1, zone: 'UTC'),
          day(2, mode: DataMode.healthkit),
          day(8),
        ];
        final r = PeriodStatistics.calculate(
          rows,
          start: today.subtract(const Duration(days: 6)),
          end: today,
          source: 'watch',
          zone: 'Asia/Shanghai',
          mode: DataMode.demo,
        );
        expect(r.sleepValidDays, 1);
        expect(r.totalExerciseMinutes, 30);
        expect(r.toJson()['data_mode'], 'demo');
      },
    );
    test(
      'deterministic45day demo drives valid state and same report totals',
      () {
        final a = DemoData.generate(asOf: today);
        final b = DemoData.generate(asOf: today);
        expect(a.length, 45);
        expect(
          a.map((d) => d.toJson()).toList(),
          b.map((d) => d.toJson()).toList(),
        );
        expect(a.every((d) => d.mode == DataMode.demo), isTrue);
        expect(evaluate(a).state, isNotNull);
        final r = PeriodStatistics.calculate(
          a,
          start: today.subtract(const Duration(days: 6)),
          end: today,
          source: DemoData.source,
          zone: DemoData.zone,
          mode: DataMode.demo,
        );
        expect(r.sleepValidDays, 7);
        expect(r.averageSleepMinutes, r.totalSleepMinutes! / 7);
      },
    );
  });
  group('training state machine', () {
    test(
      'real preparing ready running transitions; repeated start idempotent',
      () {
        final s = TrainingSession(
          id: 's1',
          templateId: 'opening',
          templateVersion: '0.1',
        );
        expect(s.start(today), isFalse);
        expect(s.prepare(), isTrue);
        expect(s.status, TrainingStatus.preparing);
        expect(s.markReady(), isTrue);
        expect(s.start(today), isTrue);
        expect(s.start(today.add(const Duration(seconds: 10))), isFalse);
        expect(
          s.activeDuration(today.add(const Duration(seconds: 20))),
          const Duration(seconds: 20),
        );
        expect(s.isCapturing, isTrue);
      },
    );
    test('pause stops clock and capture; resume explicit; finish terminal', () {
      final s = readySession();
      s.start(today);
      expect(s.pause(today.add(const Duration(seconds: 20))), isTrue);
      expect(s.isCapturing, isFalse);
      expect(
        s.activeDuration(today.add(const Duration(minutes: 5))),
        const Duration(seconds: 20),
      );
      expect(s.resume(today.add(const Duration(minutes: 5))), isTrue);
      expect(s.finish(today.add(const Duration(minutes: 6))), isTrue);
      expect(
        s.activeDuration(today.add(const Duration(minutes: 9))),
        const Duration(seconds: 80),
      );
      expect(s.status, TrainingStatus.finished);
      expect(s.resume(today.add(const Duration(minutes: 10))), isFalse);
      expect(s.start(today), isFalse);
    });
    test('interruption stops all accumulation and serializes reason', () {
      final s = readySession();
      s.start(today);
      expect(
        s.interrupt(
          today.add(const Duration(seconds: 12)),
          reason: 'background',
        ),
        isTrue,
      );
      expect(s.status, TrainingStatus.interrupted);
      expect(s.isCapturing, isFalse);
      final json = s.toJson(at: today.add(const Duration(minutes: 5)));
      expect(json['active_milliseconds'], 12000);
      expect(json['interruption_reason'], 'background');
      expect(s.resume(today.add(const Duration(minutes: 5))), isFalse);
    });
    test('finish paused excludes paused interval', () {
      final s = readySession();
      s.start(today);
      s.pause(today.add(const Duration(seconds: 10)));
      s.finish(today.add(const Duration(minutes: 4)));
      expect(
        s.activeDuration(today.add(const Duration(minutes: 6))),
        const Duration(seconds: 10),
      );
    });
  });
}
