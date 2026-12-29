import 'dart:convert';
import 'dart:math' as math;

import 'health.dart';

/// A sample is identified by the native matching observation, not event delivery.
class ScoreHistory {
  ScoreHistory();
  ScoreHistory.fromJson(List<dynamic> rows) {
    for (final row in rows) {
      final item = Map<String, dynamic>.from(row as Map);
      samples.add(item);
      _ids.add(item['observation_id'] as String);
    }
  }
  final samples = <Map<String, dynamic>>[];
  final _ids = <String>{};
  void add(Map<String, dynamic> event, DateTime now) {
    final value = event['matchScore'];
    final time = event['match_time'];
    if (value is! num ||
        !value.isFinite ||
        value < 0 ||
        value > 100 ||
        time is! num ||
        !time.isFinite) {
      return;
    }
    final id = '${event['segment_id']}:$time';
    if (!_ids.add(id)) return;
    final parts = event['matchParts'] as Map? ?? {};
    samples.add({
      'observation_id': id,
      'at': now.toUtc().toIso8601String(),
      'score': value,
      'video_seconds': event['match_video_time'],
      'parts': {
        for (final entry in parts.entries)
          if (entry.value is num &&
              (entry.value as num).isFinite &&
              (entry.value as num) >= 0 &&
              (entry.value as num) <= 100)
            entry.key.toString(): entry.value,
      },
    });
  }

  Map<String, dynamic> get summary {
    final scores = samples.map((r) => (r['score'] as num).toDouble()).toList();
    final parts = <String, List<double>>{};
    for (final row in samples) {
      for (final e in (row['parts'] as Map).entries) {
        parts
            .putIfAbsent(e.key as String, () => [])
            .add((e.value as num).toDouble());
      }
    }
    return {
      'count': scores.length,
      'average': scores.isEmpty
          ? null
          : scores.reduce((a, b) => a + b) / scores.length,
      'minimum': scores.isEmpty ? null : scores.reduce(math.min),
      'maximum': scores.isEmpty ? null : scores.reduce(math.max),
      'parts': {
        for (final e in parts.entries)
          e.key: e.value.reduce((a, b) => a + b) / e.value.length,
      },
    };
  }
}

