import 'health.dart';

class PeriodStatistics {
  const PeriodStatistics({
    required this.start,
    required this.end,
    required this.calendarDays,
    required this.sleepValidDays,
    required this.exerciseValidDays,
    this.totalSleepMinutes,
    this.totalExerciseMinutes,
    this.source,
    this.zone,
    required this.mode,
  });
  final DateTime start, end;
  final int calendarDays, sleepValidDays, exerciseValidDays;
  final double? totalSleepMinutes, totalExerciseMinutes;
  final String? source, zone;
  final DataMode mode;
  double? get averageSleepMinutes =>
      sleepValidDays == 0 ? null : totalSleepMinutes! / sleepValidDays;
  double? get averageExerciseMinutes =>
      exerciseValidDays == 0 ? null : totalExerciseMinutes! / exerciseValidDays;
  Map<String, Object?> toJson() => {
    'start': start.toIso8601String(),
    'end': end.toIso8601String(),
    'calendar_days': calendarDays,
    'sleep_valid_days': sleepValidDays,
    'exercise_valid_days': exerciseValidDays,
    'total_sleep_minutes': totalSleepMinutes,
    'total_exercise_minutes': totalExerciseMinutes,
    'average_sleep_minutes': averageSleepMinutes,
    'average_exercise_minutes': averageExerciseMinutes,
    'source': source,
    'zone': zone,
    'data_mode': mode.name,
    'rule_version': stateRuleVersion,
  };
  static PeriodStatistics calculate(
    List<HealthDay> days, {
    required DateTime start,
    required DateTime end,
    required String source,
    required String zone,
    required DataMode mode,
  }) {
    final first = civilDate(start), last = civilDate(end);
    if (last.isBefore(first)) {
      throw ArgumentError('Period ends before it starts');
    }
    final byDate = <DateTime, HealthDay>{};
    final conflicts = <DateTime>{};
    for (final row in days.where(
      (d) =>
          d.source == source &&
          d.zone == zone &&
          d.mode == mode &&
          !d.date.isBefore(first) &&
          !d.date.isAfter(last),
    )) {
      if (byDate[row.date] != null &&
          !sameHealthValues(byDate[row.date]!, row)) {
        conflicts.add(row.date);
      }
      byDate.putIfAbsent(row.date, () => row);
    }
    final valid = byDate.entries
        .where((e) => !conflicts.contains(e.key))
        .map((e) => e.value);
    final sleep = valid.map((d) => d.sleepMinutes).whereType<double>().toList();
    final exercise = valid
        .map((d) => d.exerciseMinutes)
        .whereType<double>()
        .toList();
    return PeriodStatistics(
      start: first,
      end: last,
      calendarDays: last.difference(first).inDays + 1,
      sleepValidDays: sleep.length,
      exerciseValidDays: exercise.length,
      totalSleepMinutes: sleep.isEmpty ? null : sleep.reduce((a, b) => a + b),
      totalExerciseMinutes: exercise.isEmpty
          ? null
          : exercise.reduce((a, b) => a + b),
      source: source,
      zone: zone,
      mode: mode,
    );
  }
}
