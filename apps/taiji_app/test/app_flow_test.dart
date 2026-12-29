import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/domain/domain.dart';

import 'fixtures/demo_data.dart';

class MemoryPersistence implements LocalPersistence {
  final values = <String, Map<String, dynamic>>{};
  bool fail = false;
  @override
  Future<Map<String, dynamic>?> load(String mode) async => values[mode] == null
      ? null
      : jsonDecode(jsonEncode(values[mode])) as Map<String, dynamic>;
  @override
  Future<void> save(String mode, Map<String, dynamic> payload) async {
    if (fail) throw Exception('disk full');
    values[mode] = jsonDecode(jsonEncode(payload)) as Map<String, dynamic>;
  }

  @override
  Future<void> clearAll() async {
    if (fail) throw Exception('disk full');
    values.clear();
  }
}

void seedSyntheticRecords(
  MemoryPersistence p, {
  DateTime? at,
  bool active = false,
}) {
  final now = at ?? DateTime.now();
  final days = DemoData.generate(asOf: now)
      .map(
        (day) => HealthDay.fromJson({
          ...day.toJson(),
          'data_mode': 'healthkit',
          'source': 'fixture.watch',
        }),
      )
      .toList();
  p.values['settings'] = {'mode': 'healthkit', 'firstRun': false};
  p.values['healthkit'] = {
    'goal': 480,
    'goalVersions': [
      {'minutes': 480, 'effective_at': now.toIso8601String()},
    ],
    'days': days.map((day) => day.toJson()).toList(),
    'snapshots': [
      {
        ...StateEngine()
            .evaluate(days, asOf: now, sleepGoalMinutes: 480)
            .toJson(),
        'goal_minutes': 480,
      },
    ],
    'sessions': [],
    'chat': [],
  };
  if (active) {
    final session =
        TrainingSession(
            id: 'fixture-existing',
            templateId: 'qishi',
            templateVersion: '0.1',
            mode: 'healthkit',
          )
          ..prepare()
          ..markReady()
          ..start(now);
    p.values['healthkit']!['sessions'] = [
      {
        ...session.toJson(at: now),
        'started_at': now.toUtc().toIso8601String(),
        'active_milliseconds': 0,
        'score': null,
      },
    ];
  }
}

void main() {
  test('real selection is durable and rejects removed demo mode', () async {
    final p = MemoryPersistence();
    final s = AppStore(p);
    await s.initialize();
    expect(await s.chooseMode(DataMode.demo), false);
    expect(s.days, isEmpty);
    expect(s.goal, isNull);
    expect(await s.chooseMode(DataMode.healthkit), true);
    await s.setGoal(450);
    final reload = AppStore(p);
    await reload.initialize();
    expect(reload.mode, DataMode.healthkit);
    expect(reload.firstRun, false);
    expect(reload.goal, 450);
  });
  test(
    'goal versions append while saved snapshots retain original rules',
    () async {
      final p = MemoryPersistence();
      seedSyntheticRecords(p);
      final s = AppStore(p);
      await s.initialize();
      final original = jsonEncode(s.snapshots.first);
      await s.setGoal(420);
      expect(s.goalVersions.length, 2);
      expect(jsonEncode(s.snapshots.first), original);
      expect(s.goalVersions.last['minutes'], 420);
    },
  );
  test(
    'one session survives pause, repeat start, reload, resume and finish',
    () async {
      var now = DateTime(2026, 11, 4, 10);
      final p = MemoryPersistence();
      seedSyntheticRecords(p, at: now, active: true);
      final s = AppStore(p, clock: () => now);
      await s.initialize();
      expect(await s.resumeTraining(), isTrue);
      final id = s.active!.id;
      expect(await s.beginTraining(), isFalse);
      now = now.add(const Duration(seconds: 12));
      await s.pauseTraining();
      now = now.add(const Duration(minutes: 5));
      expect(s.activeDuration.inSeconds, 12);
      final reload = AppStore(p, clock: () => now);
      await reload.initialize();
      expect(reload.active!.id, id);
      expect(reload.active!.status, TrainingStatus.paused);
      expect(reload.activeDuration.inSeconds, 12);
      await reload.resumeTraining();
      now = now.add(const Duration(seconds: 3));
      await reload.finishTraining();
      expect(reload.sessions.length, 1);
      expect(reload.sessions.single['active_milliseconds'], 15000);
      expect(reload.sessions.single['score'], isNull);
      expect(await reload.finishTraining(), isFalse);
    },
  );
  test(
    'save and delete failures are surfaced without claiming success',
    () async {
      final p = MemoryPersistence();
      seedSyntheticRecords(p);
      final s = AppStore(p);
      await s.initialize();
      p.fail = true;
      expect(await s.setGoal(420), isFalse);
      expect(s.error, isNotNull);
      expect(s.goal, 480);
      expect(await s.clearLocal(), isFalse);
      expect(s.days.length, 45);
    },
  );
  test(
    'clear stays clean after reload until explicit user selection',
    () async {
      final p = MemoryPersistence();
      seedSyntheticRecords(p);
      final s = AppStore(p);
      await s.initialize();
      expect(await s.clearLocal(), isTrue);
      final reload = AppStore(p);
      await reload.initialize();
      expect(reload.firstRun, isTrue);
      expect(reload.mode, DataMode.healthkit);
      expect(reload.days, isEmpty);
      expect(reload.goal, isNull);
    },
  );
  testWidgets(
    'five tabs and detail-plan-preparation flow work with real store',
    (t) async {
      final p = MemoryPersistence();
      seedSyntheticRecords(p);
      final s = AppStore(p);
      await s.initialize();
      await t.pumpWidget(TaijiApp(store: s));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('tab-records')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('state-detail')));
      await t.tap(find.byKey(const Key('state-detail')));
      await t.pumpAndSettle();
      expect(find.text('八态依据'), findsWidgets);
      await t.ensureVisible(find.byKey(const Key('open-plan')));
      await t.tap(find.byKey(const Key('open-plan')));
      await t.pumpAndSettle();
      expect(find.text('今日方案'), findsWidgets);
      await t.ensureVisible(find.byKey(const Key('plan-start')));
      await t.tap(find.byKey(const Key('plan-start')));
      await t.pumpAndSettle();
      expect(find.text('训练准备'), findsWidgets);
      await t.tap(find.byTooltip('返回上一页'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('返回'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('返回'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('返回'));
      await t.pumpAndSettle();
      for (final entry in {
        'practice': '太极跟练',
        'records': '健康报告',
        'companion': '太极AI助手',
        'profile': '我的',
      }.entries) {
        if (entry.key == 'records' || entry.key == 'companion') {
          await t.tap(find.byKey(const Key('tab-today')));
          await t.pumpAndSettle();
          await t.ensureVisible(find.byKey(Key('tab-${entry.key}')));
        }
        await t.tap(find.byKey(Key('tab-${entry.key}')));
        await t.pumpAndSettle();
        expect(find.text(entry.value), findsWidgets);
        if (entry.key == 'records' || entry.key == 'companion') {
          await t.tap(find.byTooltip('返回'));
          await t.pumpAndSettle();
        }
      }
      await t.ensureVisible(find.byKey(const Key('privacy')));
      await t.tap(find.byKey(const Key('privacy')));
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('delete-local')));
      await t.tap(find.byKey(const Key('delete-local')));
      await t.pumpAndSettle();
      expect(find.text('仅删除本 App 副本'), findsOneWidget);
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
      expect(s.days.length, 45);
    },
  );
}
