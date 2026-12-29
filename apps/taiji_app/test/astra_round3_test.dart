import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/domain/domain.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'astra_round2_training_test.dart' show SegmentCamera, GateSave, ready;

class StopGateCamera extends SegmentCamera {
  final gate = Completer<void>();
  @override
  Future<BridgeReply> stopCamera() async {
    await gate.future;
    return super.stopCamera();
  }
}

void main() {
  test('terminal events freeze at native interruption time independent of picture age', () async {
    for (final delay in [0, 1700]) {
      var now = DateTime(2026, 11, 5, 10);
      final s = await ready(MemoryPersistence(), () => now);
      final b = SegmentCamera();
      await s.beginTraining(camera: b);
      now = now.add(const Duration(seconds: 2));
      final interrupted = {...b.frame(now, 1), 'status': 'interrupted'};
      now = now.add(Duration(milliseconds: delay));
      s.cameraEvent(interrupted);
      await Future<void>.delayed(Duration.zero);
      expect(s.active!.status, TrainingStatus.paused);
      expect(s.activeDuration.inSeconds, 2);
      s.cameraEvent(interrupted);
      await s.resumeTraining(camera: b);
      s.cameraEvent(interrupted);
      expect(s.active!.status, TrainingStatus.running);
      await s.finishTraining();
    }
  });
  test(
    'accepted finish reserves store during stop and commits exactly one result',
    () async {
      final p = MemoryPersistence();
      final s = await ready(p, () => DateTime(2026, 11, 5, 10));
      final b = StopGateCamera();
      await s.beginTraining(camera: b);
      final id = s.active!.id;
      final finish = s.finishTraining();
      expect(await s.selectPlan('qishi-3'), false);
      expect(await s.finishTraining(), false);
      b.gate.complete();
      expect(await finish, true);
      expect(s.active, isNull);
      expect(s.resultSessionId, id);
      expect(s.sessions.single['status'], 'finished');
    },
  );
  test(
    'failed final write restores paused state and finish retry succeeds',
    () async {
      final p = MemoryPersistence();
      final s = await ready(p, () => DateTime(2026, 11, 5, 10));
      final b = SegmentCamera();
      await s.beginTraining(camera: b);
      p.fail = true;
      expect(await s.finishTraining(), false);
      expect(s.active!.status, TrainingStatus.paused);
      p.fail = false;
      expect(await s.finishTraining(), true);
      expect(s.sessions.length, 1);
      expect(s.resultSessionId, s.sessions.single['id']);
    },
  );
  test(
    'finish during checkpoint is refused until its receipt, then succeeds',
    () async {
      var now = DateTime(2026, 11, 5, 10);
      final p = GateSave();
      final s = await ready(p, () => now);
      final b = SegmentCamera();
      await s.beginTraining(camera: b);
      p.gate = Completer<void>();
      now = now.add(const Duration(seconds: 6));
      final save = s.checkpointTraining();
      expect(await s.finishTraining(), false);
      p.gate!.complete();
      await save;
      expect(await s.finishTraining(), true);
    },
  );
  testWidgets('leaving during finish does not pull user back to result', (
    t,
  ) async {
    final s = await ready(MemoryPersistence(), () => DateTime(2026, 11, 5, 10));
    final b = StopGateCamera();
    await s.beginTraining(camera: b);
    await t.pumpWidget(TaijiApp(store: s, bridge: b));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-practice')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('finish-training')));
    await t.pump();
    await t.tap(find.byKey(const Key('training-back')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-records')));
    await t.pump();
    b.gate.complete();
    await t.pumpAndSettle();
    expect(find.text('健康报告'), findsWidgets);
    expect(find.text('本次结果'), findsNothing);
    expect(s.active, isNull);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('permission inactive does not invalidate pending camera intent', (
    t,
  ) async {
    final s = await ready(MemoryPersistence(), () => DateTime(2026, 11, 5, 10));
    final b = SegmentCamera()..startGate = Completer<BridgeReply>();
    await t.pumpWidget(TaijiApp(store: s, bridge: b));
    await t.pumpAndSettle();
    final start = s.beginTraining(camera: b);
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    b.segment = 'permission';
    b.startGate!.complete(BridgeReply('ok', '', b.stats()));
    expect(await start, true);
    expect(s.active!.status, TrainingStatus.running);
    await s.finishTraining();
    await t.pumpWidget(const SizedBox());
  });
}
