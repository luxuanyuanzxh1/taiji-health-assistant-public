import 'package:taiji_app/domain/health.dart';

class DemoData {
  static const source = 'demo.appleWatch';
  static const zone = 'Asia/Shanghai';
  static List<HealthDay> generate({required DateTime asOf}) {
    final today = civilDate(asOf);
    return List.unmodifiable([
      for (var ago = 0; ago < 45; ago++)
        HealthDay(
          id: 'demo-${today.subtract(Duration(days: ago)).toIso8601String().substring(0, 10)}',
          date: today.subtract(Duration(days: ago)),
          sleepMinutes: 450 + (ago % 5) * 15.0,
          sleepMidpointMinutes: 240 + (ago % 7 - 3) * 10.0,
          exerciseMinutes: ago >= 1 && ago <= 3 ? 45 : 25 + (ago % 5) * 5.0,
          source: source,
          zone: zone,
          mode: DataMode.demo,
        ),
    ]);
  }
}
