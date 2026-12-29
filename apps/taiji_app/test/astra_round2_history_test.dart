import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/domain.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'health_import_test.dart' show SyntheticHealth, batch, sample;

void main() {
  test(
    'historical names do not masquerade as current source availability',
    () async {
      final p = MemoryPersistence();
      final s = AppStore(p);
      await s.initialize();
      final b = SyntheticHealth()
        ..data = batch([
          sample(
            'a',
            'sleep',
            '2026-11-03T22:00:00Z',
            '2026-11-04T06:00:00Z',
            source: 'A',
          ),
        ]);
      await s.syncHealth(b);
      final a = s.days.single.source;
      b.data = jsonDecode(
        jsonEncode(
              batch([
                sample(
                  'b',
                  'sleep',
                  '2026-11-04T22:00:00Z',
                  '2026-11-05T06:00:00Z',
                  source: 'B',
                ),
              ]),
            )
            .replaceAll('2026-11-03', '2026-11-04')
            .replaceAll('2026-11-04T15', '2026-11-05T15'),
      ) as Map<String, dynamic>;
      final w = b.data['windows'][0] as Map;
      w['date'] = '2026-11-05';
      w['sleep_start'] = '2026-11-04T12:00:00Z';
      w['sleep_end'] = '2026-11-05T12:00:00Z';
      w['day_start'] = '2026-11-05T00:00:00Z';
      w['day_end'] = '2026-11-06T00:00:00Z';
      await s.syncHealth(b);
      expect(s.sourceForType('sleep'), 'A');
      expect(s.healthSources('sleep').length, 2);
      expect(s.currentHealthSources('sleep').map((r) => r['id']), ['B']);
      await s.syncHealth(b, sleepSource: 'B');
      final newer = s.days.last.source;
      expect(s.describeSource(a), isNot(s.describeSource(newer)));
    },
  );
  test(
    'outside query window becomes explicitly unreconciled historical snapshot',
    () async {
      final p = MemoryPersistence();
      p.values['healthkit'] = {
        'firstRun': false,
        'days': [
          HealthDay(
            date: DateTime.utc(2025, 1, 1),
            sleepMinutes: 420,
            source: 'watch',
            zone: 'UTC',
          ).toJson(),
        ],
      };
      p.values['settings'] = {'mode': 'healthkit', 'firstRun': false};
      final s = AppStore(p);
      await s.initialize();
      final b = SyntheticHealth()..data = batch([]);
      await s.syncHealth(b);
      final row = s.days.single.toJson();
      expect(row['sleep_minutes'], 420);
      expect(row['record_kind'], 'historical_snapshot');
      expect(row['revision_status'], 'not_reconciled');
      expect(row['computation_version'], 'health-aggregate-0.2');
    },
  );
  test('new rules change version while legacy derived days remain explicitly unknown', () {
    final d = HealthDay(
      date: DateTime.utc(2026, 11, 4),
      source: 'watch',
      zone: 'UTC',
    );
    final old = Map<String, dynamic>.from(d.toJson())
      ..remove('computation_version');
    expect(d.toJson()['computation_version'], 'health-aggregate-0.2');
    expect(
      HealthDay.fromJson(old).toJson()['computation_version'],
      'legacy-unknown',
    );
    expect(
      StateEngine().evaluate([], asOf: DateTime.utc(2026, 11, 5)).ruleVersion,
      'objective-0.2',
    );
  });
}
