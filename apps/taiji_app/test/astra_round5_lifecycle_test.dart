import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/apple_bridge.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'astra_round2_training_test.dart'
    show ready, SegmentCamera, openPreparation, startAfterCountdown;

void main() {
  for (final resume in [false, true]) {
    testWidgets(
      '${resume ? "resume" : "begin"} receipt arriving during inactive must not accrue time',
      (t) async {
        var now = DateTime.utc(2026, 11, 5, 2);
        final s = await ready(MemoryPersistence(), () => now);
        final camera = SegmentCamera();
        if (resume) {
          await s.beginTraining(camera: camera);
          await s.pauseTraining();
        }
        final previousStops = camera.stops;
        late Completer<BridgeReply> opening;
        await t.pumpWidget(TaijiApp(store: s, bridge: camera));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('tab-practice')));
        await t.pumpAndSettle();
        if (resume) {
          opening = camera.startGate = Completer<BridgeReply>();
          await t.tap(find.byKey(const Key('pause-resume')));
          await t.pump();
        } else {
          await openPreparation(t);
          opening = camera.startGate = Completer<BridgeReply>();
          await startAfterCountdown(t);
        }
        expect(s.trainingStarting, true);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
        await t.pump();
        camera.segment = 'late-accepted';
        opening.complete(BridgeReply('ok', '', camera.stats()));
        await t.pump();
        await t.pump();
        now = now.add(const Duration(seconds: 8));
        await t.pump(const Duration(seconds: 8));
        await t.pump();
        final status = s.active?.status.name,
            ms = s.activeDuration.inMilliseconds;
        final saved = s.sessions.isEmpty
            ? 0
            : s.sessions.last['active_milliseconds'];
        debugPrint(
          'resume=$resume status=$status elapsedMs=$ms savedMs=$saved stopsSinceAttempt=${camera.stops - previousStops}',
        );
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await t.pumpWidget(const SizedBox());
        await t.pump();
        await camera.source.close();
        expect(
          status,
          isNot('running'),
          reason: 'An inactive app cannot accept a running capture session.',
        );
        expect(ms, 0);
        expect(saved, 0);
      },
    );
  }
}
