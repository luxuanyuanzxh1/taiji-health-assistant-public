import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/domain.dart';

import 'camera_session_test.dart' show CameraReceipt;

import 'app_flow_test.dart' show MemoryPersistence, seedSyntheticRecords;

void main() {
  testWidgets('onboarding has no demo choice and never fills real records', (
    t,
  ) async {
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    await t.pumpWidget(TaijiApp(store: store));
    expect(find.byKey(const Key('choose-demo')), findsNothing);
    await t.ensureVisible(find.byKey(const Key('choose-real')));
    await t.tap(find.byKey(const Key('choose-real')));
    await t.pumpAndSettle();
    expect(store.mode, DataMode.healthkit);
    expect(store.days, isEmpty);
    expect(store.goal, isNull);
    await t.tap(find.byKey(const Key('tab-records')));
    await t.pumpAndSettle();
    const demo = bool.fromEnvironment('TAIJI_PRESENTATION');
    expect(find.text(demo ? '坤' : '暂不定态'), findsWidgets);
    expect(store.snapshots, isEmpty);
    expect(store.snapshot.state, isNull);
  });
  testWidgets('375-point width and large text keeps all tabs operable', (
    t,
  ) async {
    t.view.physicalSize = const Size(375, 812);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    await store.chooseMode(DataMode.healthkit);
    await t.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
        child: TaijiApp(store: store),
      ),
    );
    for (final key in [
      'today',
      'practice',
      'records',
      'companion',
      'profile',
    ]) {
      if (key == 'records' || key == 'companion') {
        await t.tap(find.byKey(const Key('tab-today')));
        await t.pumpAndSettle();
        await t.ensureVisible(find.byKey(Key('tab-$key')));
      }
      await t.tap(find.byKey(Key('tab-$key')));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      if (key == 'records' || key == 'companion') {
        await t.tap(find.byTooltip('返回'));
        await t.pumpAndSettle();
      }
    }
  });
  testWidgets('pause resumes and leaving ends and preserves the training', (
    t,
  ) async {
    var now = DateTime(2026, 11, 4, 10);
    final p = MemoryPersistence();
    seedSyntheticRecords(p, at: now, active: true);
    final store = AppStore(p, clock: () => now);
    await store.initialize();
    await store.resumeTraining();
    await t.pumpWidget(TaijiApp(store: store, bridge: CameraReceipt()));
    await t.tap(find.byKey(const Key('tab-practice')));
    await t.pumpAndSettle();
    final id = store.active!.id;
    now = now.add(const Duration(seconds: 10));
    await t.pump();
    await t.tap(find.byKey(const Key('pause-resume')));
    await t.pumpAndSettle();
    expect(store.active!.status, TrainingStatus.paused);
    now = now.add(const Duration(minutes: 2));
    expect(store.activeDuration.inSeconds, 10);
    await t.tap(find.byKey(const Key('pause-resume')));
    await t.pumpAndSettle();
    expect(store.active!.status, TrainingStatus.running);
    await t.tap(find.byKey(const Key('training-back')));
    await t.pumpAndSettle();
    expect(store.active, isNull);
    expect(
      store.sessions.any(
        (row) => row['id'] == id && row['status'] == 'finished',
      ),
      isTrue,
    );
    await t.pumpWidget(const SizedBox());
  });
}
