import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

class StateConflict implements Exception {
  const StateConflict([this.field = '']);
  final String field;
}

class StateVersion {
  const StateVersion(this.payload, this.revision);
  final Map<String, dynamic>? payload;
  final int revision;
  Map<String, dynamic> toJson() => {'payload': payload, 'revision': revision};
}

class StateStore {
  StateStore(this.directory) {
    Directory(directory).createSync(recursive: true);
    database = sqlite3.open('$directory/state.sqlite3');
    database.execute('PRAGMA journal_mode=DELETE');
    database.execute(
      'CREATE TABLE IF NOT EXISTS app_state(mode TEXT PRIMARY KEY,payload TEXT NOT NULL,revision INTEGER NOT NULL DEFAULT 0)',
    );
    database.execute(
      'CREATE TABLE IF NOT EXISTS phone_base(mode TEXT PRIMARY KEY,payload TEXT NOT NULL)',
    );
    database.execute(
      'CREATE TABLE IF NOT EXISTS sync_batches(id TEXT PRIMARY KEY,created_at TEXT NOT NULL)',
    );
    if (Platform.isMacOS || Platform.isLinux) {
      Process.runSync('/bin/chmod', ['700', directory]);
      Process.runSync('/bin/chmod', ['600', '$directory/state.sqlite3']);
    }
  }
  final String directory;
  late final Database database;
  void close() => database.close();
  StateVersion load(String mode) {
    final rows = database.select(
      'SELECT payload,revision FROM app_state WHERE mode=?',
      [mode],
    );
    if (rows.isEmpty) return const StateVersion(null, 0);
    return StateVersion(
      Map<String, dynamic>.from(
        jsonDecode(rows.first['payload'] as String) as Map,
      ),
      rows.first['revision'] as int,
    );
  }

  int save(String mode, Map<String, dynamic> payload, int expectedRevision) {
    database.execute('BEGIN IMMEDIATE');
    try {
      final current = load(mode);
      if (current.revision != expectedRevision) throw const StateConflict();
      final revision = current.revision + 1;
      _write(mode, payload, revision);
      database.execute('COMMIT');
      return revision;
    } catch (_) {
      database.execute('ROLLBACK');
      rethrow;
    }
  }

  void _write(
    String mode,
    Map<String, dynamic> payload,
    int revision,
  ) => database.execute(
    'INSERT INTO app_state(mode,payload,revision) VALUES(?,?,?) ON CONFLICT(mode) DO UPDATE SET payload=excluded.payload,revision=excluded.revision',
    [mode, jsonEncode(payload), revision],
  );
  Map<String, dynamic> snapshot() => {
    for (final row in database.select('SELECT mode FROM app_state'))
      row['mode'] as String: load(row['mode'] as String).toJson(),
  };
  Map<String, dynamic> mergePhoneSnapshot(
    String batchId,
    Map<String, Map<String, dynamic>> modes, {
    Map<String, Map<String, dynamic>>? baseModes,
  }) {
    database.execute('BEGIN IMMEDIATE');
    try {
      if (database.select('SELECT id FROM sync_batches WHERE id=?', [
        batchId,
      ]).isEmpty) {
        for (final entry in modes.entries) {
          final previous = database.select(
            'SELECT payload FROM phone_base WHERE mode=?',
            [entry.key],
          );
          final base = baseModes != null && baseModes.isNotEmpty
              ? (baseModes[entry.key] ?? <String, dynamic>{})
              : previous.isEmpty
              ? <String, dynamic>{}
              : jsonDecode(previous.first['payload'] as String);
          final current = load(entry.key);
          final merged =
              mergeState(
                    base,
                    entry.value,
                    current.payload ?? <String, dynamic>{},
                    entry.key,
                  )
                  as Map<String, dynamic>;
          if (!_equal(merged, current.payload))
            _write(entry.key, merged, current.revision + 1);
          database.execute(
            'INSERT INTO phone_base(mode,payload) VALUES(?,?) ON CONFLICT(mode) DO UPDATE SET payload=excluded.payload',
            [entry.key, jsonEncode(entry.value)],
          );
        }
        database.execute(
          'INSERT INTO sync_batches(id,created_at) VALUES(?,?)',
          [batchId, DateTime.now().toUtc().toIso8601String()],
        );
      }
      database.execute('COMMIT');
      return snapshot();
    } catch (_) {
      database.execute('ROLLBACK');
      rethrow;
    }
  }

