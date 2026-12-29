import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/domain/domain.dart';
import 'package:taiji_app/features/pages.dart';

import 'app_flow_test.dart' show MemoryPersistence;

void main() {
  test(
    'legacy demo preference never loads demo health or overwrites real data',
    () async {
      final persistence = MemoryPersistence();
      persistence.values['settings'] = {
        'mode': 'demo',
        'firstRun': false,
        'volume': 0.4,
      };
      persistence.values['demo'] = {
        'goal': 480,
        'days': [
          {'synthetic': true},
        ],
      };
      persistence.values['healthkit'] = {
        'goal': 450,
        'chat': [
          {'role': 'user', 'text': 'fixture'},
        ],
      };
      final store = AppStore(persistence);
      await store.initialize();
      expect(store.mode, DataMode.healthkit);
      expect(store.goal, 450);
      expect(store.days, isEmpty);
      expect(store.volume, 0.4);
      expect(store.chat.single['text'], 'fixture');
      expect(persistence.values['healthkit']!['goal'], 450);
    },
  );

  test(
    'demo selection is rejected and never creates synthetic records',
    () async {
      final persistence = MemoryPersistence();
      final store = AppStore(persistence);
      await store.initialize();
      expect(await store.chooseMode(DataMode.demo), false);
      expect(store.mode, DataMode.healthkit);
      expect(store.days, isEmpty);
      expect(persistence.values.containsKey('demo'), false);
      expect(await store.beginTraining(), false);
      expect(store.sessions, isEmpty);
    },
  );

  testWidgets('onboarding and privacy expose no demo entry or switch', (
    tester,
  ) async {
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    await tester.pumpWidget(TaijiApp(store: store));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('choose-demo')), findsNothing);
    expect(find.byKey(const Key('choose-real')), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeaturePage(
            route: 'privacy',
            store: store,
            bridge: AppleBridge(),
            open: (_) async {},
            start: () async {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('demo-switch')), findsNothing);
    expect(find.text('演示模式'), findsNothing);
  });
}
