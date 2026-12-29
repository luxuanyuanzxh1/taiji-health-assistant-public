import 'package:flutter/foundation.dart';

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'astra_round2_training_test.dart' show SegmentCamera, GateSave;

void main() {
  test(
    'multiple finish failures keep terminal result; double retry commits once',
    () async {
      var now = DateTime.utc(2026, 11, 5, 2);
      final disk = GateSave(),
          cam = SegmentCamera(),
          s = AppStore(disk, clock: () => now);
      await s.initialize();
      await s.selectPlan('qishi-1');
      await s.beginTraining(camera: cam);
      now = now.add(const Duration(seconds: 20));
      cam.cycles = 2;
      s.cameraEvent(cam.frame(now, 1));
      await Future<void>.delayed(Duration.zero);
      now = now.add(const Duration(seconds: 4));
      cam.cycles = 3;
      disk.fail = true;
      expect(await s.finishTraining(), false);
      expect(s.hasPendingFinish, true);
      now = now.add(const Duration(seconds: 8));
      expect(await s.finishTraining(), false);
      expect(await s.resumeTraining(camera: cam), false);
      disk.fail = false;
      disk.gate = Completer<void>();
      final retry = s.finishTraining();
      expect(await s.finishTraining(), false);
      disk.gate!.complete();
      expect(await retry, true);
      expect(s.sessions.length, 1);
      expect(s.sessions.single['valid_cycles'], 3);
      expect(s.sessions.single['active_milliseconds'], 24000);
      expect(s.sessions.single['ended_at'], '2026-11-05T02:00:24.000Z');
    },
  );
  test('retry saves exactly the acknowledged terminal sample and original end time', () async {
    var now = DateTime.utc(2026, 11, 5, 2);
    final disk = MemoryPersistence(), cam = SegmentCamera();
    final store = AppStore(disk, clock: () => now);
    await store.initialize();
    await store.selectPlan('qishi-1');
    expect(await store.beginTraining(camera: cam), true);
    final id = store.active!.id;
    now = now.add(const Duration(seconds: 20));
    cam.cycles = 2;
    store.cameraEvent(cam.frame(now, 1));
    await Future<void>.delayed(Duration.zero);
    expect(store.confirmedTrainingDuration, const Duration(seconds: 20));
    now = now.add(const Duration(seconds: 4));
    final ended = now;
    cam.cycles = 3;
    disk.fail = true;
    expect(await store.finishTraining(), false);
    disk.fail = false;
    now = now.add(const Duration(seconds: 8));
    expect(await store.finishTraining(), true);
    final row = store.sessions.single;
    final actual = [
      row['id'],
      row['valid_cycles'],
      row['active_milliseconds'],
      row['ended_at'],
    ];
    debugPrint(
      'saved: cycles=${actual[1]}, ms=${actual[2]}, ended=${actual[3]}',
    );
    expect(actual, [
      id,
      3,
      24000,
      ended.toIso8601String(),
    ], reason: 'A successful retry must persist the original frozen result.');
  });
}
