import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taiji_app/main.dart' as app;
import 'package:taiji_app/data/apple_bridge.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('capture redesigned screens with empty simulator data', (t) async {
    final store = await app.bootstrap(bridge: AppleBridge());
    await t.pumpAndSettle();
    expect(store.days, isEmpty);
    expect(store.chat, isEmpty);
    if (store.firstRun) {
      await t.ensureVisible(find.byKey(const Key('choose-real')));
      await t.tap(find.byKey(const Key('choose-real')));
      await t.pumpAndSettle();
    }
    await binding.takeScreenshot('01_home');
    await t.tap(find.byKey(const Key('tab-records')));
    await t.pumpAndSettle();
    await binding.takeScreenshot('02_health');
    await t.tap(find.byKey(const Key('tab-today')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-companion')));
    await t.pumpAndSettle();
    await binding.takeScreenshot('03_companion');
    await t.tap(find.byKey(const Key('tab-practice')));
    await t.pumpAndSettle();
    await binding.takeScreenshot('04_practice');
    await t.tap(find.byKey(const Key('tab-profile')));
    await t.pumpAndSettle();
    await binding.takeScreenshot('05_profile');
  });
}
