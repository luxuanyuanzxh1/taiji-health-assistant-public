import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/health_import.dart';
import 'package:taiji_app/domain/domain.dart';

import 'app_flow_test.dart' show MemoryPersistence;

Map<String, dynamic> sample(
  String id,
  String type,
  String start,
  String end, {
  String source = 'watch',
  String? zone = 'UTC',
  double value = 1,
  bool watch = true,
}) => {
  'id': id,
  'type': type,
  'start': start,
  'end': end,
  'source_id': source,
  'source_name': 'Synthetic source',
  'product_type': watch ? 'WatchSynthetic' : null,
  'is_watch': watch,
  'zone': zone,
  'value': value,
  'unit': type == 'sleep' ? 'category' : 'min',
};
Map<String, dynamic> batch(List<Map<String, dynamic>> records) => {
  'batch_id': 'synthetic',
  'last_read': '2026-11-04T15:00:00Z',
  'zone': 'UTC',
  'records': records,
  'windows': [
    {
      'date': '2026-11-04',
      'sleep_start': '2026-11-03T12:00:00Z',
      'sleep_end': '2026-11-04T12:00:00Z',
      'day_start': '2026-11-04T00:00:00Z',
      'day_end': '2026-11-05T00:00:00Z',
    },
  ],
};

class SyntheticHealth extends AppleBridge {
  Map<String, dynamic> data = batch([]);
  bool fail = false;
  int commits = 0, reads = 0;
  Completer<void>? gate;
  @override
  Future<BridgeReply> requestHealth() async =>
      const BridgeReply('ok', 'completed', {'request_completed': true});
  @override
  Future<BridgeReply> syncHealth() async {
    reads++;
    await gate?.future;
    return BridgeReply('ok', 'staged', data);
  }

  @override
  Future<BridgeReply> healthClock(
    String batchId,
    List<DateTime> instants,
  ) async => BridgeReply('ok', '', {
    'minutes': instants.map((i) => i.hour * 60.0 + i.minute).toList(),
  });
  @override
  Future<BridgeReply> commitHealthSync(
    String batchId,
    Map<String, dynamic> payload,
  ) async {
    commits++;
    return BridgeReply(fail ? 'error' : 'ok', '');
  }

  @override
  Future<BridgeReply> cancelHealthSync() async => const BridgeReply('ok', '');
}

class DelayedHealthCommit extends SyntheticHealth {
  DelayedHealthCommit(this.disk) {
    data = batch([
      sample(
        'sleep',
        'sleep',
        '2026-11-03T22:00:00Z',
        '2026-11-04T06:00:00Z',
        zone: null,
      ),
    ]);
  }
  final MemoryPersistence disk;
  final persisted = Completer<void>();
  final reply = Completer<void>();
  int cancellations = 0;
  @override
  Future<BridgeReply> commitHealthSync(
    String batchId,
    Map<String, dynamic> payload,
  ) async {
    if (!this.fail) {
      await disk.save('healthkit', payload);
      await disk.save('health_sync', {'batch_id': batchId});
    }
    persisted.complete();
    await reply.future;
    return BridgeReply(this.fail ? 'error' : 'ok', '');
  }

  @override
  Future<BridgeReply> cancelHealthSync() async {
    cancellations++;
    return const BridgeReply('ok', '');
  }
}

class FailedRead extends MemoryPersistence {
  @override
  Future<Map<String, dynamic>?> load(String mode) async =>
      throw Exception('synthetic failure');
}

