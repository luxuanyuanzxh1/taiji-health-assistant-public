import 'dart:convert';

/// A read-only view over stored history. Older versions placed generated rows
/// in the real store, sometimes filling individual gaps in a measured day.
/// Preserve the original payload for unrelated writes and future recovery.
class RecordHistory {
  RecordHistory(this._data);
  final Map<String, dynamic> _data;

  static final _generatedId = RegExp(
    r'^training-\d{4}-\d{2}-\d{2}-(?:[1-9]|[12]\d|3[0-6])$',
  );
  static const _filledFields = {
    'sleep_minutes',
    'sleep_midpoint_minutes',
    'exercise_minutes',
    'steps',
    'workout_minutes',
  };

  bool get _legacy => _data['fitnessImportVersion'] == 1;
  bool _preview(Map row) =>
      row['data_mode'] == 'demo' ||
      row['source'] == 'report.preview' ||
      (row['source'] is String &&
          (row['source'] as String).startsWith('demo.'));
  bool _oldDay(Map row) =>
      row['source'] == 'App记录' &&
      ((_legacy &&
              (_data['aiDayIds'] as List? ?? const []).contains(row['id'])) ||
          row['id'] == 'App记录_${row['date']}T00:00:00.000Z');

  bool isSession(Map row) {
    if (_preview(row)) return false;
    final id = row['id'];
    return !(id is String &&
        _generatedId.hasMatch(id) &&
        ((_legacy &&
                (_data['aiRecordIds'] as List? ?? const []).contains(id)) ||
            (row['template_id'] == 'course-reference' &&
                row['template_version'] == 'course-pose-v2')));
  }

  Iterable<Map<String, dynamic>> _rows(String key) =>
      (_data[key] as List? ?? const []).map(
        (row) => Map<String, dynamic>.from(row as Map),
      );

  List<Map<String, dynamic>> get sessions =>
      _rows('sessions').where(isSession).toList();

  List<Map<String, dynamic>> get snapshots => _rows('snapshots')
      .where((row) => !_preview(row) && !(_legacy && row['source'] == 'App记录'))
      .toList();

  List<Map<String, dynamic>> get days {
    final visible = <Map<String, dynamic>>[];
    for (final row in _rows('days')) {
      if (_preview(row) || _oldDay(row)) continue;
      if (row['field_sources'] case final Map origins) {
        final kept = Map<String, dynamic>.from(origins);
        for (final field in _filledFields) {
          if (kept[field] == 'App记录') {
            row[field] = null;
            kept.remove(field);
          }
        }
        if (kept.isEmpty) {
          row.remove('field_sources');
        } else {
          row['field_sources'] = kept;
        }
      }
      visible.add(row);
    }
    return visible;
  }

  // Old period summaries do not identify the source of each contribution.
  // Exclude unverified cached summaries, but retain reports of real sessions.
  Map<String, dynamic> get reports {
    final result = Map<String, dynamic>.from(
      _data['fitnessReports'] as Map? ?? {},
    );
    if (result.isEmpty) return result;
    final ids = sessions.map((s) => s['id']).toSet();
    result.removeWhere((key, value) {
      if (key.startsWith('training:')) return !ids.contains(key.substring(9));
      return _legacy && value['recorded_only'] != true;
    });
    return result;
  }

  Map<String, dynamic>? memory(String key) {
    final raw = _data[key];
    if (raw == null) return null;
    final copy = Map<String, dynamic>.from(raw as Map);
    if (!_legacy || copy['entries'] == null) return copy;
    final valid = reports;
    copy['entries'] = (copy['entries'] as List).where((entry) {
      if (entry['source'] == 'user') return true;
      final sources = entry['source_ids'] as List? ?? const [];
      return !sources.whereType<String>().any(
        (source) =>
            source.startsWith('report:') &&
            !valid.containsKey(source.substring(7)),
      );
    }).toList();
    return copy;
  }

  List<Map<String, dynamic>> get chat {
    final items = _rows('chat').toList();
    if (items.any((item) => item['record_ids'] is List)) {
      final ids = sessions.map((r) => r['id']).toSet();
      for (final item in items) {
        if (item['record_ids'] case final List refs) {
          item['record_ids'] = refs.where(ids.contains).toList();
        }
      }
    }
    return items;
  }

  Map<String, dynamic> export() {
    final result = Map<String, dynamic>.of(_data);
    final recordedDays = days, recordedSessions = sessions;
    if (result.containsKey('days')) result['days'] = recordedDays;
    if (result.containsKey('sessions')) result['sessions'] = recordedSessions;
    if (result.containsKey('snapshots')) result['snapshots'] = snapshots;
    if (result.containsKey('chat')) result['chat'] = chat;
    if (result['memoryReportRevision'] case final String revision) {
      final visible = reports;
      try {
        final revisions = jsonDecode(revision);
        if (revisions is Map) {
          revisions.removeWhere((key, _) => !visible.containsKey(key));
          result['memoryReportRevision'] = jsonEncode(revisions);
        } else {
          result.remove('memoryReportRevision');
        }
      } on FormatException {
        result.remove('memoryReportRevision');
      }
    }
    if (result.containsKey('fitnessReports')) {
      result['fitnessReports'] = reports;
    }
    for (final key in ['personalMemory', 'previousMemory']) {
      if (result.containsKey(key)) result[key] = memory(key);
    }
    final sessionIds = recordedSessions.map((r) => r['id']).toSet();
    final dayIds = recordedDays.map((r) => r['id']).toSet();
    for (final key in ['aiDayIds', 'aiRecordIds', 'reportQueue']) {
      if (result[key] case final List ids) {
        result[key] = ids
            .where((key == 'aiDayIds' ? dayIds : sessionIds).contains)
            .toList();
      }
    }
    if (!sessionIds.contains(result['lastFinishedSession'])) {
      result.remove('lastFinishedSession');
    }
    return result;
  }
}
