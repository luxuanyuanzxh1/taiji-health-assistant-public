import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taiji_app/main.dart' as app;
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/domain/domain.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const enabled = bool.fromEnvironment('RUN_NO_DEMO_QA');
  if (!enabled) return;
  testWidgets(
    'real empty-mode pages have no demo controls or invented records',
    (tester) async {
      final store = await app.bootstrap(bridge: AppleBridge());
      await tester.pumpAndSettle();
      expect(store.mode, DataMode.healthkit);
      expect(store.days, isEmpty);
      expect(store.goal, isNull);
      expect(find.byKey(const Key('choose-demo')), findsNothing);
      if (store.firstRun) {
        await tester.ensureVisible(find.byKey(const Key('choose-real')));
        await tester.tap(find.byKey(const Key('choose-real')));
        await tester.pumpAndSettle();
      }
      expect(find.text('暂不定态'), findsWidgets);
      await tester.tap(find.byKey(const Key('state-detail')));
      await tester.pumpAndSettle();
      expect(find.text('八态依据'), findsWidgets);
      await tester.ensureVisible(find.byKey(const Key('open-plan')));
      await tester.tap(find.byKey(const Key('open-plan')));
      await tester.pumpAndSettle();
      expect(find.text('今日方案'), findsWidgets);
      await tester.ensureVisible(find.text('短版 · 1 分钟'));
      await tester.tap(find.text('短版 · 1 分钟'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('plan-start')));
      await tester.tap(find.byKey(const Key('plan-start')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('start-training')));
      await tester.tap(find.byKey(const Key('start-training')));
      await tester.pumpAndSettle();
      expect(store.active, isNull);
      expect(store.sessions, isEmpty);
      expect(store.error,contains('模拟器'));
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('返回'));
      await tester.pumpAndSettle();
      for (final entry in {
        'practice': '太极跟练',
        'records': '数据记录',
        'companion': '太极伙伴',
        'profile': '我的',
      }.entries) {
        await tester.tap(find.byKey(Key('tab-${entry.key}')));
        await tester.pumpAndSettle();
        expect(find.text(entry.value), findsWidgets);
      }
      await tester.ensureVisible(find.byKey(const Key('privacy')));
      await tester.tap(find.byKey(const Key('privacy')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('demo-switch')), findsNothing);
      expect(store.days, isEmpty);
    },
  );
}
