import 'health.dart';

String matchingPartLabel(String key) =>
    const {'arms': '手臂', 'torso': '躯干', 'legs': '腿部'}[key] ?? key;

String planDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
DateTime weekStart(DateTime date) {
  final d = civilDate(date);
  return DateTime.utc(d.year, d.month, d.day - d.weekday + 1);
}

class WeekPlan {
  static Map<String, dynamic> create(
    DateTime now,
    List<Map<String, dynamic>> courses,
    int count,
    int minutes, {
    List<int>? weekdays,
  }) {
    final today = civilDate(now), monday = weekStart(now);
    final eligible = courses
        .where(
          (c) =>
              (c['seconds'] as num? ?? 0) > 0 &&
              (c['seconds'] as num) <= minutes * 60,
        )
        .toList();
    if (eligible.isEmpty) throw ArgumentError('没有符合时长的可用课程');
    final days =
        [
              for (var i = 0; i < 7; i++)
                DateTime.utc(monday.year, monday.month, monday.day + i),
            ]
            .where(
              (d) =>
                  !d.isBefore(today) &&
                  (weekdays == null || weekdays.contains(d.weekday)),
            )
            .toList();
    if (weekdays == null) {
      days.sort((a, b) {
        final ap = const [1, 3, 5].contains(a.weekday) ? 0 : 1;
        final bp = const [1, 3, 5].contains(b.weekday) ? 0 : 1;
        return ap == bp ? a.compareTo(b) : ap.compareTo(bp);
      });
    }
    final selected = days.take(count).toList()..sort();
    return {
      'week': planDate(monday),
      'requested_count': count,
      'minutes': minutes,
      'entries': [
        for (var i = 0; i < selected.length; i++)
          {
            'date': planDate(selected[i]),
            'course_id': eligible[i % eligible.length]['id'],
            'title': eligible[i % eligible.length]['title'],
            'seconds': eligible[i % eligible.length]['seconds'],
          },
      ],
    };
  }

  static Set<String> completed(
    Map<String, dynamic> plan,
    List<Map<String, dynamic>> sessions,
  ) {
    final result = <String>{};
    for (final row in sessions.where((s) => s['status'] == 'finished')) {
      final date = DateTime.tryParse(row['started_at'] as String? ?? '')
          ?.toLocal();
      if (date == null) continue;
      for (final entry in plan['entries'] as List) {
        if (entry['date'] == planDate(date) &&
            entry['course_id'] == row['course_id']) {
          result.add('${entry['date']}:${entry['course_id']}');
        }
      }
    }
    return result;
  }
}

class TrainingComparison {
  static Map<String, dynamic> build(
    List<Map<String, dynamic>> sessions,
    DateTime now, {
    bool fullPrevious = false,
  }) {
    final monday = weekStart(now), today = civilDate(now);
    final previous = DateTime.utc(monday.year, monday.month, monday.day - 7);
    final previousEnd = DateTime.utc(
      previous.year,
      previous.month,
      previous.day + (fullPrevious ? 6 : now.weekday - 1),
    );
    List<Map<String, dynamic>> select(DateTime from, DateTime through) =>
        sessions.where((s) {
          final date = DateTime.tryParse(s['started_at'] as String? ?? '')
              ?.toLocal();
          return s['status'] == 'finished' &&
              date != null &&
              !civilDate(date).isBefore(from) &&
              !civilDate(date).isAfter(through);
        }).toList();
    final currentRows = select(monday, today),
        previousRows = select(previous, previousEnd);
    final current = _period(currentRows, monday, today),
        before = _period(previousRows, previous, previousEnd);
    final groups = <String, List<List<Map<String, dynamic>>>>{};
    for (var i = 0; i < 2; i++) {
      for (final s in [currentRows, previousRows][i]) {
        if (s['course_id'] == null || s['template_version'] == null) continue;
        final key =
            '${s['course_id']}:${s['template_id']}:${s['template_version']}';
        groups.putIfAbsent(key, () => [[], []])[i].add(s);
      }
    }
    final comparable = <Map<String, dynamic>>[];
    for (final e in groups.entries) {
      if (e.value.any((rows) => rows.isEmpty)) continue;
      final a = _parts(e.value[0]), b = _parts(e.value[1]);
      final deltas = {
        for (final k in a.keys)
          if (b.containsKey(k)) k: _round(a[k]! - b[k]!),
      };
      if (deltas.isEmpty) continue;
      comparable.add({
        'course_id': e.value[0].first['course_id'],
        'rule': e.value[0].first['template_version'],
        'parts': deltas,
        'current_count': e.value[0].length,
        'previous_count': e.value[1].length,
      });
    }
    return {
      'current': current,
      'previous': before,
      'comparable': comparable,
      'comparison': fullPrevious ? '本周截至今天与完整上周' : '两周相同经过天数',
      'note': '动作匹配度仅为本机工程指标，缺失不补零；分项只比较同一课程和评分规则。',
    };
  }

  static double _round(num value) => (value * 10).round() / 10;
  static double? _mean(Iterable<num> values) {
    final rows = values.toList();
    return rows.isEmpty
        ? null
        : _round(rows.reduce((a, b) => a + b) / rows.length);
  }

  static Map<String, dynamic> _period(
    List<Map<String, dynamic>> rows,
    DateTime from,
    DateTime through,
  ) => {
    'from': planDate(from),
    'through': planDate(through),
    'count': rows.length,
    'minutes': _round(
      rows.fold<num>(0, (a, s) => a + (s['active_milliseconds'] as num? ?? 0)) /
          60000,
    ),
    'matching': _mean(
      rows
          .map((s) => (s['score_summary'] as Map?)?['average'])
          .whereType<num>(),
    ),
  };
  static Map<String, double> _parts(List<Map<String, dynamic>> rows) {
    final grouped = <String, List<num>>{};
    for (final s in rows) {
      final parts = (s['score_summary'] as Map?)?['parts'] as Map? ?? {};
      for (final e in parts.entries) {
        if (e.value is num) {
          grouped.putIfAbsent(e.key.toString(), () => []).add(e.value as num);
        }
      }
    }
    return {for (final e in grouped.entries) e.key: _mean(e.value)!};
  }
}
