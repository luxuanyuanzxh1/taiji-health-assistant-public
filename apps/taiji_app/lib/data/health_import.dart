import '../domain/health.dart';
import '../domain/sleep.dart';
import 'apple_bridge.dart';

class HealthRecord {
  HealthRecord._(
    this.id,
    this.type,
    this.start,
    this.end,
    this.sourceId,
    this.sourceName,
    this.zone,
    this.value,
    this.isWatch,
  );
  final String id, type, sourceId, sourceName;
  final DateTime start, end;
  final String? zone;
  final double value;
  final bool isWatch;
  factory HealthRecord.fromJson(Map<String, dynamic> j) {
    try {
      final type = j['type'] as String;
      final start = DateTime.parse(j['start'] as String).toUtc();
      final end = DateTime.parse(j['end'] as String).toUtc();
      if (!['sleep', 'exercise', 'steps', 'workout'].contains(type) ||
          end.isBefore(start) ||
          (type == 'sleep' && !end.isAfter(start)) ||
          !(j['value'] as num).isFinite ||
          (j['value'] as num) < 0 ||
          (j['source_id'] as String).isEmpty) {
        throw const FormatException('Invalid health record');
      }
      // A source name alone is never Watch evidence.
      final product = j['product_type'] as String?;
      return HealthRecord._(
        j['id'] as String,
        type,
        start,
        end,
        j['source_id'] as String,
        j['source_name'] as String,
        j['zone'] as String?,
        (j['value'] as num).toDouble(),
        product?.startsWith('Watch') == true,
      );
    } catch (_) {
      throw const FormatException('Invalid health record');
    }
  }
}

class HealthSource {
  const HealthSource(this.id, this.name, this.watch);
  final String id, name;
  final bool watch;
}

class HealthImportResult {
  const HealthImportResult(
    this.days,
    this.sleepSource,
    this.exerciseSource, {
    this.stepsSource,
    this.workoutSource,
  });
  final List<HealthDay> days;
  final String? sleepSource, exerciseSource;
  final String? stepsSource, workoutSource;
}

class HealthImportBatch {
  HealthImportBatch._(
    this.id,
    this.lastRead,
    this.zone,
    this.records,
    this.windows,
  );
  final String id, zone;
  final DateTime lastRead;
  final List<HealthRecord> records;
  final List<Map<String, dynamic>> windows;
  factory HealthImportBatch.fromJson(Map<String, dynamic> j) {
    try {
      final windows = (j['windows'] as List)
          .map((w) => Map<String, dynamic>.from(w as Map))
          .toList();
      for (final w in windows) {
        DateTime.parse(w['date'] as String);
        for (final key in [
          'sleep_start',
          'sleep_end',
          'day_start',
          'day_end',
        ]) {
          DateTime.parse(w[key] as String);
        }
      }
      return HealthImportBatch._(
        j['batch_id'] as String,
        DateTime.parse(j['last_read'] as String).toUtc(),
        j['zone'] as String,
        (j['records'] as List)
            .map(
              (r) => HealthRecord.fromJson(Map<String, dynamic>.from(r as Map)),
            )
            .toList(),
        windows,
      );
    } catch (_) {
      throw const FormatException('Invalid health batch');
    }
  }
  List<HealthSource> sources(String type) {
    final unique = <String, HealthSource>{};
    for (final r in records.where((r) => r.type == type)) {
      final old = unique[r.sourceId];
      unique[r.sourceId] = HealthSource(
        r.sourceId,
        r.sourceName,
        r.isWatch || old?.watch == true,
      );
    }
    return unique.values.toList()..sort((a, b) {
      final rank = (b.watch ? 1 : 0) - (a.watch ? 1 : 0);
      return rank == 0 ? a.id.compareTo(b.id) : rank;
    });
  }

