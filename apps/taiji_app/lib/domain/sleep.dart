import 'health.dart';

enum SleepStage { inBed, awake, asleep, core, deep, rem }

class SleepSample {
  const SleepSample({
    required this.id,
    required this.start,
    required this.end,
    required this.stage,
    required this.source,
    required this.zone,
  });
  final String id;
  final DateTime start;
  final DateTime end;
  final SleepStage stage;
  final String source;
  final String zone;
}

// The native Calendar supplies these UTC bounds for local noon-to-noon. Their
// elapsed length may be 23 or 25 hours. Dart never guesses an IANA offset.
class SleepWindow {
  const SleepWindow({
    required this.wakeDate,
    required this.startUtc,
    required this.endUtc,
    required this.zone,
  });
  final DateTime wakeDate;
  final DateTime startUtc;
  final DateTime endUtc;
  final String zone;
}

class SleepSegment {
  const SleepSegment({
    required this.startUtc,
    required this.endUtc,
    required this.minutes,
  });
  final DateTime startUtc;
  final DateTime endUtc;
  final double minutes;
  DateTime get midpointUtc => startUtc.add(
    Duration(microseconds: endUtc.difference(startUtc).inMicroseconds ~/ 2),
  );
}

class SleepSummary {
  const SleepSummary({
    required this.wakeDate,
    this.main,
    this.naps = const [],
    this.reason,
  });
  final DateTime wakeDate;
  final SleepSegment? main;
  final List<SleepSegment> naps;
  final String? reason;
}

SleepSummary aggregateSleep(
  List<SleepSample> samples, {
  required SleepWindow window,
  required String source,
  required DateTime asOf,
}) {
  final date = civilDate(window.wakeDate);
  final selected = samples
      .where(
        (s) =>
            s.source == source &&
            s.stage != SleepStage.inBed &&
            s.end.isAfter(window.startUtc) &&
            s.start.isBefore(window.endUtc),
      )
      .toList();
  if (selected.any((s) => s.zone != window.zone)) {
    return SleepSummary(wakeDate: date, reason: 'incomparable_zone');
  }
  final awake = selected.where((s) => s.stage == SleepStage.awake);
  if (awake.any(
    (a) => selected.any(
      (s) =>
          s.stage != SleepStage.awake &&
          a.start.isBefore(s.end) &&
          a.end.isAfter(s.start),
    ),
  )) {
    return SleepSummary(wakeDate: date, reason: 'conflicting_stages');
  }
  selected.removeWhere((s) => s.stage == SleepStage.awake);
  final identities = <String, SleepSample>{};
  for (final s in selected) {
    final previous = identities[s.id];
    if (previous != null &&
        (previous.start != s.start ||
            previous.end != s.end ||
            previous.stage != s.stage)) {
      return SleepSummary(wakeDate: date, reason: 'conflicting_samples');
    }
    identities[s.id] = s;
  }
  final intervals = <SleepSegment>[];
  for (final s in selected) {
    final start = s.start.isBefore(window.startUtc) ? window.startUtc : s.start;
    final end = s.end.isAfter(window.endUtc) ? window.endUtc : s.end;
    if (end.isAfter(start)) {
      intervals.add(
        SleepSegment(
          startUtc: start.toUtc(),
          endUtc: end.toUtc(),
          minutes: end.difference(start).inMicroseconds / 60000000,
        ),
      );
    }
  }
  if (intervals.isEmpty) {
    return SleepSummary(
      wakeDate: date,
      reason: selected.any((s) => s.end.isAfter(asOf))
          ? 'sleep_not_finished'
          : 'sleep_missing',
    );
  }
  intervals.sort((a, b) => a.startUtc.compareTo(b.startUtc));
  final union = <SleepSegment>[];
  for (final interval in intervals) {
    if (union.isEmpty || interval.startUtc.isAfter(union.last.endUtc)) {
      union.add(interval);
      continue;
    }
    final last = union.removeLast();
    final end = interval.endUtc.isAfter(last.endUtc)
        ? interval.endUtc
        : last.endUtc;
    union.add(
      SleepSegment(
        startUtc: last.startUtc,
        endUtc: end,
        minutes: end.difference(last.startUtc).inMicroseconds / 60000000,
      ),
    );
  }
  final candidates = <SleepSegment>[];
  for (final interval in union) {
    if (candidates.isEmpty ||
        interval.startUtc.difference(candidates.last.endUtc) >
            const Duration(minutes: 90)) {
      candidates.add(interval);
      continue;
    }
    final last = candidates.removeLast();
    candidates.add(
      SleepSegment(
        startUtc: last.startUtc,
        endUtc: interval.endUtc,
        minutes: last.minutes + interval.minutes,
      ),
    );
  }
  // Group before rejecting unfinished sleep; otherwise an early completed stage
  // of the same night could masquerade as the whole main sleep.
  candidates.removeWhere(
    (candidate) => selected.any(
      (s) =>
          s.end.isAfter(asOf) &&
          s.start.isBefore(candidate.endUtc) &&
          s.end.isAfter(candidate.startUtc),
    ),
  );
  if (candidates.isEmpty) {
    return SleepSummary(wakeDate: date, reason: 'sleep_not_finished');
  }
  candidates.sort((a, b) => b.minutes.compareTo(a.minutes));
  if (candidates.length > 1 && candidates[0].minutes == candidates[1].minutes) {
    return SleepSummary(
      wakeDate: date,
      reason: 'ambiguous_main_sleep',
      naps: List.unmodifiable(candidates),
    );
  }
  return SleepSummary(
    wakeDate: date,
    main: candidates.first,
    naps: List.unmodifiable(candidates.skip(1)),
  );
}
