import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/health_import.dart';
import 'package:taiji_app/domain/domain.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'health_import_test.dart' show SyntheticHealth, batch, sample;

void main() {
  test('steps and workouts have a separately sourced daily view, never exercise minutes', () async {
    final r = await HealthImportBatch.fromJson(
      batch([
        sample(
          'step',
          'steps',
          '2026-11-04T09:00:00Z',
          '2026-11-04T09:01:00Z',
          value: 123,
        ),
        sample(
          'other-step',
          'steps',
          '2026-11-04T09:00:00Z',
          '2026-11-04T09:01:00Z',
          source: 'phone',
          watch: false,
          value: 999,
        ),
        sample(
          'work',
          'workout',
          '2026-11-04T09:00:00Z',
          '2026-11-04T09:30:00Z',
          value: 30,
        ),
      ]),
    ).summarize(SyntheticHealth());
    expect(r.days.single.toJson()['steps'], 123);
    expect(r.days.single.toJson()['steps_source'], 'watch');
    expect(r.days.single.toJson()['workout_minutes'], 30);
    expect(r.days.single.exerciseMinutes, isNull);
  });
  test(
    'nap and ambiguity reason survive clock conversion and persistence',
    () async {
      final r = await HealthImportBatch.fromJson(
        batch([
          sample(
            'night',
            'sleep',
            '2026-11-03T22:00:00Z',
            '2026-11-04T06:00:00Z',
          ),
          sample(
            'nap',
            'sleep',
            '2026-11-03T13:00:00Z',
            '2026-11-03T14:00:00Z',
          ),
        ]),
      ).summarize(SyntheticHealth());
      final restored = HealthDay.fromJson(
        Map<String, dynamic>.from(r.days.single.toJson()),
      );
      expect(restored.sleepMinutes, 480);
      expect(restored.naps.single['minutes'], 60);
      final conflict = await HealthImportBatch.fromJson(
        batch([
          sample(
            'night',
            'sleep',
            '2026-11-03T22:00:00Z',
            '2026-11-04T06:00:00Z',
          ),
          sample(
            'awake',
            'sleep',
            '2026-11-04T01:00:00Z',
            '2026-11-04T02:00:00Z',
            value: 2,
          ),
        ]),
      ).summarize(SyntheticHealth());
      expect(conflict.days.single.sleepReason, 'conflicting_stages');
      expect(conflict.days.single.sleepMinutes, isNull);
    },
  );
  test('awake overlapping asleep cannot silently meet a sleep goal', () {
    final summary = aggregateSleep(
      [
        SleepSample(
          id: 'sleep',
          start: DateTime.utc(2026, 11, 3, 22),
          end: DateTime.utc(2026, 11, 4, 6),
          stage: SleepStage.asleep,
          source: 'w',
          zone: 'UTC',
        ),
        SleepSample(
          id: 'awake',
          start: DateTime.utc(2026, 11, 4, 1),
          end: DateTime.utc(2026, 11, 4, 2),
          stage: SleepStage.awake,
          source: 'w',
          zone: 'UTC',
        ),
      ],
      window: SleepWindow(
        wakeDate: DateTime.utc(2026, 11, 4),
        startUtc: DateTime.utc(2026, 11, 3, 12),
        endUtc: DateTime.utc(2026, 11, 4, 12),
        zone: 'UTC',
      ),
      source: 'w',
      asOf: DateTime.utc(2026, 11, 5),
    );
    expect(summary.main, isNull);
    expect(summary.reason, 'conflicting_stages');
  });
  test('explicit missing source is retained and never substituted', () async {
    final imported = await HealthImportBatch.fromJson(
      batch([
        sample(
          's',
          'sleep',
          '2026-11-03T22:00:00Z',
          '2026-11-04T06:00:00Z',
          source: 'new',
        ),
      ]),
    ).summarize(SyntheticHealth(), sleepSource: 'old');
    expect(imported.sleepSource, 'old');
    expect(imported.days.where((d) => d.sleepMinutes != null), isEmpty);
  });
  test(
    'steps-only receipt says records received while state stays unknown',
    () async {
      final p = MemoryPersistence();
      final s = AppStore(p);
      await s.initialize();
      final b = SyntheticHealth()
        ..data = batch([
          sample(
            'step',
            'steps',
            '2026-11-04T09:00:00Z',
            '2026-11-04T09:01:00Z',
            value: 100,
          ),
        ]);
      expect(await s.syncHealth(b), isTrue);
      expect(s.error, isNull);
      expect(
        (s.exportPayload()['state'] as Map)['healthReceipt']['types']['steps'],
        1,
      );
      expect(s.snapshot.state, isNull);
    },
  );
  test(
    'rest completion is civil-day based and legacy undated bool is not today',
    () async {
      var now = DateTime(2026, 11, 4, 23, 59);
      final p = MemoryPersistence();
      await p.save('healthkit', {'restDone': true});
      final s = AppStore(p, clock: () => now);
      await s.initialize();
      expect(s.restDone, isFalse);
      expect(await s.completeRest(true), isTrue);
      expect(s.restDone, isTrue);
      now = DateTime(2026, 11, 5, 0, 1);
      expect(s.restDone, isFalse);
      now = DateTime(2026, 11, 4, 23, 59);
      expect(s.restDone, isTrue);
    },
  );
  test('unknown free text cannot trigger generic exercise advice', () async {
    final s = AppStore(MemoryPersistence());
    await s.initialize();
    await s.sendMessage('训练时头晕');
    expect(s.chat.last['text'], isNot(contains('起势')));
    expect(s.chat.last['source'], 'failed');
  });
  test(
    'sync does not erase historical summaries outside the current window',
    () async {
      final p = MemoryPersistence();
      await p.save('healthkit', {
        'days': [
          HealthDay(
            date: DateTime.utc(2026, 9, 30),
            sleepMinutes: 420,
            source: 'old',
            zone: 'UTC',
          ).toJson(),
        ],
      });
      final s = AppStore(p);
      await s.initialize();
      await s.syncHealth(SyntheticHealth());
      expect(s.days.single.date, DateTime.utc(2026, 9, 30));
    },
  );
}
