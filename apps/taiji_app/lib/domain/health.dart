const stateRuleVersion = 'objective-0.2';
const healthComputationVersion = 'health-aggregate-0.2';

enum DataMode { demo, healthkit }

// A UTC DateTime is used as a civil-date key, not as a midnight instant.
DateTime civilDate(DateTime value) =>
    DateTime.utc(value.year, value.month, value.day);

class HealthDay {
  HealthDay({
    required DateTime date,
    this.sleepMinutes,
    this.sleepMidpointMinutes,
    this.exerciseMinutes,
    this.steps,
    this.workoutMinutes,
    this.stepsSource,
    this.workoutSource,
    this.naps = const [],
    this.sleepReason,
    this.computationVersion = healthComputationVersion,
    this.recordKind = 'queried_summary',
    this.revisionStatus = 'confirmed_at_query',
    this.confirmedAt,
    this.sourceDescription,
    this.fieldSources = const {},
    required this.source,
    required this.zone,
    this.mode = DataMode.healthkit,
    String? id,
  }) : date = civilDate(date),
       id = id ?? '${source}_${civilDate(date).toIso8601String()}';
  final DateTime date;
  final double? sleepMinutes;
  final double? sleepMidpointMinutes;
  final double? exerciseMinutes;
  final double? steps, workoutMinutes;
  final String? stepsSource, workoutSource;
  final List<Map<String, dynamic>> naps;
  final String? sleepReason, confirmedAt, sourceDescription;
  final String computationVersion, recordKind, revisionStatus;
  final String source;
  final Map<String, String> fieldSources;
  final String zone;
  final DataMode mode;
  final String id;
  Map<String, Object?> toJson() => {
    'id': id,
    'date': date.toIso8601String().substring(0, 10),
    'sleep_minutes': sleepMinutes,
    'sleep_midpoint_minutes': sleepMidpointMinutes,
    'exercise_minutes': exerciseMinutes,
    'steps': steps,
    'workout_minutes': workoutMinutes,
    'steps_source': stepsSource,
    'workout_source': workoutSource,
    'naps': naps,
    'sleep_reason': sleepReason,
    'computation_version': computationVersion,
    'record_kind': recordKind,
    'revision_status': revisionStatus,
    'confirmed_at': confirmedAt,
    'source_description': sourceDescription,
    if (fieldSources.isNotEmpty) 'field_sources': fieldSources,
    'source': source,
    'zone': zone,
    'data_mode': mode.name,
  };
  factory HealthDay.fromJson(Map<String, dynamic> json) => HealthDay(
    id: json['id'] as String,
    date: DateTime.parse(json['date'] as String),
    sleepMinutes: (json['sleep_minutes'] as num?)?.toDouble(),
    sleepMidpointMinutes: (json['sleep_midpoint_minutes'] as num?)?.toDouble(),
    exerciseMinutes: (json['exercise_minutes'] as num?)?.toDouble(),
    steps: (json['steps'] as num?)?.toDouble(),
    workoutMinutes: (json['workout_minutes'] as num?)?.toDouble(),
    stepsSource: json['steps_source'] as String?,
    workoutSource: json['workout_source'] as String?,
    naps: (json['naps'] as List? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList(),
    sleepReason: json['sleep_reason'] as String?,
    computationVersion:
        json['computation_version'] as String? ?? 'legacy-unknown',
    recordKind: json['record_kind'] as String? ?? 'legacy_snapshot',
    revisionStatus: json['revision_status'] as String? ?? 'not_reconciled',
    confirmedAt: json['confirmed_at'] as String?,
    sourceDescription: json['source_description'] as String?,
    fieldSources: Map<String, String>.from(json['field_sources'] as Map? ?? {}),
    source: json['source'] as String,
    zone: json['zone'] as String,
    mode: DataMode.values.byName(json['data_mode'] as String),
  );
}

// Duplicate deliveries do not create extra days; contradictory values stay unknown.
bool sameHealthValues(HealthDay a, HealthDay b) =>
    a.sleepMinutes == b.sleepMinutes &&
    a.sleepMidpointMinutes == b.sleepMidpointMinutes &&
    a.exerciseMinutes == b.exerciseMinutes &&
    a.source == b.source &&
    a.zone == b.zone;