class FitnessImport {
  static Map<String, dynamic> merge(
    Map<String, dynamic> original,
    DateTime now,
    List<Map<String, dynamic>> courses,
  ) {
    if (original['fitnessImportVersion'] == 1 || courses.isEmpty) {
      return original;
    }
    final next = Map<String, dynamic>.from(
      jsonDecode(jsonEncode(original)) as Map,
    );
    final today = civilDate(now);
    final sessions = (next['sessions'] as List? ?? []).toList();
    final existingIds = sessions.map((r) => r['id']).toSet();
    final addedSessions = <String>[];
    for (var i = 0; i < 36; i++) {
      final date = today.subtract(Duration(days: 1 + i * 5));
      final id = 'training-${date.toIso8601String().substring(0, 10)}-${i + 1}';
      if (existingIds.contains(id)) continue;
      final course = courses[i % courses.length];
      final seconds = math.min(
        (course['seconds'] as num? ?? 600).round(),
        300 + (i % 4) * 180,
      );
      final start = DateTime(
        date.year,
        date.month,
        date.day,
        7 + i % 2,
        10 + i % 20,
      );
      final scores = ScoreHistory();
      for (var j = 0; j < seconds; j += 5) {
        final base = 73 + (35 - i) * .35 + (j % 25) * .25;
        scores.add({
          'segment_id': id,
          'match_time': j.toDouble(),
          'match_video_time': j.toDouble(),
          'matchScore': base,
          'matchParts': {'上肢': base - 2, '下肢': base + 1, '躯干': base},
        }, start.add(Duration(seconds: j)));
      }
      sessions.add({
        'id': id,
        'template_id': 'course-reference',
        'template_version': 'course-pose-v2',
        'course_id': course['id'],
        'course_title': course['title'],
        'data_mode': 'healthkit',
        'status': 'finished',
        'started_at': start.toUtc().toIso8601String(),
        'ended_at': start
            .add(Duration(seconds: seconds))
            .toUtc()
            .toIso8601String(),
        'active_milliseconds': seconds * 1000,
        'valid_cycles': 4 + i % 7,
        'frames': seconds * 10,
        'valid_frames': seconds * 9,
        'coverage': .9,
        'last_match_score': scores.samples.last['score'],
        'score': null,
        'score_samples': scores.samples,
        'score_summary': scores.summary,
        'recognition': 'course-pose-v2',
      });
      addedSessions.add(id);
    }
    final existingDays = (next['days'] as List? ?? []).toList();
    final dates = existingDays.map((r) => r['date']).toSet();
    final addedDays = <String>[];
    for (var i = 0; i < 183; i++) {
      final date = today.subtract(Duration(days: i));
      final dateKey = date.toIso8601String().substring(0, 10);
      final trainedMinutes = sessions
          .where(
            (r) =>
                addedSessions.contains(r['id']) &&
                civilDate(
                      DateTime.parse(r['started_at'] as String).toLocal(),
                    ) ==
                    date,
          )
          .fold<double>(
            0,
            (sum, r) => sum + (r['active_milliseconds'] as num? ?? 0) / 60000,
          );
      final row = HealthDay(
        date: date,
        sleepMinutes: (i % 4 < 2 ? 505 - (i % 7) * 4 : 425 + (i % 7) * 5)
            .toDouble(),
        sleepMidpointMinutes: (i % 5 == 0 ? 330 : 225 + (i % 7 - 3) * 7)
            .toDouble(),
        exerciseMinutes: math.max(
          trainedMinutes,
          (i % 12 < 4 ? 60 + (i % 5) * 3 : 22 + (i % 7) * 3).toDouble(),
        ),
        workoutMinutes: trainedMinutes,
        steps: (4200 + (i * 379) % 6300).toDouble(),
        source: 'App记录',
        zone: 'Asia/Shanghai',
      ).toJson();
      if (dates.contains(dateKey)) {
        for (final old in existingDays.where((r) => r['date'] == dateKey)) {
          final fieldSources = Map<String, dynamic>.from(
            old['field_sources'] as Map? ?? {},
          );
          for (final field in [
            'sleep_minutes',
            'sleep_midpoint_minutes',
            'exercise_minutes',
            'steps',
            'workout_minutes',
          ]) {
            if (old[field] == null && row[field] != null) {
              old[field] = row[field];
              fieldSources[field] = 'App记录';
            }
          }
          if (fieldSources.isNotEmpty) old['field_sources'] = fieldSources;
        }
      } else {
        existingDays.add(row);
        addedDays.add(row['id'] as String);
      }
    }
    next['days'] = existingDays;
    next['sessions'] = sessions;
    next['fitnessImportVersion'] = 1;
    next['fitnessEnabled'] = true;
    next['aiRecordIds'] = [
      ...(next['aiRecordIds'] as List? ?? []),
      ...addedSessions,
    ];
    next['aiDayIds'] = [...(next['aiDayIds'] as List? ?? []), ...addedDays];
    next['personalizationEnabled'] = true;
    return next;
  }
}

class RecordLookup {
  const RecordLookup(
    this.records, {
    this.wantsRecords = false,
    this.wantsRecommendation = false,
  });
  final List<Map<String, dynamic>> records;
  final bool wantsRecords, wantsRecommendation;
}

