import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/features/pages.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'astra_round2_training_test.dart' show ready, SegmentCamera;

void main() {
  testWidgets(
    'finished result pending persistence uses frozen totals in primary metrics',
    (t) async {
      var now = DateTime.utc(2026, 11, 5, 2);
      final db = MemoryPersistence(),
          store = await ready(db, () => now),
          camera = SegmentCamera();
      await store.beginTraining(camera: camera);
      now = now.add(const Duration(seconds: 20));
      camera.cycles = 2;
      store.cameraEvent(camera.frame(now, 1));
      await t.pump();
      now = now.add(const Duration(seconds: 4));
      camera.cycles = 3;
      db.fail = true;
      expect(await store.finishTraining(), false);
      expect(store.hasPendingFinish, true);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'practice',
              store: store,
              bridge: camera,
              open: (_) async {},
              start: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final timers = t
          .widgetList<Text>(find.byKey(const Key('training-timer')))
          .toList();
      final timer = timers.isEmpty ? null : timers.single.data;
      final cycles = t
          .widgetList<Text>(find.byType(Text))
          .map((x) => x.data ?? '')
          .firstWhere((x) => x.startsWith('完整起落 '), orElse: () => '');
      final pending = t
          .widgetList<Text>(find.byType(Text))
          .map((x) => x.data ?? '')
          .firstWhere((x) => x.startsWith('待保存：'), orElse: () => '');
      debugPrint(
        'primary timer=$timer; cycle label=$cycles; pending line=$pending',
      );
      await t.pumpWidget(const SizedBox());
      await t.pump();
      await camera.source.close();
      expect(pending, contains('00:24'));
      expect(pending, contains('3 次'));
      expect(
        timer == null || timer == '00:24',
        isTrue,
        reason: 'Unqualified primary total must match the pending finish receipt or be hidden.',
      );
      expect(cycles.isEmpty || cycles.contains('3 次'), isTrue);
    },
  );
}
