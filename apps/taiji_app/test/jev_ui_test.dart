import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/features/pages.dart';

import 'app_flow_test.dart' show MemoryPersistence, seedSyntheticRecords;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Jev setup is explicit and opening today does not send health data',
    (t) async {
      final now = DateTime(2026, 11, 7, 10);
      final persistence = MemoryPersistence();
      seedSyntheticRecords(persistence, at: now);
      final store = AppStore(persistence, clock: () => now);
      await store.initialize();
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(AppleBridge.channel, (call) async {
            calls.add(call.method);
            return {'status': 'ok', 'message': '', 'data': <String, Object?>{}};
          });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'detail',
              store: store,
              bridge: AppleBridge(),
              open: (_) async {},
              start: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('本机规则判断'), findsOneWidget);
      expect(find.byKey(const Key('configure-jev')), findsOneWidget);
      expect(calls, isNot(contains('evaluateJev')));
      store.dispose();
    },
  );
  testWidgets(
    'today shows an explicitly provisional placeholder without records',
    (t) async {
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            AppleBridge.channel,
            (call) async => {
              'status': 'ok',
              'message': '',
              'data': <String, Object?>{},
            },
          );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'today',
              store: store,
              bridge: AppleBridge(),
              open: (_) async {},
              start: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('坤 · 暂定（资料不足） · 查看依据'), findsOneWidget);
      expect(store.snapshot.state, isNull);
      expect(store.recommendedPlan, 'rest');
      store.dispose();
    },
  );
  testWidgets(
    'health report shows the provisional state without fabricating a result',
    (t) async {
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            AppleBridge.channel,
            (call) async => {
              'status': 'ok',
              'message': '',
              'data': <String, Object?>{},
            },
          );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'records',
              store: store,
              bridge: AppleBridge(),
              open: (_) async {},
              start: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('坤'), findsWidgets);
      expect(find.textContaining('资料不足'), findsNothing);
      expect(find.textContaining('占位'), findsNothing);
      expect(store.snapshot.state, isNull);
      final date = DateTime.now().toIso8601String().split('T').first;
      final today = find.byKey(ValueKey('history-day-$date'));
      await t.ensureVisible(today);
      expect(
        find.descendant(of: today, matching: find.text('坤')),
        findsOneWidget,
      );
      await t.tap(today);
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(find.byKey(const Key('report-day-state'))).data,
        '坤',
      );
      expect(store.snapshot.state, isNull);
      store.dispose();
    },
  );
}
