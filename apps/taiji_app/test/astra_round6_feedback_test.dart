import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/apple_bridge.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'astra_round2_training_test.dart'
    show SegmentCamera, ready, openPreparation, startAfterCountdown;

const started = '相机已启动，等待单人全身入镜。';

class DelayStop extends SegmentCamera {
  Completer<void>? stopGate;
  @override
  Future<BridgeReply> stopCamera() async {
    await stopGate?.future;
    return super.stopCamera();
  }
}

void main() {
  testWidgets(
    'a denied camera authorization retains the native settings guidance when returning to foreground',
    (t) async {
      final s = await ready(
            MemoryPersistence(),
            () => DateTime.utc(2026, 11, 5, 2),
          ),
          cam = DelayStop();
      late Completer<BridgeReply> reply;
      await t.pumpWidget(TaijiApp(store: s, bridge: cam));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('tab-practice')));
      await t.pumpAndSettle();
      await openPreparation(t);
      reply = cam.startGate = Completer<BridgeReply>();
      await startAfterCountdown(t);
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await t.pump();
      reply.complete(const BridgeReply('denied', '相机未获授权；可在设置中开启，或返回查看文字步骤。'));
      await t.pump();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      final message = s.error ?? '';
      debugPrint('denied under permission overlay: visible reason=$message');
      expect(s.sessions, isEmpty);
      await t.pumpWidget(const SizedBox());
      await t.pump();
      await cam.source.close();
      expect(
        message,
        matches(RegExp('授权|权限|设置')),
        reason: 'A real refusal needs a permission explanation, not a suggestion to repeat start.',
      );
    },
  );
  for (final resume in [false, true]) {
    testWidgets(
      'foreground returns while the rejected ${resume ? "resume" : "begin"} receipt is stopping',
      (t) async {
        var now = DateTime.utc(2026, 11, 5, 2);
        final store = await ready(MemoryPersistence(), () => now),
            cam = DelayStop();
        if (resume) {
          await store.beginTraining(camera: cam);
          await store.pauseTraining();
        }
        await t.pumpWidget(TaijiApp(store: store, bridge: cam));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('tab-practice')));
        await t.pumpAndSettle();
        late Completer<BridgeReply> sr;
        late Completer<void> stop;
        if (resume) {
          sr = cam.startGate = Completer<BridgeReply>();
          stop = cam.stopGate = Completer<void>();
          await t.tap(find.byKey(const Key('pause-resume')));
          await t.pump();
        } else {
          await openPreparation(t);
          sr = cam.startGate = Completer<BridgeReply>();
          stop = cam.stopGate = Completer<void>();
          await startAfterCountdown(t);
        }
        expect(store.trainingStarting, true);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await t.pump();
        cam.segment = 'audit-new';
        sr.complete(BridgeReply('ok', started, cam.stats()));
        await t.pump();
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pump();
        stop.complete();
        await t.pump();
        await t.pumpAndSettle();
        final status = store.active?.status.name,
            elapsed = store.activeDuration.inMilliseconds;
        final message = store.error,
            rendered = find.text(started).evaluate().length;
        // A subsequent explicit retry with a fresh native capture succeeds.
        cam.startGate = null;
        cam.stopGate = null;
        final retry = resume
            ? await store.resumeTraining(camera: cam)
            : await store.beginTraining(camera: cam);
        await store.finishTraining();
        await t.pumpWidget(const SizedBox());
        await t.pump();
        await cam.source.close();
        debugPrint(
          'resume=$resume statusAfterStop=$status elapsedMs=$elapsed userMessage=$message renderedStarted=$rendered explicitRetry=$retry',
        );
        expect(status, isNot('running'));
        expect(elapsed, 0);
        expect(retry, true);
        expect(
          rendered,
          0,
          reason: 'A discarded capture must not be shown as started after its stop receipt.',
        );
        expect(message, isNot(equals(started)));
      },
    );
  }
}
