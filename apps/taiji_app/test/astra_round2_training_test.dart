import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/domain/domain.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;

class SegmentCamera extends TestBridge {
  @override
  Future<BridgeReply> prepareCourseVideo(String courseId) async =>
      const BridgeReply('ok', '');
  String? sessionId, segment;
  int serial = 0, cycles = 0, stops = 0;
  bool allow = true;
  Completer<BridgeReply>? startGate;
  @override
  Stream<Map<String, dynamic>> get cameraEvents => const Stream.empty();
  @override
  Future<BridgeReply> startCamera(String id) async {
    if (startGate != null) {
      sessionId = id;
      return startGate!.future;
    }
    if (!allow) return const BridgeReply('denied', '合成拒绝');
    sessionId = id;
    segment = 'segment-${++serial}';
    cycles = 0;
    return BridgeReply('ok', '', {'session_id': id, 'segment_id': segment});
  }

  @override
  Future<BridgeReply> stopCamera() async {
    stops++;
    return BridgeReply('ok', '', stats());
  }

  Map<String, dynamic> stats() => {
    'session_id': sessionId,
    'segment_id': segment,
    'valid_cycles': cycles,
    'frames': 100,
    'valid_frames': 90,
    'recognition': 'vision-experimental-2',
  };
  Map<String, dynamic> frame(DateTime now, int seq) => {
    ...stats(),
    'sequence': seq,
    'timestamp_ms': now.toUtc().millisecondsSinceEpoch,
    'status': 'tracking',
    'points': {
      'wrist': {'x': 0.5, 'y': 0.5, 'confidence': 0.9},
    },
  };
}

class GateSave extends MemoryPersistence {
  Completer<void>? gate;
  @override
  Future<void> save(String mode, Map<String, dynamic> payload) async {
    await gate?.future;
    await super.save(mode, payload);
  }
}

Future<AppStore> ready(MemoryPersistence p, DateTime Function() clock) async {
  final s = AppStore(p, clock: clock);
  await s.initialize();
  await s.chooseMode(DataMode.healthkit);
  await s.selectPlan('qishi-1');
  return s;
}

Future<void> openPreparation(WidgetTester t) async {
  final dynamic shell = t.state(find.byType(TaijiShell));
  unawaited(shell.open('prepare') as Future<void>);
  await t.pumpAndSettle();
}

Future<void> startAfterCountdown(WidgetTester t) async {
  await t.ensureVisible(find.byKey(const Key('start-training')));
  await t.tap(find.byKey(const Key('start-training')));
  await t.pump();
  for (var i = 0; i < 3; i++) {
    await t.pump(const Duration(seconds: 1));
  }
  await t.pump();
}

