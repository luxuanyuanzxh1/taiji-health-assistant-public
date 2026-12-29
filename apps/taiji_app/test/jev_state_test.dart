import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/domain/jev_state.dart';
import 'package:taiji_app/domain/state_engine.dart';

StateSnapshot sample({bool missing = false}) => StateSnapshot(
  asOf: DateTime(2026, 11, 7),
  sleep: MetricResult(raw: 480, reference: 480, value: 100, bit: 1),
  activity: MetricResult(raw: 45, reference: 30, value: 150, bit: 1),
  regularity: missing
      ? const MetricResult(reason: 'midpoint_missing')
      : const MetricResult(raw: 30, reference: 180, value: 83, bit: 1),
  state: missing ? null : EightState.qian,
  inputIds: const ['private-id'],
  source: 'private-source',
);

void main() {
  test(
    'sends only the three necessary summaries and maps Jev decisions',
    () async {
      Map<String, Object?>? captured;
      final service = JevStateService((request) async {
        captured = request;
        return {
          'model': 'jev-1.13.0',
          'answers': {
            'sleep': {'type': 'choice', 'choice': 'met', 'confidence': 0.9},
            'activity': {'type': 'choice', 'choice': 'high', 'confidence': 0.8},
            'regularity': {
              'type': 'choice',
              'choice': 'regular',
              'confidence': 0.85,
            },
          },
        };
      });
      final result = await service.assess(sample());
      expect(result!.state, EightState.qian);
      expect(result.bits, [1, 1, 1]);
      expect(result.model, 'jev-1.13.0');
      expect(captured!['model'], 'jev-latest');
      expect(captured!['questions'], hasLength(3));
      final state = captured!['state'] as Map<String, Object?>;
      expect(state.keys.toSet(), {
        'sleep_minutes',
        'sleep_goal_minutes',
        'recent_activity_minutes',
        'activity_baseline_minutes',
        'sleep_midpoint_deviation_minutes',
      });
      expect(state.toString(), isNot(contains('private')));
      final applied = result.applyTo(sample());
      expect(applied.state, EightState.qian);
      expect(applied.bitsBottomToTop, [1, 1, 1]);
      expect(applied.assessmentProvider, 'jev');
      expect(applied.assessmentModel, 'jev-1.13.0');
      expect(applied.ruleVersion, 'jev-choice-1');
    },
  );

  test('missing health dimension does not invoke the model', () async {
    var calls = 0;
    final result = await JevStateService((_) async {
      calls++;
      return {};
    }).assess(sample(missing: true));
    expect(result, isNull);
    expect(calls, 0);
  });

  test('unknown, missing or malformed decisions are rejected', () async {
    final service = JevStateService(
      (_) async => {
        'model': 'jev-1.13.0',
        'answers': {
          'sleep': {'type': 'choice', 'choice': 'invented', 'confidence': 0.9},
        },
      },
    );
    await expectLater(service.assess(sample()), throwsFormatException);
  });
}
