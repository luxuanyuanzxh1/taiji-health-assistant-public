import '../domain/health.dart';

/// Enabled explicitly for a presentation build. No runtime switch or saved preference.
const reportPreviewEnabled = bool.fromEnvironment('TAIJI_PRESENTATION');

/// Display-only, never passed to persistence, health sync, or the state engine.
List<HealthDay> previewDays(DateTime today) => [
  for (var ago = 0; ago < 7; ago++)
    HealthDay(
      date: today.subtract(Duration(days: ago)),
      source: 'report.preview',
      zone: 'UTC',
      mode: DataMode.demo,
      sleepMinutes: 420.0 + 10 * ago,
      exerciseMinutes: 20.0 + 5 * (ago % 3),
    ),
];
