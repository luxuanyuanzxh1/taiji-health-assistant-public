import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // This suite requires a simulator preloaded with the user's local course 015.
  if (!const bool.fromEnvironment('RUN_LOCAL_COURSE_QA')) return;
  const media = MethodChannel('taiji/course_media');

  testWidgets(
    'installed video analysis and personal library use native storage',
    (tester) async {
      final available = await media.invokeListMethod<String>(
        'listAvailableBuiltIns',
      );
      expect(available, contains('015'));
      const local = {'id': '015'};
      final analysis = await media.invokeMapMethod<String, dynamic>(
        'analyzeCourse',
        local,
      );
      expect(analysis?['id'], '015');
      expect(analysis?['frames'], greaterThan(2));
      expect(
        await media.invokeListMethod<String>('listAnalyzed'),
        contains('015'),
      );
      expect(await media.invokeMethod<bool>('setReference', local), isTrue);
      await media.invokeMethod<void>('clearReference');

      final added = await media.invokeMapMethod<String, dynamic>('addLink', {
        'url': 'https://example.invalid/course-check',
      });
      final key = {'id': added!['id'] as String};
      Future<Map?> saved() async {
        final rows = await media.invokeListMethod<dynamic>('listUserCourses');
        return rows!
            .whereType<Map>()
            .where((row) => row['id'] == key['id'])
            .firstOrNull;
      }

      try {
        expect((await saved())?['kind'], 'link');
        await media.invokeMethod<void>('setUserFavorite', {
          ...key,
          'favorite': true,
        });
        expect((await saved())?['favorite'], isTrue);
        expect(await media.invokeMethod<bool>('setReference', key), isFalse);
        await expectLater(
          media.invokeMethod<dynamic>('analyzeCourse', key),
          throwsA(isA<PlatformException>()),
        );
        await expectLater(
          media.invokeMethod<dynamic>('captureVideo'),
          throwsA(isA<PlatformException>()),
        );
      } finally {
        await media.invokeMethod<void>('removeUserCourse', key);
      }
      expect(await saved(), isNull);
    },
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
