import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/features/pages.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/app/taiji_app.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'astra_round2_training_test.dart' show SegmentCamera, ready;

void main() {
  testWidgets('the visible stage uses the current camera frame', (t) async {
    final now = DateTime.utc(2026, 11, 5, 2),
        cam = SegmentCamera(),
        s = await ready(
          MemoryPersistence(),
          () => DateTime.utc(2026, 11, 5, 2),
        );
    await s.beginTraining(camera: cam);
    s.cameraEvent({...cam.frame(now, 1), 'phase': 'raised'});
    await t.pumpWidget(TaijiApp(store: s, bridge: cam));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-practice')));
    await t.pumpAndSettle();
    expect(find.text('阶段：抬臂'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await t.pump();
  });
  testWidgets(
    'saved result shows its own version and measured cycle completion',
    (t) async {
      final p = MemoryPersistence(), cam = SegmentCamera();
      var now = DateTime.utc(2026, 11, 5, 2);
      final s = await ready(p, () => now);
      await s.beginTraining(camera: cam);
      cam.cycles = 3;
      s.cameraEvent({...cam.frame(now, 1), 'phase': 'low'});
      now = now.add(const Duration(seconds: 20));
      await t.pump();
      expect(await s.finishTraining(), true);
      final row = s.sessions.single;
      expect(row['target_cycles'], 3);
      expect(row['completion_fraction'], 1.0);
      expect(row['score'], isNull);
      final restored = AppStore(p, clock: () => now);
      await restored.initialize();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'result',
              store: restored,
              bridge: cam,
              open: (_) async {},
              start: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        find.textContaining(row['template_version'] as String),
        findsOneWidget,
      );
      expect(find.text('周期完成 C：100%'), findsOneWidget);
      expect(find.textContaining('节奏 T：未校准'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await t.pump();
    },
  );
}
