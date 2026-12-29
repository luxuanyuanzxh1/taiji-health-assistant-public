import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/features/pages.dart';
import 'package:taiji_app/features/camera_preview.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'astra_round2_training_test.dart' show SegmentCamera, ready;
import 'course_training_store_test.dart' show ReferenceCamera;

void main() {
  testWidgets(
    'session average remains visible when the current pose is lost and when paused',
    (t) async {
      final now = DateTime.utc(2026, 11, 7);
      final store = await ready(MemoryPersistence(), () => now);
      final camera = ReferenceCamera();
      store.practiceCourseId = '091';
      store.practiceCourseTitle = '测试课程';
      await store.beginTraining(camera: camera);
      for (final (sequence, value) in [(1, 80), (2, 60)]) {
        store.cameraEvent({
          ...camera.frame(now, sequence),
          'matchScore': value,
          'match_time': sequence.toDouble(),
          'matchReason': 'ready',
        });
      }
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: store,
              builder: (_, _) => Column(
                children: [
                  Expanded(
                    child: FeaturePage(
                      route: 'practice',
                      store: store,
                      bridge: camera,
                      open: (_) async {},
                      start: () async {},
                    ),
                  ),
                  TrainingScoreSummary(summary: store.activeScoreSummary),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.text('本次平均 70 分'), findsOneWidget);
      expect(find.text('2 次有效评分'), findsOneWidget);
      store.cameraEvent({
        ...camera.frame(now, 3),
        'status': 'no_person',
        'points': <String, dynamic>{},
        'matchScore': null,
        'matchReason': 'person',
      });
      await t.pump();
      expect(find.text('— 分'), findsOneWidget);
      expect(find.text('本次平均 70 分'), findsOneWidget);
      await store.pauseTraining();
      await t.pump();
      expect(find.text('本次平均 70 分'), findsOneWidget);
      expect((store.sessions.single['score_summary'] as Map)['average'], 70);
      await t.pumpWidget(const SizedBox());
      await camera.source.close();
    },
  );
  testWidgets(
    'analyzed courses can start directly when the daily plan is rest',
    (t) async {
      t.view.physicalSize = const Size(393, 852);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final store = await ready(
        MemoryPersistence(),
        () => DateTime.utc(2026, 11, 5),
      );
      await store.selectPlan('rest');
      store.practiceCourseId = '015';
      store.practiceCourseTitle = '弓马挪移';
      final bridge = SegmentCamera();
      var starts = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'prepare',
              store: store,
              bridge: bridge,
              open: (_) async {},
              start: () async {
                starts++;
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final button = find.byKey(const Key('start-training'));
      expect(t.getRect(button).bottom, lessThanOrEqualTo(852));
      await t.ensureVisible(button);
      await t.tap(button);
      await t.pump();
      expect(find.text('3'), findsOneWidget);
      expect(starts, 0);
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
      expect(starts, 1);
      expect(find.text('选择 1 分钟'), findsNothing);
      expect(find.text('结束'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await bridge.source.close();
    },
  );
  testWidgets(
    'leaving during countdown stops preview and never starts training',
    (t) async {
      final store = await ready(
        MemoryPersistence(),
        () => DateTime.utc(2026, 11, 5),
      );
      store.practiceCourseId = '015';
      final camera = SegmentCamera();
      var starts = 0;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'prepare',
              store: store,
              bridge: camera,
              open: (_) async {},
              start: () async {
                starts++;
              },
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.ensureVisible(find.byKey(const Key('start-training')));
      await t.tap(find.byKey(const Key('start-training')));
      await t.pump();
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 4));
      expect(starts, 0);
      expect(camera.stops, greaterThan(0));
      await camera.source.close();
    },
  );
  testWidgets('camera refusal remains visible and prevents starting', (
    t,
  ) async {
    final store = await ready(
      MemoryPersistence(),
      () => DateTime.utc(2026, 11, 5),
    );
    store.practiceCourseId = '015';
    final camera = SegmentCamera()..allow = false;
    var starts = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeaturePage(
            route: 'prepare',
            store: store,
            bridge: camera,
            open: (_) async {},
            start: () async {
              starts++;
            },
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    expect(find.textContaining('合成拒绝'), findsWidgets);
    expect(
      t.widget<FilledButton>(find.byKey(const Key('start-training'))).onPressed,
      isNotNull,
    );
    await t.ensureVisible(find.byKey(const Key('start-training')));
    await t.tap(find.byKey(const Key('start-training')));
    await t.pumpAndSettle();
    expect(starts, 0);
    await t.pumpWidget(const SizedBox());
    await camera.source.close();
  });
  testWidgets('preparation shows empty scores before the camera starts', (
    t,
  ) async {
    final s = await ready(MemoryPersistence(), () => DateTime.utc(2026, 11, 5));
    final camera = SegmentCamera();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeaturePage(
            route: 'prepare',
            store: s,
            bridge: camera,
            open: (_) async {},
            start: () async {},
          ),
        ),
      ),
    );
    expect(find.text('— 分'), findsOneWidget);
    expect(find.text('手臂  —'), findsOneWidget);
    expect(find.byKey(const Key('start-training')), findsOneWidget);
    expect(s.active, isNull);
    await t.pumpWidget(const SizedBox());
    await camera.source.close();
  });
  testWidgets(
    'score appears only for a fresh tracked frame and disappears when paused',
    (t) async {
      final now = DateTime.utc(2026, 11, 5);
      final s = await ready(MemoryPersistence(), () => now);
      final camera = SegmentCamera();
      await s.beginTraining(camera: camera);
      s.practiceCourseTitle = '本地课程';
      s.cameraEvent({
        ...camera.frame(now, 1),
        'matchScore': 86,
        'matchParts': {'arms': 80, 'torso': 90, 'legs': 70},
      });
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListenableBuilder(
              listenable: s,
              builder: (_, _) => FeaturePage(
                route: 'practice',
                store: s,
                bridge: camera,
                open: (_) async {},
                start: () async {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('86 分'), findsOneWidget);
      expect(find.text('腿部  70'), findsOneWidget);
      expect(find.textContaining('检查腿部动作'), findsOneWidget);
      s.cameraEvent({
        ...camera.frame(now, 2),
        'status': 'low_confidence',
        'matchReason': 'ready',
        'points': <String, dynamic>{},
        'matchScore': 76,
        'matchParts': {'torso': 82, 'legs': 70},
      });
      await t.pump();
      expect(find.text('76 分'), findsOneWidget);
      expect(find.text('手臂  —'), findsOneWidget);
      s.cameraEvent({
        ...camera.frame(now, 3),
        'status': 'no_person',
        'matchScore': null,
        'matchParts': <String, int>{},
        'matchReason': 'person',
      });
      await t.pump();
      expect(find.text('— 分'), findsOneWidget);
      expect(find.textContaining('寻找清晰的全身动作'), findsOneWidget);
      await s.pauseTraining();
      await t.pump();
      expect(find.text('— 分'), findsOneWidget);
      expect(find.text('腿部  —'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await camera.source.close();
    },
  );
  testWidgets('preparation remains usable with enlarged system text', (
    t,
  ) async {
    t.view.physicalSize = const Size(375, 812);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final s = await ready(MemoryPersistence(), () => DateTime.utc(2026, 11, 5));
    final camera = SegmentCamera();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeaturePage(
            route: 'prepare',
            store: s,
            bridge: camera,
            open: (_) async {},
            start: () async {},
          ),
        ),
      ),
    );
    await t.pump();
    expect(t.takeException(), isNull);
    await t.ensureVisible(find.byKey(const Key('start-training')));
    await t.pump();
    expect(
      find.byKey(const Key('start-training')).hitTestable(),
      findsOneWidget,
    );
    await t.pumpWidget(const SizedBox());
    await camera.source.close();
  });
  testWidgets(
    'saved course result names the course and does not present it as qishi',
    (t) async {
      final now = DateTime.utc(2026, 11, 5);
      final s = await ready(MemoryPersistence(), () => now);
      final camera = ReferenceCamera();
      s.practiceCourseId = 'local-1';
      s.practiceCourseTitle = '本地云手';
      await s.beginTraining(camera: camera);
      s.cameraEvent({
        ...camera.frame(now, 1),
        'matchScore': 86,
        'matchParts': {'arms': 80},
      });
      expect(await s.finishTraining(), isTrue);
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'result',
              store: s,
              bridge: camera,
              open: (_) async {},
              start: () async {},
            ),
          ),
        ),
      );
      expect(find.text('本地云手记录已保存'), findsOneWidget);
      expect(find.text('最近一次有效动作匹配度 86 分'), findsOneWidget);
      expect(find.textContaining('完整起落'), findsNothing);
      await t.pumpWidget(const SizedBox());
      await camera.source.close();
    },
  );
}