  Future<HealthImportResult> summarize(
    AppleBridge bridge, {
    String? sleepSource,
    String? exerciseSource,
    String? stepsSource,
    String? workoutSource,
  }) async {
    String? select(String type, String? preferred) {
      final options = sources(type);
      return preferred ?? options.firstOrNull?.id;
    }

    final sleep = select('sleep', sleepSource),
        exercise = select('exercise', exerciseSource);
    final steps = select('steps', stepsSource),
        workout = select('workout', workoutSource);
    final source =
        'healthkit:sleep=${sleep ?? "unknown"};exercise=${exercise ?? "unknown"}';
    String label(String type, String? id) {
      final options = sources(type);
      final selected = options.where((s) => s.id == id).firstOrNull;
      if (selected == null) return id == null ? '未知' : '已选来源（$id）暂缺记录';
      final duplicateName =
          options.where((s) => s.name == selected.name).length > 1;
      return duplicateName ? '${selected.name}（${selected.id}）' : selected.name;
    }

    final description =
        '睡眠：${label('sleep', sleep)}；运动：${label('exercise', exercise)}';
    final rows = <HealthDay>[];
    final midpoints = <DateTime>[];
    final midpointRows = <int>[];
    for (final w in windows) {
      final date = DateTime.parse(w['date'] as String);
      final start = DateTime.parse(w['sleep_start'] as String).toUtc(),
          end = DateTime.parse(w['sleep_end'] as String).toUtc();
      final selected = records
          .where(
            (r) =>
                r.type == 'sleep' &&
                r.sourceId == sleep &&
                r.end.isAfter(start) &&
                r.start.isBefore(end),
          )
          .toList();
      final stages = {
        0: SleepStage.inBed,
        1: SleepStage.asleep,
        2: SleepStage.awake,
        3: SleepStage.core,
        4: SleepStage.deep,
        5: SleepStage.rem,
      };
      final summary = aggregateSleep(
        selected
            .where((r) => stages.containsKey(r.value.toInt()))
            .map(
              (r) => SleepSample(
                id: r.id,
                start: r.start,
                end: r.end,
                stage: stages[r.value.toInt()]!,
                source: r.sourceId,
                zone: zone,
              ),
            )
            .toList(),
        window: SleepWindow(
          wakeDate: date,
          startUtc: start,
          endUtc: end,
          zone: zone,
        ),
        source: sleep ?? '',
        asOf: lastRead,
      );
      final dayStart = DateTime.parse(w['day_start'] as String).toUtc(),
          dayEnd = DateTime.parse(w['day_end'] as String).toUtc();
      double? total(String type, String? selectedSource) {
        final activity = records.where(
          (r) =>
              r.type == type &&
              r.sourceId == selectedSource &&
              (r.end.isAfter(dayStart) ||
                  (r.start == r.end && r.start == dayStart)) &&
              r.start.isBefore(dayEnd) &&
              !r.end.isAfter(lastRead),
        );
        double? amount;
        for (final r in activity) {
          final a = r.start.isBefore(dayStart) ? dayStart : r.start,
              b = r.end.isAfter(dayEnd) ? dayEnd : r.end;
          amount =
              (amount ?? 0) +
              (r.start == r.end
                  ? r.value
                  : r.value *
                        b.difference(a).inMicroseconds /
                        r.end.difference(r.start).inMicroseconds);
        }
        return amount;
      }

      final minutes = total('exercise', exercise),
          stepCount = total('steps', steps),
          workoutMinutes = total('workout', workout);
      if (summary.main == null &&
          minutes == null &&
          stepCount == null &&
          workoutMinutes == null &&
          selected.isEmpty) {
        continue;
      }
      if (summary.main != null &&
          selected
              .where((r) => r.value != 0 && r.value != 2)
              .every((r) => r.zone == zone)) {
        midpointRows.add(rows.length);
        midpoints.add(summary.main!.midpointUtc);
      }
      rows.add(
        HealthDay(
          date: date,
          sleepMinutes: summary.main?.minutes,
          sleepReason: summary.reason,
          naps: summary.main == null
              ? const []
              : summary.naps
                    .map(
                      (n) => <String, dynamic>{
                        'start': n.startUtc.toIso8601String(),
                        'end': n.endUtc.toIso8601String(),
                        'minutes': n.minutes,
                      },
                    )
                    .toList(),
          exerciseMinutes: minutes,
          steps: stepCount,
          workoutMinutes: workoutMinutes,
          stepsSource: steps,
          workoutSource: workout,
          source: source,
          sourceDescription: description,
          confirmedAt: lastRead.toUtc().toIso8601String(),
          zone: zone,
        ),
      );
    }
    if (midpoints.isNotEmpty) {
      final reply = await bridge.healthClock(id, midpoints);
      if (!reply.ok) throw const FormatException('Clock conversion failed');
      final values = reply.data['minutes'] as List;
      if (values.length != midpoints.length) {
        throw const FormatException('Clock conversion failed');
      }
      for (var i = 0; i < values.length; i++) {
        final index = midpointRows[i], old = rows[index];
        rows[index] = HealthDay(
          date: old.date,
          sleepMinutes: old.sleepMinutes,
          sleepReason: old.sleepReason,
          naps: old.naps,
          sleepMidpointMinutes: (values[i] as num).toDouble(),
          exerciseMinutes: old.exerciseMinutes,
          steps: old.steps,
          workoutMinutes: old.workoutMinutes,
          stepsSource: old.stepsSource,
          workoutSource: old.workoutSource,
          source: source,
          sourceDescription: description,
          confirmedAt: lastRead.toUtc().toIso8601String(),
          zone: zone,
        );
      }
    }
    return HealthImportResult(
      rows,
      sleep,
      exercise,
      stepsSource: steps,
      workoutSource: workout,
    );
  }
}
