import 'state_engine.dart';

typedef JevTransport = Future<Map<String, dynamic>> Function(
  Map<String, Object?> request,
);

class JevStateResult {
  const JevStateResult({
    required this.state,
    required this.bits,
    required this.model,
    required this.confidence,
  });
  final EightState state;
  final List<int> bits;
  final String model;
  final Map<String, double> confidence;

  StateSnapshot applyTo(StateSnapshot source) {
    MetricResult metric(MetricResult original, int bit) => MetricResult(
      value: original.value,
      raw: original.raw,
      reference: original.reference,
      bit: bit,
      validSamples: original.validSamples,
      reason: original.reason,
    );
    return StateSnapshot(
      asOf: source.asOf,
      sleep: metric(source.sleep, bits[0]),
      activity: metric(source.activity, bits[1]),
      regularity: metric(source.regularity, bits[2]),
      state: state,
      inputIds: source.inputIds,
      mode: source.mode,
      source: source.source,
      zone: source.zone,
      assessmentProvider: 'jev',
      assessmentModel: model,
    );
  }
}

class JevStateService {
  const JevStateService(this.transport);
  final JevTransport transport;

  Future<JevStateResult?> assess(StateSnapshot snapshot) async {
    final sleep = snapshot.sleep;
    final activity = snapshot.activity;
    final regularity = snapshot.regularity;
    if (snapshot.state == null ||
        sleep.raw == null ||
        sleep.reference == null ||
        activity.raw == null ||
        activity.reference == null ||
        regularity.raw == null) {
      return null;
    }

    final response = await transport({
      'model': 'jev-latest',
      'state': {
        'sleep_minutes': sleep.raw,
        'sleep_goal_minutes': sleep.reference,
        'recent_activity_minutes': activity.raw,
        'activity_baseline_minutes': activity.reference,
        'sleep_midpoint_deviation_minutes': regularity.raw,
      },
      'questions': {
        'sleep': _choice(
          'Did the sleep duration reach the personal sleep goal?',
          {
            'met': 'Sleep duration reached or exceeded the goal.',
            'not_met': 'Sleep duration is below the goal.',
          },
        ),
        'activity': _choice(
          'Is recent activity at least 125 percent of the personal baseline?',
          {
            'high': 'Recent activity is at least 125 percent of baseline.',
            'not_high': 'Recent activity is below 125 percent of baseline.',
          },
        ),
        'regularity': _choice(
          'Is the sleep midpoint deviation at most 60 minutes?',
          {
            'regular': 'Sleep midpoint deviation is 60 minutes or less.',
            'irregular': 'Sleep midpoint deviation is greater than 60 minutes.',
          },
        ),
      },
    });
    final answers = response['answers'];
    final model = response['model'];
    if (answers is! Map || model is! String || model.isEmpty) {
      throw const FormatException('Invalid Jev response');
    }
    final confidence = <String, double>{};
    int bit(String key, String yes, String no) {
      final answer = answers[key];
      if (answer is! Map || answer['type'] != 'choice') {
        throw const FormatException('Invalid Jev choice');
      }
      final choice = answer['choice'];
      final certainty = answer['confidence'];
      if ((choice != yes && choice != no) ||
          certainty is! num ||
          !certainty.isFinite ||
          certainty < 0 ||
          certainty > 1) {
        throw const FormatException('Invalid Jev choice');
      }
      confidence[key] = certainty.toDouble();
      return choice == yes ? 1 : 0;
    }

    final bits = [
      bit('sleep', 'met', 'not_met'),
      bit('activity', 'high', 'not_high'),
      bit('regularity', 'regular', 'irregular'),
    ];
    final index = 7 - (bits[0] * 4 + bits[1] * 2 + bits[2]);
    return JevStateResult(
      state: EightState.values[index],
      bits: List.unmodifiable(bits),
      model: model,
      confidence: Map.unmodifiable(confidence),
    );
  }
}

Map<String, Object?> _choice(
  String instructions,
  Map<String, String> criteria,
) => {'type': 'choice', 'instructions': instructions, 'criteria': criteria};
