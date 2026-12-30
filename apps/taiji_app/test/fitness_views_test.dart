import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/features/pages.dart';
import 'package:taiji_app/features/fitness_views.dart';
import 'package:taiji_app/features/course_library.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;
import 'course_library_test.dart' show CourseBridge;
import 'course_media_fixture.dart';
import 'fixtures/recorded_workouts.dart';

void main() {
  final captureKey = GlobalKey();
  setUpAll(() async {
    if (!const bool.fromEnvironment('FITNESS_CAPTURE')) return;
    for (final name in ['PingFang SC', 'Ahem']) {
      await (FontLoader(name)..addFont(
            File('/System/Library/Fonts/STHeiti Medium.ttc')
                .readAsBytes()
                .then(ByteData.sublistView),
          ))
          .load();
    }
    await (FontLoader('Songti SC')..addFont(
          File('/System/Library/Fonts/Supplemental/Songti.ttc')
              .readAsBytes()
              .then(ByteData.sublistView),
        ))
        .load();
    await (FontLoader(
      'MaterialIcons',
    )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
  });
  Future<void> capture(WidgetTester t, String name) async {
    if (!const bool.fromEnvironment('FITNESS_CAPTURE')) return;
    await t.pump();
    final boundary =
        captureKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
    await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final dir = Directory('../../reports/fitness-knowledge-20261106');
      await dir.create(recursive: true);
      await File('${dir.path}/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  setUp(() => rootBundle.evict('assets/videos/catalog.json'));
  testWidgets(
    'saved records, detail, all score samples and AI panel use same store',
    (t) async {
      t.view.physicalSize = const Size(393, 852);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final now = DateTime(2026, 11, 6, 10);
      final disk = MemoryPersistence()
        ..values['healthkit'] = recordedWorkouts(now);
      final store = AppStore(disk, clock: () => now);
      await store.initialize();
      await store.configureFitness([
        {'id': '001', 'title': '起势基础', 'group': '零基础', 'seconds': 600},
      ]);
      await store.setPersonalization(false);
      final bridge = TestBridge();
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'PingFang SC'),
          home: Scaffold(
            body: RepaintBoundary(
              key: captureKey,
              child: FeaturePage(
                route: 'records',
                store: store,
                bridge: bridge,
                open: (_) async {},
                start: () async {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      final sleep = t.widget<Text>(find.byKey(const Key('sleep-average'))).data;
      expect(sleep, '6小时51分');
      await t.scrollUntilVisible(
        find.text('AI 健康评估与建议'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('虚拟记录'), findsNothing);
      await capture(t, 'report-bottom');
      expect(store.days, hasLength(1));
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'PingFang SC'),
          home: RepaintBoundary(
            key: captureKey,
            child: TrainingHistoryPage(store: store),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('最近7天'));
      await t.pumpAndSettle();
      expect(find.text('2 次训练'), findsOneWidget);
      await capture(t, 'training-history');
      await t.tap(find.byType(TrainingRecordTile).first);
      await t.pumpAndSettle();
      expect(find.textContaining('平均动作匹配度'), findsOneWidget);
      await t.tap(find.textContaining('查看全部').first);
      await t.pumpAndSettle();
      expect(find.text('全部有效打分'), findsOneWidget);
      expect(find.textContaining('视频 0.0 秒'), findsOneWidget);
      expect(t.takeException(), isNull);
      await t.pumpWidget(const SizedBox());
      store.dispose();
      await bridge.source.close();
    },
  );
  testWidgets(
    'recommended available analyzed course opens its actual preparation',
    (t) async {
      final media = CourseMediaFixture()..analyzed.add('001');
      media.install();
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      String? opened;
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData(fontFamily: 'PingFang SC'),
          home: Scaffold(
            body: CourseLibrary(
              bridge: CourseBridge(),
              store: store,
              requestedCourseId: '001',
              trainingMode: true,
              openCoursePractice: (id, title) async => opened = id,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(opened, '001');
      expect(media.reference, '001');
      expect(media.calls, contains('setReference'));
      await t.pumpWidget(const SizedBox());
      store.dispose();
    },
  );
  testWidgets('missing recommended course cannot start unrelated training', (
    t,
  ) async {
    final media = CourseMediaFixture()..available = ['002'];
    media.install();
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    var starts = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: ThemeData(fontFamily: 'PingFang SC'),
        home: Scaffold(
          body: CourseLibrary(
            bridge: CourseBridge(),
            store: store,
            requestedCourseId: '001',
            trainingMode: true,
            openCoursePractice: (id, title) async => starts++,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(starts, 0);
    expect(find.text('这节课暂时不可用，请选择其他课程。'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    store.dispose();
  });
}
