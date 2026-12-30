import 'package:taiji_app/domain/fitness_knowledge.dart';
import 'package:taiji_app/domain/health.dart';

// Explicit test input. Loading a course must never supply a workout.
Map<String, dynamic> recordedWorkouts(DateTime now) {
  Map<String, dynamic> workout(
    String id,
    int ago,
    String course,
    String title,
  ) {
    final start = now.subtract(Duration(days: ago));
    final scores = ScoreHistory();
    scores.add({
      'segment_id': id,
      'match_time': 0.0,
      'match_video_time': 0.0,
      'matchScore': 82,
      'matchParts': {'上肢': 82},
    }, start);
    return {
      'id': id,
      'status': 'finished',
      'data_mode': 'healthkit',
      'started_at': start.toUtc().toIso8601String(),
      'course_id': course,
      'course_title': title,
      'active_milliseconds': 300000,
      'score_samples': scores.samples,
      'score_summary': scores.summary,
    };
  }

  final day = HealthDay(
    date: now,
    sleepMinutes: 411,
    source: 'watch',
    zone: 'UTC',
  );
  return {
    'sessions': [
      workout('saved-1', 1, '001', '起势基础'),
      workout('saved-2', 5, '002', '放松练习'),
      workout('saved-3', 9, '001', '起势基础'),
    ],
    'days': [day.toJson()],
    'aiRecordIds': ['saved-1', 'saved-2', 'saved-3'],
    'personalizationEnabled': true,
  };
}
