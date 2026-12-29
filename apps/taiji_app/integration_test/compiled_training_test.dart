import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'compiled lessons load the same video and matching motion reference',
    (tester) async {
      await app.bootstrap(bridge: AppleBridge());
      await tester.pumpAndSettle();
      final ready = File(
        '${Directory.systemTemp.parent.path}/Library/Application Support/.compiled-qa-ready',
      );
      final loaded = await tester.runAsync(() async {
        for (var i = 0; i < 300; i++) {
          if (await ready.exists()) return true;
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        return false;
      });
      expect(loaded, isTrue, reason: '隔离模拟器测试资料未就绪');
      const media = MethodChannel('taiji/course_media');
      final ids = await media.invokeListMethod<String>('listAvailableBuiltIns');
      expect(ids, ['091', '092', '093', '094', '095', '096', '097']);
      final bridge = AppleBridge();
      for (final id in ids!) {
        final analysis = await media.invokeMapMethod<String, dynamic>(
          'analyzeCourse',
          {'id': id},
        );
        expect(analysis?['frames'], greaterThan(0), reason: id);
        expect(
          await media.invokeMethod<bool>('setReference', {'id': id}),
          isTrue,
          reason: id,
        );
        final prepared = await bridge.prepareCourseVideo(id);
        expect(prepared.status, 'ok', reason: '$id: ${prepared.message}');
      }
      await media.invokeMethod<void>('clearReference');
      final playback = await bridge.playCourse(95);
      expect(playback.status, 'ok', reason: playback.message);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 2)),
      );
      await tester.pump();
      final stopped = await bridge.cancelCourse();
      expect(stopped.status, 'ok');
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