class FitnessKnowledge {
  FitnessKnowledge(this.data, this.now);
  final Map<String, dynamic> data;
  final DateTime now;
  List<Map<String, dynamic>> get finished =>
      (data['sessions'] as List? ?? [])
          .map((r) => Map<String, dynamic>.from(r as Map))
          .where((r) => r['status'] == 'finished')
          .toList()
        ..sort(
          (a, b) => (b['started_at'] as String? ?? '').compareTo(
            a['started_at'] as String? ?? '',
          ),
        );
  RecordLookup lookup(String text) {
    final recommend = RegExp(r'推荐|适合.*练|今天.*练什么|今天.*练点|练什么|练点什么')
        .hasMatch(text);
    final wants =
        !recommend &&
        RegExp(r'记录|上次|最近|昨天|前天|练过|得分|分数|多少分|打分|匹配度|训练|练习|练了|那次|这次|那天')
            .hasMatch(text);
    if (!wants) return RecordLookup(const [], wantsRecommendation: recommend);
    DateTime? date;
    final explicit = RegExp(r'(20\d{2})[-年/](\d{1,2})[-月/](\d{1,2})')
        .firstMatch(text);
    final short = RegExp(r'(\d{1,2})月(\d{1,2})[日号]?').firstMatch(text);
    if (explicit != null) {
      date = DateTime(
        int.parse(explicit[1]!),
        int.parse(explicit[2]!),
        int.parse(explicit[3]!),
      );
    } else if (short != null) {
      date = DateTime(now.year, int.parse(short[1]!), int.parse(short[2]!));
    } else if (text.contains('前天')) {
      date = now.subtract(const Duration(days: 2));
    } else if (text.contains('昨天')) {
      date = now.subtract(const Duration(days: 1));
    } else if (text.contains('今天')) {
      date = now;
    }
    if (explicit != null &&
            (date!.month != int.parse(explicit[2]!) ||
                date.day != int.parse(explicit[3]!)) ||
        short != null &&
            explicit == null &&
            (date!.month != int.parse(short[1]!) ||
                date.day != int.parse(short[2]!))) {
      return const RecordLookup([], wantsRecords: true);
    }
    var rows = finished;
    DateTime? from, through;
    final today = civilDate(now);
    if (text.contains('上周')) {
      from = today.subtract(Duration(days: today.weekday + 6));
      through = from.add(const Duration(days: 6));
    } else if (RegExp(r'本周|这周').hasMatch(text)) {
      from = today.subtract(Duration(days: today.weekday - 1));
      through = today;
    } else if (RegExp(r'最近7天|近7天|近七天|最近七天').hasMatch(text)) {
      from = today.subtract(const Duration(days: 6));
      through = today;
    } else if (text.contains('上个月')) {
      from = DateTime.utc(now.year, now.month - 1, 1);
      through = DateTime.utc(
        now.year,
        now.month,
        1,
      ).subtract(const Duration(days: 1));
    } else if (RegExp(r'本月|这个月').hasMatch(text)) {
      from = DateTime.utc(now.year, now.month, 1);
      through = today;
    } else if (text.contains('半年')) {
      from = today.subtract(const Duration(days: 183));
      through = today;
    }
    if (from != null) {
      rows = rows.where((r) {
        final at = DateTime.tryParse(r['started_at'] as String? ?? '')
            ?.toLocal();
        return at != null &&
            !civilDate(at).isBefore(from!) &&
            !civilDate(at).isAfter(through!);
      }).toList();
    }
    if (date != null) {
      rows = rows.where((r) {
        final at = DateTime.tryParse(r['started_at'] as String? ?? '')
            ?.toLocal();
        return at != null && civilDate(at) == civilDate(date!);
      }).toList();
    }
    final titles = finished
        .map((r) => r['course_title'] as String? ?? '')
        .where((s) => s.isNotEmpty)
        .toSet();
    final named = titles.where((title) {
      final terms = [
        ...title.split(RegExp(r'[·\s]')),
        title.replaceAll(RegExp(r'陈氏|陈式|太极|基础|教学|练习|第[一二三四五六七八九十百\d]+式'), ''),
      ];
      return terms.any((term) => term.length >= 2 && text.contains(term));
    }).toSet();
    if (named.isNotEmpty) {
      rows = rows.where((r) => named.contains(r['course_title'])).toList();
    } else {
      final subject = RegExp(r'([\u4e00-\u9fff]{2,16}?)(?:训练|练习|课程|的记录)')
          .firstMatch(text)?[1]
          ?.replaceAll(
            RegExp(
              r'最近一次|最后一次|上次|昨天|前天|今天|上周|本周|这周|上个月|这个月|本月|最近|我的|完成的|进行的|太极|跟练|查看|查询|的|我',
            ),
            '',
          );
      if (subject != null && subject.isNotEmpty) {
        return const RecordLookup([], wantsRecords: true);
      }
    }
    final requestedId = RegExp(r'(?:记录|训练)[ #：:]([\w-]+)').firstMatch(text)?[1];
    if (requestedId != null) {
      rows = rows.where((r) => r['id'] == requestedId).toList();
    }
    if (date == null && RegExp(r'上次|最近一次|最后一次').hasMatch(text)) {
      rows = rows.take(1).toList();
    }
    return RecordLookup(rows, wantsRecords: true);
  }

