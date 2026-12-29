import 'dart:math' as math;

import 'health.dart';

enum EightState {
  qian('乾', '☰', '活跃平稳'),
  dui('兑', '☱', '动后休整'),
  li('离', '☲', '蓄势待动'),
  zhen('震', '☳', '温和启动'),
  xun('巽', '☴', '活跃宜缓'),
  kan('坎', '☵', '休整优先'),
  gen('艮', '☶', '收敛养息'),
  kun('坤', '☷', '安静蓄力');

  const EightState(this.chineseName, this.symbol, this.label);
  final String chineseName, symbol, label;
}

class MetricResult {
  const MetricResult({
    this.value,
    this.raw,
    this.reference,
    this.bit,
    this.validSamples = 0,
    this.reason,
  });
  final double? value;
  final double? raw;
  final double? reference;
  final int? bit;
  final int validSamples;
  final String? reason;
  Map<String, Object?> toJson() => {
    'value': value,
    'raw': raw,
    'reference': reference,
    'bit': bit,
    'valid_samples': validSamples,
    'missing_reason': reason,
  };
}

class StateSnapshot {
  const StateSnapshot({
    required this.asOf,
    required this.sleep,
    required this.activity,
    required this.regularity,
    this.state,
    this.inputIds = const [],
    this.mode = DataMode.healthkit,
    this.source,
    this.zone,
    this.assessmentProvider = 'local',
    this.assessmentModel,
  });
  final DateTime asOf;
  final MetricResult sleep;
  final MetricResult activity;
  final MetricResult regularity;
  final EightState? state;
  final List<String> inputIds;
  final DataMode mode;
  final String? source;
  final String? zone;
  final String assessmentProvider;
  final String? assessmentModel;
  String get ruleVersion =>
      assessmentProvider == 'jev' ? 'jev-choice-1' : stateRuleVersion;
  List<int?> get bitsBottomToTop => [sleep.bit, activity.bit, regularity.bit];
  List<int?> get linesTopToBottom => bitsBottomToTop.reversed.toList();
  List<String> get missingReasons => [
    for (final metric in [sleep, activity, regularity])
      if (metric.reason != null) metric.reason!,
  ];
  Map<String, Object?> toJson() => {
    'as_of': asOf.toIso8601String(),
    'rule_version': ruleVersion,
    'assessment_provider': assessmentProvider,
    if (assessmentModel != null) 'assessment_model': assessmentModel,
    'state': state?.name ?? 'insufficient_data',
    'sleep': sleep.toJson(),
    'activity': activity.toJson(),
    'regularity': regularity.toJson(),
    'bits_bottom_to_top': bitsBottomToTop,
    'input_ids': inputIds,
    'missing_reasons': missingReasons,
    'data_mode': mode.name,
    'source': source,
    'zone': zone,
  };
}

class StateEngine {
  StateSnapshot evaluate(
    List<HealthDay> days, {
    required DateTime asOf,
    int? sleepGoalMinutes,
  }) {
    final date = civilDate(asOf);
    final eligible =
        days
            .where(
              (d) =>
                  d.computationVersion == healthComputationVersion &&
                  d.revisionStatus == 'confirmed_at_query' &&
                  !d.date.isAfter(date) &&
                  !d.date.isBefore(date.subtract(const Duration(days: 31))),
            )
            .toList()
          ..sort((a, b) => b.date.compareTo(a.date));
    final anchor = eligible.isEmpty ? null : eligible.first;
    final mode = anchor?.mode ?? DataMode.healthkit;
    final rows = eligible.where((d) => d.mode == mode).toList();
    final byDate = <DateTime, HealthDay>{};
    final conflicts = <DateTime>{};
    for (final row in rows) {
      final existing = byDate[row.date];
      if (existing != null && !sameHealthValues(existing, row)) {
        conflicts.add(row.date);
      }
      byDate.putIfAbsent(row.date, () => row);
    }
    final current = byDate[date];
    final sleep = _sleep(current, sleepGoalMinutes, conflicts.contains(date));
    final activity = _activity(byDate, conflicts, date, anchor);
    final regularity = _regularity(byDate, conflicts, date, current);
    final bits = [sleep.bit, activity.bit, regularity.bit];
    final index = bits.any((bit) => bit == null)
        ? null
        : 7 - (bits[0]! * 4 + bits[1]! * 2 + bits[2]!);
    return StateSnapshot(
      asOf: asOf,
      sleep: sleep,
      activity: activity,
      regularity: regularity,
      state: index == null ? null : EightState.values[index],
      mode: mode,
      source: anchor?.source,
      zone: anchor?.zone,
      inputIds: List.unmodifiable(rows.map((d) => d.id).toSet()),
    );
  }
}

MetricResult _sleep(HealthDay? day, int? goal, bool conflict) {
  if (goal == null || goal <= 0) {
    return MetricResult(raw: day?.sleepMinutes, reason: 'goal_not_set');
  }
  if (conflict) return const MetricResult(reason: 'conflicting_samples');
  final minutes = day?.sleepMinutes;
  if (minutes == null) return const MetricResult(reason: 'sleep_missing');
  return MetricResult(
    raw: minutes,
    reference: goal.toDouble(),
    value: math.min(100, minutes / goal * 100),
    bit: minutes >= goal ? 1 : 0,
    validSamples: 1,
  );
}