void main() {
  test('sleep union ignores inBed and selects verified Watch without double source sum', () async {
    final b = HealthImportBatch.fromJson(
      batch([
        sample('a', 'sleep', '2026-11-03T22:00:00Z', '2026-11-04T06:00:00Z'),
        sample('b', 'sleep', '2026-11-03T23:00:00Z', '2026-11-04T05:00:00Z'),
        sample(
          'bed',
          'sleep',
          '2026-11-03T21:00:00Z',
          '2026-11-04T07:00:00Z',
          value: 0,
        ),
        sample(
          'other',
          'sleep',
          '2026-11-03T20:00:00Z',
          '2026-11-04T07:00:00Z',
          source: 'phone',
          watch: false,
        ),
      ]),
    );
    final result = await b.summarize(SyntheticHealth());
    expect(result.days.single.sleepMinutes, 480);
    expect(result.sleepSource, 'watch');
    expect(result.days.single.exerciseMinutes, isNull);
  });
  test(
    'missing timezone preserves duration but midpoint remains unknown',
    () async {
      final b = HealthImportBatch.fromJson(
        batch([
          sample(
            'a',
            'sleep',
            '2026-11-03T22:00:00Z',
            '2026-11-04T06:00:00Z',
            zone: null,
          ),
        ]),
      );
      final r = await b.summarize(SyntheticHealth());
      expect(r.days.single.sleepMinutes, 480);
      expect(r.days.single.sleepMidpointMinutes, isNull);
    },
  );
  test('empty and deletion-only full raw view erase summaries instead of inventing zero', () async {
    final r = await HealthImportBatch.fromJson(batch([]))
        .summarize(SyntheticHealth());
    expect(r.days, isEmpty);
  });
  test('workouts and steps remain separate; explicit source choice does not sum sources', () async {
    final b = HealthImportBatch.fromJson(
      batch([
        sample(
          'exercise',
          'exercise',
          '2026-11-04T09:00:00Z',
          '2026-11-04T09:30:00Z',
          value: 20,
        ),
        sample(
          'other',
          'exercise',
          '2026-11-04T09:00:00Z',
          '2026-11-04T09:30:00Z',
          value: 60,
          source: 'other',
          watch: false,
        ),
        sample(
          'workout',
          'workout',
          '2026-11-04T09:00:00Z',
          '2026-11-04T10:00:00Z',
          value: 60,
        ),
        sample(
          'steps',
          'steps',
          '2026-11-04T10:00:00Z',
          '2026-11-04T10:01:00Z',
          value: 100,
        ),
      ]),
    );
    expect(
      (await b.summarize(SyntheticHealth())).days.single.exerciseMinutes,
      20,
    );
    expect(
      (await b.summarize(
        SyntheticHealth(),
        exerciseSource: 'other',
      )).days.single.exerciseMinutes,
      60,
    );
  });
  test(
    'unverified Watch label and changed timezone cannot establish regularity',
    () async {
      final raw = sample(
        'sleep',
        'sleep',
        '2026-11-03T22:00:00Z',
        '2026-11-04T06:00:00Z',
        zone: 'Asia/Shanghai',
        watch: false,
      );
      raw['is_watch'] = true;
      final b = HealthImportBatch.fromJson(batch([raw]));
      expect(b.sources('sleep').single.watch, isFalse);
      final r = await b.summarize(SyntheticHealth());
      expect(r.days.single.sleepMinutes, 480);
      expect(r.days.single.sleepMidpointMinutes, isNull);
    },
  );
  test('native supplied DST noon boundaries retain elapsed duration without guessed offsets', () async {
    final data = batch([
      sample(
        'sleep',
        'sleep',
        '2026-11-01T04:00:00Z',
        '2026-11-01T12:00:00Z',
        zone: null,
      ),
    ]);
    data['zone'] = 'America/New_York';
    data['windows'] = [
      {
        'date': '2026-11-01',
        'sleep_start': '2026-10-31T16:00:00Z',
        'sleep_end': '2026-11-01T17:00:00Z',
        'day_start': '2026-11-01T04:00:00Z',
        'day_end': '2026-11-02T05:00:00Z',
      },
    ];
    final r = await HealthImportBatch.fromJson(data)
        .summarize(SyntheticHealth());
    expect(r.days.single.sleepMinutes, 480);
    expect(r.days.single.sleepMidpointMinutes, isNull);
  });
  test('explicit zero sample is retained and a point quantity never divides by zero', () async {
    final b = HealthImportBatch.fromJson(
      batch([
        sample(
          'zero',
          'exercise',
          '2026-11-04T00:00:00Z',
          '2026-11-04T00:00:00Z',
          value: 0,
        ),
      ]),
    );
    expect(
      (await b.summarize(SyntheticHealth())).days.single.exerciseMinutes,
      0,
    );
  });
  test('unchanged full raw view keeps prior days; deleted last sample removes the day', () async {
    final s = AppStore(MemoryPersistence());
    await s.initialize();
    final h = SyntheticHealth()
      ..data = batch([
        sample(
          'sleep',
          'sleep',
          '2026-11-03T22:00:00Z',
          '2026-11-04T06:00:00Z',
        ),
      ]);
    expect(await s.syncHealth(h), isTrue);
    final initial = jsonEncode(s.days.map((r) => r.toJson()).toList());
    expect(await s.syncHealth(h), isTrue);
    expect(jsonEncode(s.days.map((r) => r.toJson()).toList()), initial);
    h.data = batch([]);
    expect(await s.syncHealth(h), isTrue);
    expect(s.days, isEmpty);
    expect(s.snapshots.length, 3);
  });
  test('invalid record fails at import boundary', () {
    expect(
      () => HealthImportBatch.fromJson(
        batch([
          {'id': 'bad'},
        ]),
      ),
      throwsFormatException,
    );
  });
  test('sync is explicit, demo rejected, preserves user state and commits only after calculation', () async {
    final p = MemoryPersistence(), h = SyntheticHealth();
    final s = AppStore(p, clock: () => DateTime.utc(2026, 11, 4, 15));
    await s.initialize();
    expect(h.reads, 0);
    expect(await s.chooseMode(DataMode.demo), isFalse);
    final demo = jsonEncode(p.values['demo']);
    expect(h.reads, 0);
    await s.chooseMode(DataMode.healthkit);
    await s.setGoal(450);
    await s.sendMessage('状态');
    h.data = batch([
      sample('a', 'sleep', '2026-11-03T22:00:00Z', '2026-11-04T06:00:00Z'),
    ]);
    expect(await s.syncHealth(h), isTrue);
    expect(s.days.single.sleepMinutes, 480);
    expect(s.goal, 450);
    expect(s.chat.length, 2);
    expect(s.lastRead, isNotNull);
    expect(jsonEncode(p.values['demo']), demo);
    expect(h.commits, 1);
  });
  test(
    'commit failure leaves memory, snapshots and last read untouched',
    () async {
      final s = AppStore(MemoryPersistence());
      await s.initialize();
      final before = jsonEncode(s.exportPayload()['state']);
      final h = SyntheticHealth()..fail = true;
      expect(await s.syncHealth(h), isFalse);
      expect(jsonEncode(s.exportPayload()['state']), before);
      expect(s.lastRead, isNull);
    },
  );
  test(
    'clear during delayed sync prevents late stage and commit resurrection',
    () async {
      final s = AppStore(MemoryPersistence());
      await s.initialize();
      final h = SyntheticHealth()..gate = Completer<void>();
      final sync = s.syncHealth(h);
      await Future<void>.delayed(Duration.zero);
      expect(await s.clearLocal(), isTrue);
      h.gate!.complete();
      expect(await sync, isFalse);
      expect(h.commits, 0);
      expect(s.days, isEmpty);
      expect(s.firstRun, isTrue);
    },
  );
  test('stop after commit dispatch consumes success before allowing ordinary saves', () async {
    final disk = MemoryPersistence();
    final store = AppStore(disk, clock: () => DateTime.utc(2026, 11, 4, 15));
    await store.initialize();
    final bridge = DelayedHealthCommit(disk);
    final sync = store.syncHealth(bridge);
    await bridge.persisted.future;
    await store.stopHealthSync();
    expect(store.busy, isTrue);
    expect(await store.setGoal(480), isFalse);
    expect(bridge.cancellations, 0);
    bridge.reply.complete();
    expect(await sync, isTrue);
    expect(store.busy, isFalse);
    expect(store.days.single.sleepMinutes, 480);
    expect(store.lastRead, isNotNull);
    expect(await store.setGoal(480), isTrue);
    expect(disk.values['healthkit']!['days'], hasLength(1));
    expect(disk.values['health_sync']!['batch_id'], 'synthetic');
    final restored = AppStore(disk);
    await restored.initialize();
    expect(restored.days.single.sleepMinutes, 480);
  });
  test('clear during commit is declined until success is consumed then clears everything', () async {
    final disk = MemoryPersistence();
    final actual = AppStore(disk, clock: () => DateTime.utc(2026, 11, 4, 15));
    await actual.initialize();
    final bridge = DelayedHealthCommit(disk);
    final sync = actual.syncHealth(bridge);
    await bridge.persisted.future;
    expect(await actual.clearLocal(), isFalse);
    expect(actual.busy, isTrue);
    expect(disk.values['healthkit']!['days'], hasLength(1));
    bridge.reply.complete();
    expect(await sync, isTrue);
    expect(actual.days.single.sleepMinutes, 480);
    expect(await actual.clearLocal(), isTrue);
    expect(disk.values, isEmpty);
    expect(actual.days, isEmpty);
    expect(actual.firstRun, isTrue);
  });
  test('failed commit remains busy through stop then preserves prior memory and durable data', () async {
    final disk = MemoryPersistence();
    final store = AppStore(disk);
    await store.initialize();
    await store.setGoal(450);
    final before = jsonEncode(disk.values['healthkit']);
    final bridge = DelayedHealthCommit(disk)..fail = true;
    final sync = store.syncHealth(bridge);
    await bridge.persisted.future;
    await store.stopHealthSync();
    expect(store.busy, isTrue);
    bridge.reply.complete();
    expect(await sync, isFalse);
    expect(store.busy, isFalse);
    expect(store.days, isEmpty);
    expect(store.goal, 450);
    expect(jsonEncode(disk.values['healthkit']), before);
    expect(disk.values['health_sync'], isNull);
    expect(await store.setGoal(480), isTrue);
  });
  test(
    'failed storage load blocks HealthKit stage just as all existing writes',
    () async {
      final p = FailedRead();
      final s = AppStore(p);
      await s.initialize();
      final h = SyntheticHealth();
      expect(await s.syncHealth(h), isFalse);
      expect(h.reads, 0);
    },
  );
}