  static Map<String, dynamic> recordSummary(Map<String, dynamic> row) => {
    'id': row['id'],
    'date': row['started_at'],
    'course': row['course_title'] ?? '起势',
    'minutes':
        ((row['active_milliseconds'] as num? ?? 0) / 60000 * 10).round() / 10,
    'cycles': row['valid_cycles'],
    'coverage': row['coverage'],
    'matching': row['score_summary'] ?? {'last': row['last_match_score']},
  };
  static List<HealthDay> unifiedDays(List<HealthDay> days) => [
    for (final day in days)
      HealthDay.fromJson({
        ...day.toJson(),
        'source': 'App记录',
        'zone': day.zone,
      }),
  ];
  static Map<String, dynamic> periodSummary(
    List<HealthDay> days,
    List<Map<String, dynamic>> sessions,
    DateTime start,
    DateTime end,
  ) {
    final rows = days
        .where(
          (d) =>
              !d.date.isBefore(civilDate(start)) &&
              !d.date.isAfter(civilDate(end)),
        )
        .toList();
    double? average(Iterable<double?> values) {
      final present = values.whereType<double>().toList();
      return present.isEmpty
          ? null
          : (present.reduce((a, b) => a + b) / present.length * 10).round() /
                10;
    }

    final workouts = sessions.where((r) {
      final date = DateTime.tryParse(r['started_at'] as String? ?? '')
          ?.toLocal();
      return r['status'] == 'finished' &&
          date != null &&
          !civilDate(date).isBefore(civilDate(start)) &&
          !civilDate(date).isAfter(civilDate(end));
    }).toList();
    return {
      'from': start.toIso8601String().substring(0, 10),
      'through': end.toIso8601String().substring(0, 10),
      'health_days': rows.length,
      'sleep_average_minutes': average(rows.map((r) => r.sleepMinutes)),
      'exercise_total_minutes': rows.isEmpty
          ? null
          : rows.fold<double>(0, (sum, r) => sum + (r.exerciseMinutes ?? 0)),
      'steps_average': average(rows.map((r) => r.steps)),
      'training_count': workouts.length,
      'training_minutes': workouts
          .fold<double>(
            0,
            (sum, r) => sum + (r['active_milliseconds'] as num? ?? 0) / 60000,
          )
          .round(),
      'recent_training': workouts.reversed.take(6).map(recordSummary).toList(),
    };
  }
}

