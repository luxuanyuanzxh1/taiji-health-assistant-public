import 'jev_state.dart';

/// Selects an occasional generic cue; scores do not prove a specific mistake.
class JevCoach {
  JevCoach(this.transport, this.speak, {DateTime Function()? clock})
    : clock = clock ?? DateTime.now;
  final DateTime Function() clock;
  final JevTransport transport;
  final Future<void> Function(String) speak;
  DateTime? _lastRequest, _lastReminder, _latestObservation;
  final Map<String, DateTime> _mismatchSince = {};
  Map<String, num> _latestScores = {};
  bool _pending = false;
  int _generation = 0;

  void reset() {
    _generation++;
    _mismatchSince.clear();
    _latestScores = {};
    _latestObservation = null;
  }

  Future<void> observe(
    DateTime now,
    Map<String, num> scores, {
    required bool active,
  }) async {
    if (!active || scores.isEmpty) {
      reset();
      return;
    }
    if (_latestObservation != null &&
        now.difference(_latestObservation!) >
            const Duration(milliseconds: 1500)) {
      reset();
    }
    _latestScores = Map.of(scores);
    _latestObservation = now;
    for (final key in ['arms', 'torso', 'legs']) {
      final score = scores[key];
      if (score != null && score < 70) {
        _mismatchSince.putIfAbsent(key, () => now);
      } else {
        _mismatchSince.remove(key);
      }
    }
    if (_mismatchSince.isEmpty) {
      reset();
      return;
    }
    final seconds = _mismatchSince.values
        .map((start) => now.difference(start).inSeconds)
        .reduce((a, b) => a > b ? a : b);
    if (seconds < 8 ||
        _pending ||
        (_lastRequest != null &&
            now.difference(_lastRequest!).inSeconds < 30) ||
        (_lastReminder != null &&
            now.difference(_lastReminder!).inSeconds < 30)) {
      return;
    }
    _lastRequest = now;
    _pending = true;
    final generation = _generation;
    try {
      final result = await transport({
        'model': 'jev-latest',
        'state': {
          'arms_score': scores['arms'] ?? -1,
          'torso_score': scores['torso'] ?? -1,
          'legs_score': scores['legs'] ?? -1,
          'mismatch_seconds': seconds,
          'seconds_since_reminder': _lastReminder == null
              ? -1
              : now.difference(_lastReminder!).inSeconds,
        },
        'questions': {
          'reminder': {
            'type': 'choice',
            'instructions': 'Select at most one gentle reminder based on sustained comparison scores; -1 means missing. Prefer wait when uncertain.',
            'criteria': {
              'wait': 'Do not interrupt now.',
              'arms': 'Invite the user to compare their arm position with the demonstration.',
              'torso': 'Invite the user to compare their torso position with the demonstration.',
              'legs': 'Invite the user to compare their leg position with the demonstration.',
            },
          },
        },
      });
      if (generation != _generation) return;
      final answer = (result['answers'] as Map?)?['reminder'];
      if (answer is! Map || answer['type'] != 'choice') return;
      final choice = answer['choice'];
      if (choice is! String ||
          !scores.containsKey(choice) ||
          scores[choice]! >= 70 ||
          !_latestScores.containsKey(choice) ||
          _latestScores[choice]! >= 70 ||
          !_mismatchSince.containsKey(choice) ||
          _latestObservation!.difference(_mismatchSince[choice]!).inSeconds <
              8) {
        return;
      }
      final cue = {
        'arms': '可以对照示范，留意手臂动作。',
        'torso': '可以对照示范，留意身体姿态。',
        'legs': '可以对照示范，留意腿部动作。',
      }[choice];
      if (cue == null) return;
      _lastReminder = clock();
      await speak(cue);
    } catch (_) {
      // A failed model request never interrupts practice.
    } finally {
      _pending = false;
    }
  }
}
