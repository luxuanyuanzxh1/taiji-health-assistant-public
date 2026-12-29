import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taiji_app/main.dart' as app;
import 'package:taiji_app/data/apple_bridge.dart';
void main(){
 final binding=IntegrationTestWidgetsFlutterBinding.ensureInitialized();
 testWidgets('capture current seven pages with real empty storage',(t)async{
  final s=await app.bootstrap(bridge:AppleBridge());await t.pumpAndSettle();
  expect(s.days,isEmpty);
  if(s.firstRun){await binding.takeScreenshot('00_onboarding');await t.ensureVisible(find.byKey(const Key('choose-real')));await t.tap(find.byKey(const Key('choose-real')));await t.pumpAndSettle();}
  await binding.takeScreenshot('01_today');
  await t.tap(find.byKey(const Key('state-detail')));await t.pumpAndSettle();await binding.takeScreenshot('02_eight_states');
  await t.ensureVisible(find.byKey(const Key('open-plan')));await t.tap(find.byKey(const Key('open-plan')));await t.pumpAndSettle();await binding.takeScreenshot('04_plan');
  await t.tap(find.byTooltip('返回'));await t.pumpAndSettle();await t.tap(find.byTooltip('返回'));await t.pumpAndSettle();
  for(final e in {'practice':'03_practice','records':'05_records','companion':'06_companion','profile':'07_profile'}.entries){await t.tap(find.byKey(Key('tab-${e.key}')));await t.pumpAndSettle();await binding.takeScreenshot(e.value);}
 });
}
