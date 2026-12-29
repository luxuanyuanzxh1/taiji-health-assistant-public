// Use a dedicated test installation with a copy of course 002, not personal App data.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/domain/domain.dart';
import 'package:taiji_app/features/pages.dart';
import 'package:taiji_app/features/course_media.dart';

import '../test/app_flow_test.dart' show MemoryPersistence;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('real iPhone camera, local video and training controls', (
    t,
  ) async {
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    store.practiceCourseId = '002';
    store.practiceCourseTitle = '先导课';
    const media = CourseMedia();
    expect(
      await media.availableBuiltIns(),
      contains('002'),
      reason: 'The real local course must be present before testing camera UI.',
    );
    if (!(await media.analyzedIds()).contains('002')) {
      final analysis = await media.analyze('002');
      expect(analysis['frames'], greaterThan(0), reason: '$analysis');
      expect(await media.analyzedIds(), contains('002'));
    }
    final bridge = AppleBridge();
    final frames = bridge.cameraEvents.listen(store.cameraEvent);
    String route = 'prepare';
    late StateSetter rebuild;
    await t.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, set) {
            rebuild = set;
            return Scaffold(
              body: ListenableBuilder(
                listenable: store,
                builder: (_, _) => FeaturePage(
                  key: ValueKey(route),
                  route: route,
                  store: store,
                  bridge: bridge,
                  open: (next) async => rebuild(() => route = next),
                  start: () async {
                    if (await store.beginTraining(camera: bridge)) {
                      rebuild(() => route = 'practice');
                    }
                  },
                ),
              ),
            );
          },
        ),
      ),
    );
    Future<Map> status() async {
      final reply = await AppleBridge.channel.invokeMapMethod<String, dynamic>(
        'videoTextures',
      );
      return reply!['data'] as Map;
    }

    Future<void> waitFor(bool Function() condition) async {
      final end = DateTime.now().add(const Duration(seconds: 15));
      while (!condition() && DateTime.now().isBefore(end)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        await t.pump();
      }
      expect(condition(), isTrue);
    }

    try {
      await Future<void>.delayed(const Duration(seconds: 3));
      await t.pump();
      final preview = await status();
      expect(
        preview['camera_running'],
        true,
        reason:
            'Preview status: $preview; lifecycle: ${WidgetsBinding.instance.lifecycleState}; UI: ${t.widgetList<Text>(find.byType(Text)).map((w) => w.data).join(" | ")}',
      );
      expect(preview['camera_ready'], true);
      expect(preview['course_ready'], true);
      expect(preview['course_playing'], false);
      expect(find.byKey(const Key('training-course-video')), findsOneWidget);
      expect(
        t.getRect(find.byKey(const Key('start-training'))).bottom,
        lessThanOrEqualTo(t.view.physicalSize.height / t.view.devicePixelRatio),
      );
      await t.tap(find.byKey(const Key('start-training')));
      await waitFor(() => store.active?.status == TrainingStatus.running);
      await Future<void>.delayed(const Duration(seconds: 2));
      await t.pump();
      final playing = await status();
      expect(playing['camera_running'], true);
      expect(playing['course_playing'], true);
      expect(playing['course_seconds'], greaterThan(.5));
      await bridge.cancelCourse();
      await Future<void>.delayed(const Duration(seconds: 1));
      final afterLibraryClose = await status();
      expect(afterLibraryClose['course_playing'], true);
      expect(afterLibraryClose['course_seconds'], greaterThan(playing['course_seconds']));
      await t.tap(find.byKey(const Key('pause-resume')));
      await waitFor(() => store.active?.status == TrainingStatus.paused);
      var paused = await status();
      final stopDeadline = DateTime.now().add(const Duration(seconds: 3));
      while (paused['camera_running'] == true &&
          DateTime.now().isBefore(stopDeadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await t.pump();
        paused = await status();
      }
      expect(paused['camera_running'], false);
      expect(paused['course_playing'], false);
      await Future<void>.delayed(const Duration(milliseconds: 600));
      expect(
        ((await status())['course_seconds'] as num).toDouble(),
        closeTo((paused['course_seconds'] as num).toDouble(), .15),
      );
      await t.tap(find.byKey(const Key('pause-resume')));
      await waitFor(() => store.active?.status == TrainingStatus.running);
      expect((await status())['course_playing'], true);
      await t.tap(find.byKey(const Key('finish-training')));
      await waitFor(() => route == 'result');
      final finished = await status();
      expect(finished['camera_running'], false);
      expect(finished['course_playing'], false);
      expect(store.active, isNull);
      expect(
        store.sessions.where((s) => s['status'] == 'finished'),
        hasLength(1),
      );
    } finally {
      await bridge.stopCamera();
      await frames.cancel();
      await t.pumpWidget(const SizedBox());
    }
  });
}
