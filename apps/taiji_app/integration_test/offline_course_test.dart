import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taiji_app/main.dart' as app;
import 'package:taiji_app/data/apple_bridge.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'offline course verifies missing, partial, corrupt and valid files',
    (tester) async {
      final bridge = AppleBridge();
      await app.bootstrap(bridge: bridge);
      await tester.pumpAndSettle();
      final dir = Directory(
        '${Directory.systemTemp.parent.path}/Library/Application Support/LocalCourses',
      );
      expect(await dir.exists(), true);
      final file = File('${dir.path}/003.mp4');
      expect(await file.exists(), false);
      expect((await bridge.playCourse(3)).status, 'unavailable');
      await file.writeAsBytes([1, 2, 3]);
      expect((await bridge.playCourse(3)).status, 'unavailable');
      final incomplete = await file.open(mode: FileMode.write);
      await incomplete.truncate(2174329);
      await incomplete.close();
      expect((await bridge.playCourse(3)).status, 'unavailable');
      final incoming = File('${dir.path}/incoming.mp4');
      final received = await tester.runAsync(() async {
        for (var i = 0; i < 100; i++) {
          if (await incoming.exists()) return true;
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        return false;
      });
      expect(received, true);
      await file.delete();
      await incoming.rename(file.path);
      final complete = await bridge.playCourse(3);
      expect(complete.status, 'ok', reason: complete.message);
      await binding.takeScreenshot('offline_play_1');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(seconds: 5)),
      );
      await binding.takeScreenshot('offline_play_2');
    },
  );
}