void main() {
  test(
    'R3 resumed segment checkpoint survives loss with total time and cycles',
    () async {
      var now = DateTime(2026, 11, 5, 10);
      final p = MemoryPersistence();
      final s = await ready(p, () => now);
      final b = SegmentCamera();
      await s.beginTraining(camera: b);
      b.cycles = 2;
      now = now.add(const Duration(seconds: 22));
      s.cameraEvent(b.frame(now, 1));
      await Future<void>.delayed(Duration.zero);
      await s.pauseTraining();
      now = now.add(const Duration(minutes: 5));
      await s.resumeTraining(camera: b);
      b.cycles = 1;
      now = now.add(const Duration(seconds: 10));
      s.cameraEvent(b.frame(now, 1));
      await Future<void>.delayed(Duration.zero);
      expect(s.currentCameraPoints, isNotEmpty);
      now = now.add(const Duration(seconds: 2));
      expect(s.currentCameraPoints, isEmpty);
      final restored = AppStore(
        p,
        clock: () => now.add(const Duration(hours: 3)),
      );
      await restored.initialize();
      expect(restored.activeDuration.inSeconds, 32);
      await restored.finishTraining();
      expect(restored.sessions.single['valid_cycles'], 3);
    },
  );
  test('R3 low frequency time checkpoint and failed save use last confirmed progress', () async {
    var now = DateTime(2026, 11, 5, 10);
    final p = MemoryPersistence();
    final s = await ready(p, () => now);
    final b = SegmentCamera();
    await s.beginTraining(camera: b);
    now = now.add(const Duration(seconds: 6));
    await s.checkpointTraining();
    expect(s.confirmedTrainingDuration.inSeconds, 6);
    p.fail = true;
    now = now.add(const Duration(seconds: 6));
    await s.checkpointTraining();
    expect(s.active!.status, TrainingStatus.paused);
    expect(s.activeDuration.inSeconds, 6);
    expect(s.error, isNotNull);
  });
  test('R2 failed resume cannot settle the previous segment twice', () async {
    var now = DateTime(2026, 11, 5, 10);
    final s = await ready(MemoryPersistence(), () => now);
    final b = SegmentCamera();
    await s.beginTraining(camera: b);
    b.cycles = 2;
    now = now.add(const Duration(seconds: 22));
    s.cameraEvent(b.frame(now, 1));
    await Future<void>.delayed(Duration.zero);
    await s.pauseTraining();
    b.allow = false;
    expect(await s.resumeTraining(camera: b), false);
    await s.finishTraining();
    expect(s.sessions.single['valid_cycles'], 2);
    expect(s.sessions.single['recognition'], 'vision-experimental-2');
  });
  test(
    'R2 pause restart finish retains recognition and confirmed counts',
    () async {
      var now = DateTime(2026, 11, 5, 10);
      final p = MemoryPersistence();
      final s = await ready(p, () => now);
      final b = SegmentCamera();
      await s.beginTraining(camera: b);
      b.cycles = 2;
      now = now.add(const Duration(seconds: 22));
      s.cameraEvent(b.frame(now, 1));
      await Future<void>.delayed(Duration.zero);
      await s.pauseTraining();
      final reload = AppStore(p, clock: () => now);
      await reload.initialize();
      await reload.finishTraining();
      expect(reload.sessions.single['valid_cycles'], 2);
      expect(reload.sessions.single['recognition'], 'vision-experimental-2');
    },
  );
  test(
    'R3 accepted cycle checkpoints survive process loss without a pause',
    () async {
      var now = DateTime(2026, 11, 5, 10);
      final p = MemoryPersistence();
      final s = await ready(p, () => now);
      final b = SegmentCamera();
      await s.beginTraining(camera: b);
      b.cycles = 2;
      now = now.add(const Duration(seconds: 22));
      s.cameraEvent(b.frame(now, 1));
      await Future<void>.delayed(Duration.zero);
      now = now.add(const Duration(hours: 2));
      final reload = AppStore(p, clock: () => now);
      await reload.initialize();
      expect(reload.active!.status, TrainingStatus.paused);
      expect(reload.activeDuration.inSeconds, 22);
      expect(reload.sessions.single['valid_cycles'], 2);
    },
  );
  test(
    'R1 pause requested during resume save freezes time immediately',
    () async {
      var now = DateTime(2026, 11, 5, 10);
      final p = GateSave();
      final s = await ready(p, () => now);
      final b = SegmentCamera();
      await s.beginTraining(camera: b);
      now = now.add(const Duration(seconds: 10));
      await s.pauseTraining();
      p.gate = Completer<void>();
      final gate = p.gate!;
      final resuming = s.resumeTraining(camera: b);
      await Future<void>.delayed(Duration.zero);
      final pausing = s.pauseTraining();
      final status = s.active!.status;
      now = now.add(const Duration(minutes: 2));
      gate.complete();
      await resuming;
      await pausing;
      await Future<void>.delayed(Duration.zero);
      expect(status, TrainingStatus.paused);
      expect(s.active!.status, TrainingStatus.paused);
      expect(s.activeDuration.inSeconds, 10);
    },
  );
  test(
    'R9 resume clears old points and rejects a previous segment packet',
    () async {
      var now = DateTime(2026, 11, 5, 10);
      final s = await ready(MemoryPersistence(), () => now);
      final b = SegmentCamera();
      await s.beginTraining(camera: b);
      b.cycles = 2;
      now = now.add(const Duration(seconds: 5));
      final old = b.frame(now, 1);
      s.cameraEvent(old);
      await Future<void>.delayed(Duration.zero);
      await s.pauseTraining();
      await s.resumeTraining(camera: b);
      expect(s.cameraData['points'] as Map? ?? {}, isEmpty);
      s.cameraEvent({...old, 'sequence': 999});
      expect(s.cameraData['valid_cycles'], 2);
    },
  );
  testWidgets(
    'R1 leaving preparation cancels a pending successful camera receipt',
    (t) async {
      final p = MemoryPersistence();
      final s = await ready(p, () => DateTime(2026, 11, 5, 10));
      final b = SegmentCamera();
      await t.pumpWidget(TaijiApp(store: s, bridge: b));
      await t.pumpAndSettle();
      await openPreparation(t);
      b.startGate = Completer<BridgeReply>();
      await startAfterCountdown(t);
      await t.tap(find.byTooltip('返回上一页'));
      await t.pumpAndSettle();
      b.startGate!.complete(
        BridgeReply('ok', '', {
          'session_id': b.sessionId,
          'segment_id': 'late',
        }),
      );
      await t.pumpAndSettle();
      expect(s.active, isNull);
      expect(s.sessions, isEmpty);
      await t.pumpWidget(const SizedBox());
      await b.source.close();
    },
  );
  test('R4 rest days are civil-date keys in the report timezone', () async {
    final s = await ready(MemoryPersistence(), () => DateTime(2026, 11, 5, 12));
    await s.completeRest(true);
    expect(s.restDays.contains(civilDate(s.clock())), true);
  });
}
