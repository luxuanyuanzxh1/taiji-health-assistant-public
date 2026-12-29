import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';

import 'astra_round2_training_test.dart' show GateSave, SegmentCamera, ready;

void main() {
  testWidgets(
    'inactive after resumed capture receipt also freezes before save',
    (t) async {
      var now = DateTime(2026, 11, 5, 10);
      final disk = GateSave(),
          s = await ready(disk, () => now),
          cam = SegmentCamera();
      await s.beginTraining(camera: cam);
      await s.pauseTraining();
      await t.pumpWidget(TaijiApp(store: s, bridge: cam));
      await t.pumpAndSettle();
      disk.gate = Completer<void>();
      final resume = s.resumeTraining(camera: cam);
      await t.pump();
      expect(s.active?.status.name, 'running');
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      now = now.add(const Duration(seconds: 8));
      disk.gate!.complete();
      await t.pumpAndSettle();
      expect(await resume, false);
      expect(s.active?.status.name, 'paused');
      expect(s.activeDuration.inMilliseconds, 0);
      expect(cam.stops, greaterThan(1));
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
  testWidgets(
    'inactive after capture receipt but before first save pauses the running training',
    (t) async {
      var now = DateTime(2026, 11, 5, 10);
      final db = GateSave(),
          store = await ready(db, () => now),
          cam = SegmentCamera();
      await t.pumpWidget(TaijiApp(store: store, bridge: cam));
      await t.pumpAndSettle();
      db.gate = Completer<void>();
      final gate = db.gate!;
      final start = store.beginTraining(camera: cam);
      await t.pump();
      expect(store.active?.status.name, 'running');
      expect(store.trainingStarting, true);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      now = now.add(const Duration(seconds: 8));
      gate.complete();
      await t.pump();
      await start;
      await t.pump();
      final status = store.active?.status.name,
          duration = store.activeDuration.inMilliseconds,
          stops = cam.stops;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      await cam.source.close();
      debugPrint(
        'after inactive and save: status=$status activeMs=$duration stops=$stops',
      );
      expect(status, 'paused');
      expect(duration, 0);
      expect(stops, greaterThan(0));
    },
  );
}
