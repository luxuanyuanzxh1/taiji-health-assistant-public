import 'course_media_fixture.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/app_store.dart';

import 'app_flow_test.dart' show MemoryPersistence;

import 'package:taiji_app/features/course_library.dart';

class CourseBridge extends AppleBridge {
  int? selected;
  int calls = 0;
  bool cancelled = false;
  Completer<BridgeReply>? gate, cancelGate;
  @override
  Future<BridgeReply> playCourse(int number) async {
    selected = number;
    calls++;
    if (gate != null) return gate!.future;
    return const BridgeReply('ok', '已打开本机视频');
  }

  @override
  Future<BridgeReply> cancelCourse() async {
    cancelled = true;
    if (cancelGate != null) return cancelGate!.future;
    return const BridgeReply('ok', '');
  }
}

void main() {
  setUp(() => CourseMediaFixture().install());
  setUp(() => rootBundle.evict('assets/videos/catalog.json'));
  testWidgets('search selects the matching supplied local video', (
    tester,
  ) async {
    final bridge = CourseBridge();
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CourseLibrary(bridge: bridge, store: store),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course-1')), findsOneWidget);
    await tester.enterText(find.byType(TextField), '01');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course-1')), findsOneWidget);
    await tester.enterText(find.byType(TextField), '云手');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course-59')), findsOneWidget);
    expect(find.text('陈氏第十一式·云手'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '陈氏太极炼神十三势第十一式云手');
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('course-59')), findsOneWidget);
    await tester.tap(find.byKey(const Key('course-59')));
    await tester.pumpAndSettle();
    expect(find.text('课程详情'), findsOneWidget);
    expect(bridge.selected, isNull);
    await tester.tap(find.byKey(const Key('detail-play')));
    await tester.pumpAndSettle();
    expect(bridge.selected, 59);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '没有这个课程');
    await tester.pumpAndSettle();
    expect(find.text('没有找到课程'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    bridge.gate = Completer<BridgeReply>();
    await tester.tap(find.byKey(const Key('course-1')));
    await tester.pumpAndSettle();
    expect(bridge.calls, 1);
    await tester.tap(find.byKey(const Key('detail-play')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('detail-play')));
    expect(bridge.calls, 2);
    await tester.pumpWidget(const SizedBox());
    expect(bridge.cancelled, isTrue);
    bridge.gate!.complete(const BridgeReply('cancelled', '已取消'));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'course details, practice list and favorites survive a restart independently',
    (tester) async {
      final disk = MemoryPersistence();
      final bridge = CourseBridge();
      Future<void> openLibrary() async {
        final store = AppStore(disk);
        await store.initialize();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CourseLibrary(store: store, bridge: bridge),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await openLibrary();
      await tester.tap(find.text('我的跟练'));
      await tester.pumpAndSettle();
      expect(find.textContaining('在课程详情中'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '云手');
      await tester.pumpAndSettle();
      await tester.tap(find.text('陈氏第十一式·云手'));
      await tester.pumpAndSettle();
      expect(find.text('课程详情'), findsOneWidget);
      expect(bridge.calls, 0);
      await tester.tap(find.byKey(const Key('detail-play')));
      expect(bridge.selected, 59);
      await tester.tap(find.byKey(const Key('detail-favorite')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('detail-practice')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await openLibrary();
      await tester.tap(find.text('我的跟练'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-59')), findsOneWidget);
      await tester.tap(find.text('陈氏第十一式·云手'));
      await tester.pumpAndSettle();
      expect(find.text('已收藏'), findsOneWidget);
      disk.fail = true;
      await tester.tap(find.byKey(const Key('detail-favorite')));
      await tester.pumpAndSettle();
      expect(find.text('已收藏'), findsOneWidget);
      expect(find.textContaining('本地保存失败'), findsOneWidget);
      disk.fail = false;
      await tester.tap(find.byKey(const Key('detail-favorite')));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('还没有收藏的课程'), findsOneWidget);
      await tester.tap(find.text('我添加的'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-59')), findsOneWidget);
      await tester.tap(find.text('陈氏第十一式·云手'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('从我的跟练移除'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('还没有添加课程'), findsOneWidget);
    },
  );

  testWidgets(
    'assigned course groups retain searchable original course titles',
    (tester) async {
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CourseLibrary(bridge: CourseBridge(), store: store),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('分类'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('陈式基础').first);
      await tester.pumpAndSettle();
      expect(find.text('陈式基础'), findsWidgets);
      expect(find.byKey(const Key('course-1')), findsNothing);
      await tester.enterText(find.byType(TextField), '云手');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('course-59')), findsOneWidget);
    },
  );
  testWidgets(
    'an outstanding player request is cancelled before switching to camera preparation',
    (tester) async {
      CourseMediaFixture()
        ..analyzed.add('001')
        ..install();
      final bridge = CourseBridge();
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      var prepare = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CourseLibrary(
              bridge: bridge,
              store: store,
              trainingMode: true,
              openCoursePractice: (_, _) async {
                prepare++;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('course-detail-1')));
      await tester.pumpAndSettle();
      bridge.gate = Completer<BridgeReply>();
      bridge.cancelGate = Completer<BridgeReply>();
      await tester.tap(find.byKey(const Key('detail-play')));
      await tester.tap(find.byKey(const Key('course-start')));
      await tester.tap(find.byKey(const Key('course-start')));
      expect(bridge.cancelled, isTrue);
      expect(prepare, 0);
      bridge.cancelGate!.complete(const BridgeReply('ok', '已取消'));
      bridge.gate!.complete(const BridgeReply('cancelled', '已取消'));
      await tester.pumpAndSettle();
      expect(prepare, 1);
      expect(tester.takeException(), isNull);
    },
  );
}