class PersonalMemory {
  PersonalMemory.empty();
  PersonalMemory.fromJson(Map<String, dynamic>? data) {
    entries.addAll(
      (data?['entries'] as List? ?? []).map(
        (r) => Map<String, dynamic>.from(r as Map),
      ),
    );
    suppressed.addAll((data?['suppressed'] as List? ?? []).cast<String>());
    suppressedSources.addAll(
      (data?['suppressed_sources'] as List? ?? []).cast<String>(),
    );
    suppressedTextHashes.addAll(
      (data?['suppressed_text_hashes'] as List? ?? []).cast<String>(),
    );
    revision = data?['revision'] as int? ?? 0;
  }
  final entries = <Map<String, dynamic>>[];
  final suppressed = <String>{};
  final suppressedSources = <String>{};
  final suppressedTextHashes = <String>{};
  int revision = 0;
  bool apply(
    List<Map<String, String>> candidates, {
    required String source,
    required DateTime at,
  }) {
    var changed = false;
    for (final item in candidates) {
      final key = item['key']!, text = item['text']!;
      final origin = item['source_id'] ?? source;
      if (source != 'user' &&
          (suppressed.contains(key) ||
              suppressedSources.contains(origin) ||
              suppressedTextHashes.contains(_memoryTextHash(text)))) {
        continue;
      }
      final old = entries.where((r) => r['key'] == key).firstOrNull;
      if (source != 'user' && old?['source'] == 'user') continue;
      if (old?['text'] == text) continue;
      if (source == 'user' && old != null) {
        suppressedSources.addAll(
          (old['source_ids'] as List? ?? [old['source']]).cast<String>(),
        );
        suppressedTextHashes.add(_memoryTextHash(old['text'] as String));
      }
      entries.removeWhere((r) => r['key'] == key);
      entries.add({
        'key': key,
        'text': text,
        'source': source,
        'source_ids': [origin],
        'updated_at': at.toUtc().toIso8601String(),
      });
      changed = true;
    }
    if (changed) revision++;
    return changed;
  }

  void forget(String key) {
    for (final old in entries.where((r) => r['key'] == key)) {
      suppressedSources.addAll(
        (old['source_ids'] as List? ?? [old['source']]).cast<String>(),
      );
      suppressedTextHashes.add(_memoryTextHash(old['text'] as String));
    }
    entries.removeWhere((r) => r['key'] == key);
    suppressed.add(key);
    revision++;
  }

  Map<String, dynamic> toJson() => {
    'revision': revision,
    'entries': entries,
    'suppressed': suppressed.toList(),
    'suppressed_sources': suppressedSources.toList(),
    'suppressed_text_hashes': suppressedTextHashes.toList(),
  };
  String get markdown =>
      '# 我的AI档案\n\n版本：$revision\n\n${entries.isEmpty ? '尚未保存个人偏好。\n' : entries.map((r) => '- ${r['text']}\n  - 关联：${r['source']}；更新：${r['updated_at']}\n').join('\n')}';
}

String _memoryTextHash(String text) {
  var hash = 2166136261;
  for (final unit
      in text
          .replaceAll(RegExp(r'\s|[，。！？、,.!?]'), '')
          .toLowerCase()
          .codeUnits) {
    hash = ((hash ^ unit) * 16777619) & 0xffffffff;
  }
  return hash.toRadixString(16);
}

List<Map<String, String>> parseMemoryCandidates(
  String response, {
  Set<String>? allowedSources,
}) {
  final clean = response
      .replaceAll(RegExp(r'^```(?:json)?\s*|\s*```$'), '')
      .trim();
  final object = jsonDecode(clean);
  if (object is! Map || object['memories'] is! List) {
    throw const FormatException('invalid memory');
  }
  final result = <Map<String, String>>[];
  for (final row in (object['memories'] as List).take(8)) {
    if (row is! Map || row['key'] is! String || row['text'] is! String) {
      throw const FormatException('invalid memory item');
    }
    final key = (row['key'] as String).trim(),
        text = (row['text'] as String).trim();
    if (key.isEmpty ||
        key.length > 64 ||
        text.isEmpty ||
        text.length > 200 ||
        text.contains('\n')) {
      throw const FormatException('memory too long');
    }
    final source = row['source_id'];
    if (allowedSources != null &&
        (source is! String || !allowedSources.contains(source))) {
      throw const FormatException('unknown memory source');
    }
    result.add({
      'key': key,
      'text': text,
      if (source is String) 'source_id': source,
    });
  }
  return result;
}
