import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/features/course_library.dart';
import 'package:taiji_app/features/course_media.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'course_library_test.dart' show CourseBridge;
import 'course_media_fixture.dart';
import 'camera_session_test.dart' show CameraReceipt;

Future<void> library(
  WidgetTester t, {
  Future<void> Function(String, String)? start,
  AppStore? readyStore,
  Future<void> Function()? ordinary,
  bool trainingMode = false,
}) async {
  final store = readyStore ?? AppStore(MemoryPersistence());
  if (readyStore == null) await store.initialize();
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: CourseLibrary(
          bridge: CourseBridge(),
          store: store,
          openCoursePractice: start,
          openPractice: ordinary,
          trainingMode: trainingMode,
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> press(WidgetTester t, Finder control) async {
  await t.ensureVisible(control.first);
  await t.tap(control.first);
  await t.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => rootBundle.evict('assets/videos/catalog.json'));
  testWidgets('four compiled training videos are shown when installed', (
    t,
  ) async {
    final media = CourseMediaFixture()
      ..available = ['091', '092', '093', '094'];
    media.install();
    await library(t);
    for (final number in [91, 92, 93]) {
      expect(find.byKey(Key('course-detail-$number')), findsOneWidget);
    }
    expect(find.byKey(const Key('course-detail-8')), findsNothing);
    await t.tap(find.byKey(const Key('course-detail-91')));
    await t.pumpAndSettle();
    expect(find.text('连贯跟练 · 专项练习'), findsOneWidget);
  });
  test(
    'every bundled catalog ID has a real cover, duration and fixed group',
    () async {
      final catalog = await loadCourseCatalog();
      final assets = (await AssetManifest.loadFromAssetBundle(rootBundle))
          .listAssets()
          .toSet();
      final originals = catalog
          .where((course) => course.number! <= 90)
          .toList();
      expect(originals.map((e) => e.id).toSet().length, 83);
      const retired = {'003', '085', '086', '087', '088', '089', '090'};
      expect(catalog.any((course) => retired.contains(course.id)), isFalse);
      expect(
        assets.where((name) => name.startsWith('assets/course_covers/')),
        hasLength(90),
      );

      expect(
        [
          for (final group in courseGroups)
            originals.where((e) => e.group == group).length,
        ],
        [19, 23, 21, 20],
      );
      for (final c in catalog) {
        expect(assets, contains('assets/course_covers/${c.id}.jpg'));
        expect(c.durationSeconds, greaterThan(0));
      }
    },
  );
  testWidgets(
    'only installed courses are listed while other titles are bundled',
    (t) async {
      final media = CourseMediaFixture()..available = ['059'];
      media.install();
      await library(t);
      expect(find.byKey(const Key('course-detail-59')), findsOneWidget);
      expect(find.byKey(const Key('course-detail-1')), findsNothing);
      await t.pumpWidget(const SizedBox());
      media.available = [];
      await library(t);
      expect(find.text('尚未导入内置课程'), findsOneWidget);
      expect(find.byKey(const Key('course-detail-59')), findsNothing);
    },
  );

  testWidgets(
    'personal video import, cancel, favorite, management and source link',
    (t) async {
      final media = CourseMediaFixture()..install();
      await library(t);
      await press(t, find.text('我的跟练'));
      await press(t, find.text('拍摄视频'));
      expect(media.user, isEmpty);
      media.picked = {'id': 'mine-1', 'title': '本机选择的视频', 'kind': 'file'};
      await press(t, find.text('导入视频'));
      expect(find.byKey(const Key('course-detail-mine-1')), findsOneWidget);
      await press(t, find.text('导入视频'));
      expect(media.user, hasLength(1));
      expect(find.text('已在我的跟练中'), findsOneWidget);
      await press(t, find.byKey(const Key('course-detail-mine-1')));
      await press(t, find.byKey(const Key('detail-favorite')));
      expect(media.user.single['favorite'], isTrue);
      await t.pageBack();
      await t.pumpAndSettle();
      await press(t, find.text('粘贴链接'));
      await t.enterText(find.byType(TextField), 'not a web link');
      await t.pumpAndSettle();
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, '保存链接'))
            .onPressed,
        isNull,
      );
      await t.enterText(
        find.byType(TextField),
        'https://example.invalid/course',
      );
      await t.pumpAndSettle();
      await press(t, find.text('保存链接'));
      expect(media.user, hasLength(2));
      await press(t, find.text('管理'));
      await press(t, find.byTooltip('管理链接课程'));
      await press(t, find.text('移出我的跟练'));
      await press(t, find.widgetWithText(TextButton, '移出'));
      expect(media.user.map((r) => r['id']), ['mine-1']);
      expect(find.byKey(const Key('course-detail-url-lesson')), findsNothing);
    },
  );

  testWidgets(
    'analysis creates a real index entry before this course can open practice',
    (t) async {
      final media = CourseMediaFixture()..install();
      String? opened;
      await library(t, trainingMode: true, start: (id, _) async => opened = id);
      await t.enterText(find.byType(TextField), '云手');
      await t.pumpAndSettle();
      await press(t, find.byKey(const Key('course-detail-59')));
      await press(t, find.byKey(const Key('course-start')));
      expect(find.textContaining('已提取 5 帧'), findsOneWidget);
      expect(opened, '059');
      expect(media.reference, '059');
      await t.pageBack();
      await t.pumpAndSettle();
      await press(t, find.text('我的跟练'));
      await press(t, find.text('已分析'));
      expect(find.byKey(const Key('course-detail-59')), findsOneWidget);
    },
  );
  testWidgets('selecting a course ends and saves the prior paused training', (
    t,
  ) async {
    final media = CourseMediaFixture()
      ..analyzed.add('059')
      ..install();
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    await store.selectPlan('qishi-1');
    expect(await store.beginTraining(camera: CameraReceipt()), true);
    expect(await store.pauseTraining(), true);
    int ordinary = 0, selected = 0;
    await library(
      t,
      readyStore: store,
      trainingMode: true,
      ordinary: () async {
        ordinary++;
      },
      start: (_, _) async {
        selected++;
      },
    );
    await t.enterText(find.byType(TextField), '云手');
    await t.pumpAndSettle();
    await press(t, find.byKey(const Key('course-detail-59')));
    final previous = store.active!.id;
    await press(t, find.byKey(const Key('course-start')));
    expect(store.active, isNull);
    expect(
      store.sessions.any(
        (row) => row['id'] == previous && row['status'] == 'finished',
      ),
      isTrue,
    );
    expect(selected, 1);
    expect(ordinary, 0);
    expect(media.calls, contains('setReference'));
  });
  testWidgets(
    'an unavailable or cancelled analysis stays out of the completed filter, then can be retried',
    (t) async {
      final media = CourseMediaFixture()
        ..install()
        ..analysisError = '视频里没有可用动作';
      await library(t, trainingMode: true, start: (_, _) async {});
      await t.enterText(find.byType(TextField), '云手');
      await t.pumpAndSettle();
      await press(t, find.byKey(const Key('course-detail-59')));
      await press(t, find.byKey(const Key('course-start')));
      expect(find.text('视频里没有可用动作'), findsOneWidget);
      expect(media.analyzed, isEmpty);
      media.analysisError = null;
      media.analysisGate = Completer<void>();
      await t.tap(find.byKey(const Key('course-start')));
      await t.pump();
      expect(find.text('正在准备课程…'), findsOneWidget);
      await t.pageBack();
      await t.pumpAndSettle();
      expect(media.analyzed, isEmpty);
      media.analysisGate = null;
      await press(t, find.byKey(const Key('course-detail-59')));
      await press(t, find.byKey(const Key('course-start')));
      expect(media.analyzed, {'059'});
    },
  );
  testWidgets(
    'all four category shortcuts filter their real local courses and plus opens add actions',
    (t) async {
      final catalog = await loadCourseCatalog();
      final media = CourseMediaFixture()
        ..available = [
          for (final group in courseGroups)
            catalog.firstWhere((c) => c.group == group).id,
        ]
        ..install();
      await library(t);
      for (final name in courseGroups) {
        await press(t, find.byKey(ValueKey('course-shortcut-$name')));
        final course = catalog.firstWhere((c) => c.group == name);
        expect(
          find.byKey(ValueKey('course-detail-${course.number}')),
          findsOneWidget,
        );
        for (final other in catalog.where(
          (c) => media.available.contains(c.id) && c.group != name,
        )) {
          expect(
            find.byKey(ValueKey('course-detail-${other.number}')),
            findsNothing,
          );
        }
        await press(t, find.text('推荐课程'));
      }
      expect(find.byKey(const Key('add-course')), findsOneWidget);
      await press(t, find.byKey(const Key('add-course')));
      for (final label in ['粘贴链接', '导入视频', '拍摄视频']) {
        expect(find.text(label), findsOneWidget);
      }
    },
  );
}
