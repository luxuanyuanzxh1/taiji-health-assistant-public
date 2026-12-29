import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/domain.dart';

import 'app_flow_test.dart' show MemoryPersistence, seedSyntheticRecords;

class FlakyReads extends MemoryPersistence {
  String? failScope;
  @override
  Future<Map<String, dynamic>?> load(String mode) async {
    if (failScope == mode) {
      failScope = null;
      throw Exception('temporary read failure');
    }
    return super.load(mode);
  }
}

Future<void> seed(FlakyReads p) async {
  seedSyntheticRecords(p, active: true);
  final original = AppStore(p);
  await original.initialize();
  await original.setGoal(450);
  await original.sendMessage('已有的本地对话');
  await original.finishTraining();
}

void main() {
  test(
    'failed selected payload read inhibits all writes until explicit retry',
    () async {
      final p = FlakyReads();
      await seed(p);
      final before = jsonEncode(p.values);
      p.failScope = 'healthkit';
      final recovered = AppStore(p);
      await recovered.initialize();
      expect(recovered.error, isNotNull);
      expect(await recovered.sendMessage('不能覆盖旧记录'), isFalse);
      expect(await recovered.setGoal(420), isFalse);
      expect(await recovered.selectPlan('rest'), isFalse);
      expect(await recovered.chooseMode(DataMode.healthkit), isFalse);
      expect(await recovered.updateSettings(motion: true), isFalse);
      expect(jsonEncode(p.values), before);
      expect(recovered.error, isNotNull);
      await recovered.initialize();
      expect(recovered.error, isNull);
      expect(recovered.goal, 450);
      expect(recovered.sessions.length, 1);
      expect(recovered.chat.length, 2);
      expect(await recovered.sendMessage('重试后正常保存'), isTrue);
      expect(recovered.chat.length, 4);
      expect(recovered.sessions.length, 1);
      final reload = AppStore(p);
      await reload.initialize();
      expect(reload.chat.length, 4);
    },
  );
  test(
    'settings read failure cannot be bypassed by changing mode or settings',
    () async {
      final p = FlakyReads();
      await seed(p);
      final before = jsonEncode(p.values);
      p.failScope = 'settings';
      final s = AppStore(p);
      await s.initialize();
      expect(await s.chooseMode(DataMode.healthkit), isFalse);
      expect(await s.updateSettings(speechVolume: .1), isFalse);
      expect(await s.setGoal(420), isFalse);
      expect(jsonEncode(p.values), before);
      await s.initialize();
      expect(s.mode, DataMode.healthkit);
      expect(s.firstRun, isFalse);
      expect(s.goal, 450);
      expect(await s.chooseMode(DataMode.healthkit), isTrue);
    },
  );
  testWidgets(
    'failed read offers visible retry which restores saved local data',
    (t) async {
      final p = FlakyReads();
      await seed(p);
      p.failScope = 'healthkit';
      final s = AppStore(p);
      await s.initialize();
      await t.pumpWidget(TaijiApp(store: s));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('retry-local-load')));
      await t.pumpAndSettle();
      expect(s.goal, 450);
      expect(s.chat.length, 2);
      expect(s.sessions.length, 1);
      expect(find.byKey(const Key('retry-local-load')), findsNothing);
    },
  );
}
