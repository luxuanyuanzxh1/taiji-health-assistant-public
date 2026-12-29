import 'course_media_fixture.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/app_store.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;
import 'astra_round2_training_test.dart' show SegmentCamera;

class _NavigationBridge extends TestBridge {
  final requestedCourses = <int>[];

  @override
  Future<BridgeReply> playCourse(int number) async {
    requestedCourses.add(number);
    return const BridgeReply('unavailable', '本节课程尚未导入');
  }
}

void main() {
  setUp(() {
    rootBundle.evict('assets/videos/catalog.json');
    CourseMediaFixture().install();
  });
  testWidgets(
    'teaching course opens camera and landing keeps only the two modes',
    (tester) async {
      final media = CourseMediaFixture()
        ..analyzed.add('059')
        ..install();
      final disk = MemoryPersistence();
      await disk.save('settings', {'firstRun': false});
      final store = AppStore(disk);
      await store.initialize();
      final bridge = SegmentCamera();
      await tester.pumpWidget(TaijiApp(store: store, bridge: bridge));
      await tester.pumpAndSettle();
      await tester.tap(find.text('开始太极'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '云手');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('course-detail-59')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('course-camera')));
      await tester.tap(find.byKey(const Key('course-camera')));
      await tester.pumpAndSettle();
      expect(media.reference, '059');
      expect(bridge.sessionId, 'preview');
      expect(store.practiceCourseId, '059');
      expect(find.byKey(const Key('training-course-video')), findsOneWidget);
      expect(find.byKey(const Key('start-training')), findsOneWidget);
      await tester.tap(find.byKey(const Key('training-back')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('返回').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tab-today')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tab-practice')));
      await tester.pumpAndSettle();
      expect(find.text('起势动作识别'), findsNothing);
      expect(find.text('教学模式'), findsOneWidget);
      expect(find.text('开始跟练'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await bridge.source.close();
    },
  );
  testWidgets('home to course details, offline failure and preparation', (
    tester,
  ) async {
    final media = CourseMediaFixture()
      ..analyzed.add('059')
      ..install();
    final disk = MemoryPersistence();
    await disk.save('settings', {'firstRun': false});
    final store = AppStore(disk);
    await store.initialize();
    final bridge = _NavigationBridge();
    await tester.pumpWidget(TaijiApp(store: store, bridge: bridge));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开始太极'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '云手');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('course-detail-59')));
    await tester.pumpAndSettle();
    expect(bridge.requestedCourses, isEmpty);
    await tester.tap(find.byKey(const Key('detail-play')));
    await tester.pumpAndSettle();
    expect(bridge.requestedCourses, [59]);
    expect(find.text('本节课程尚未导入'), findsOneWidget);
    await tester.tap(find.byTooltip('返回').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab-today')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab-practice')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('practice-prepare')));
    await tester.tap(find.byKey(const Key('practice-prepare')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '云手');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('course-detail-59')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('course-start')));
    await tester.pumpAndSettle();
    expect(media.reference, '059');
    expect(find.text('训练准备'), findsWidgets);
    expect(store.active, isNull);
    await tester.tap(find.byKey(const Key('training-back')));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
    await bridge.source.close();
  });
}
