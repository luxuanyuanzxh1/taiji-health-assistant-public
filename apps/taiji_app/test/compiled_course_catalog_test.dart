import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/features/course_media.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'catalog includes all seven compiled practice lessons with new IDs',
    () async {
      final items = await loadCourseCatalog();
      final compiled = items.where((item) => (item.number ?? 0) >= 91).toList();
      expect(compiled.map((item) => item.id), [
        '091',
        '092',
        '093',
        '094',
        '095',
        '096',
        '097',
      ]);
      expect(compiled.every((item) => item.durationSeconds! > 0), isTrue);
      expect(compiled.every((item) => item.title.contains('连贯练习')), isTrue);
    },
  );
}