MetricResult _activity(
  Map<DateTime, HealthDay> days,
  Set<DateTime> conflicts,
  DateTime date,
  HealthDay? anchor,
) {
  final recent = [
    for (var i = 1; i <= 3; i++) date.subtract(Duration(days: i)),
  ];
  if (recent.any(conflicts.contains)) {
    return const MetricResult(reason: 'conflicting_samples');
  }
  final recentRows = [
    for (final d in recent)
      if (days[d] != null) days[d]!,
  ];
  if (recentRows.length < 3 ||
      recentRows.any((d) => d.exerciseMinutes == null)) {
    return const MetricResult(reason: 'recent_activity_missing');
  }
  final history = [
    for (var i = 4; i <= 31; i++) date.subtract(Duration(days: i)),
  ];
  if (history.any(conflicts.contains)) {
    return const MetricResult(reason: 'conflicting_samples');
  }
  final historyRows = [
    for (final d in history)
      if (days[d]?.exerciseMinutes != null) days[d]!,
  ];
  if ([
    ...recentRows,
    ...historyRows,
  ].any((d) => d.source != anchor?.source || d.zone != anchor?.zone)) {
    return const MetricResult(reason: 'incomparable_source_or_zone');
  }
  if (historyRows.length < 14) {
    return MetricResult(
      validSamples: historyRows.length,
      reason: 'activity_history_insufficient',
    );
  }
  final reference = _median(
    historyRows.map((d) => d.exerciseMinutes!).toList(),
  );
  if (reference <= 0) {
    return MetricResult(
      reference: reference,
      reason: 'activity_baseline_nonpositive',
    );
  }
  final mean =
      recentRows.fold<double>(0, (sum, d) => sum + d.exerciseMinutes!) / 3;
  final index = mean / reference * 100;
  return MetricResult(
    raw: mean,
    reference: reference,
    value: index,
    bit: index >= 125 ? 1 : 0,
    validSamples: 3,
  );
}

MetricResult _regularity(
  Map<DateTime, HealthDay> days,
  Set<DateTime> conflicts,
  DateTime date,
  HealthDay? current,
) {
  final midpoint = current?.sleepMidpointMinutes;
  if (midpoint == null) return const MetricResult(reason: 'midpoint_missing');
  final dates = [
    for (var i = 1; i <= 14; i++) date.subtract(Duration(days: i)),
  ];
  if (conflicts.contains(date) || dates.any(conflicts.contains)) {
    return const MetricResult(reason: 'conflicting_samples');
  }
  final history = [
    for (final d in dates)
      if (days[d]?.sleepMidpointMinutes != null) days[d]!,
  ];
  if (history.any(
    (d) => d.source != current!.source || d.zone != current.zone,
  )) {
    return const MetricResult(reason: 'incomparable_source_or_zone');
  }
  if (history.length < 7) {
    return MetricResult(
      validSamples: history.length,
      reason: 'regularity_history_insufficient',
    );
  }
  final reference = circularMedian(
    history.map((d) => d.sleepMidpointMinutes!).toList(),
  );
  final shift = shortestClockDistance(midpoint, reference);
  return MetricResult(
    raw: shift,
    reference: reference,
    value: 100 * math.max(0, 1 - shift / 180),
    bit: shift <= 60 ? 1 : 0,
    validSamples: history.length,
  );
}

double shortestClockDistance(double a, double b) {
  final distance = (a - b).abs() % 1440;
  return math.min(distance, 1440 - distance);
}

double circularMedian(List<double> minutes) {
  if (minutes.isEmpty) {
    throw ArgumentError('At least one clock sample is required');
  }
  final sorted = minutes.map((m) => m % 1440).toList()..sort();
  var largestGap = -1.0;
  var first = 0;
  for (var i = 0; i < sorted.length; i++) {
    final next = i + 1 < sorted.length ? sorted[i + 1] : sorted.first + 1440;
    if (next - sorted[i] > largestGap) {
      largestGap = next - sorted[i];
      first = (i + 1) % sorted.length;
    }
  }
  // Start after the largest empty arc. For even samples this picks the midpoint
  // of the median arc (23:50 / 00:10 -> 00:00), never the arithmetic clock mean.
  var best = 0.0;
  var bestCost = double.infinity;
  for (var rotation = 0; rotation < sorted.length; rotation++) {
    final start = (first + rotation) % sorted.length;
    final unwrapped = [
      for (var j = 0; j < sorted.length; j++)
        sorted[(start + j) % sorted.length] +
            (start + j >= sorted.length ? 1440.0 : 0.0),
    ];
    final candidate = _median(unwrapped) % 1440;
    final cost = sorted.fold<double>(
      0,
      (sum, m) => sum + shortestClockDistance(m, candidate),
    );
    if (cost < bestCost - 1e-9) {
      best = candidate;
      bestCost = cost;
    }
  }
  return best;
}

double _median(List<double> values) {
  final sorted = [...values]..sort();
  final middle = sorted.length ~/ 2;
  return sorted.length.isOdd
      ? sorted[middle]
      : (sorted[middle - 1] + sorted[middle]) / 2;
}