  String backup() {
    final path =
        '$directory/before-import-${DateTime.now().microsecondsSinceEpoch}.sqlite3';
    database.execute('VACUUM INTO ?', [path]);
    return path;
  }

  void clear() {
    database.execute('PRAGMA secure_delete=ON');
    database.execute('DELETE FROM app_state');
    database.execute('DELETE FROM phone_base');
    database.execute('DELETE FROM sync_batches');
    database.execute('VACUUM');
    for (final file in Directory(directory).listSync(followLinks: false)) {
      final name = file.uri.pathSegments.last;
      if (name.startsWith('before-import-') && name.endsWith('.sqlite3') ||
          name.startsWith('from-phone-') && name.endsWith('.md') ||
          ['我的AI档案.md', '我的AI档案.previous.md'].contains(name))
        file.deleteSync();
    }
  }
}

dynamic _canonical(dynamic value) {
  if (value is Map) {
    final keys = value.keys.cast<String>().toList()..sort();
    return {for (final k in keys) k: _canonical(value[k])};
  }
  if (value is List) return value.map(_canonical).toList();
  return value;
}

bool _equal(dynamic a, dynamic b) =>
    jsonEncode(_canonical(a)) == jsonEncode(_canonical(b));
const _missing = Object();

// Three-way merge compares with the last phone snapshot, so absence is a
// deletion only when that phone previously owned the unchanged record.
dynamic mergeState(
  dynamic base,
  dynamic incoming,
  dynamic current, [
  String field = '',
]) {
  if (_same(incoming, base)) return current;
  if (_same(current, base) || _same(current, incoming)) return incoming;
  if (incoming is Map && current is Map) {
    final old = base is Map ? base : const {};
    final result = <String, dynamic>{};
    for (final key in {
      ...old.keys,
      ...current.keys,
      ...incoming.keys,
    }.cast<String>()) {
      final value = mergeState(
        old.containsKey(key) ? old[key] : _missing,
        incoming.containsKey(key) ? incoming[key] : _missing,
        current.containsKey(key) ? current[key] : _missing,
        '$field.$key',
      );
      if (!identical(value, _missing)) result[key] = value;
    }
    return result;
  }
  if (incoming is List && current is List) {
    final old = _indexed(base is List ? base : const []),
        next = _indexed(incoming),
        now = _indexed(current);
    final result = <dynamic>[];
    for (final key in {...now.keys, ...next.keys, ...old.keys}) {
      final value = mergeState(
        old.containsKey(key) ? old[key] : _missing,
        next.containsKey(key) ? next[key] : _missing,
        now.containsKey(key) ? now[key] : _missing,
        '$field[]',
      );
      if (!identical(value, _missing)) result.add(value);
    }
    return result;
  }
  throw StateConflict(field);
}

bool _same(dynamic a, dynamic b) {
  if (identical(a, _missing) || identical(b, _missing)) return identical(a, b);
  return _equal(a, b);
}

Map<String, dynamic> _indexed(List values) {
  final seen = <String, int>{}, result = <String, dynamic>{};
  for (final value in values) {
    final id = value is Map
        ? (value['id'] ?? value['uuid'] ?? value['date'])
        : null;
    final key = id == null
        ? sha256.convert(utf8.encode(jsonEncode(_canonical(value)))).toString()
        : 'id:$id';
    final count = seen.update(key, (v) => v + 1, ifAbsent: () => 0);
    result['$key:$count'] = value;
  }
  return result;
}
