import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/domain/fitness_knowledge.dart';
import 'package:taiji_app/domain/health.dart';

import 'fixtures/recorded_workouts.dart';

void main() {
  final now = DateTime(2026, 11, 6, 10);
  test('queries refer only to supplied workouts', () {
    final knowledge = FitnessKnowledge(recordedWorkouts(now), now);
    expect(knowledge.lookup('上次训练的分数').records, hasLength(1));
    expect(knowledge.lookup('2099-01-01的训练').records, isEmpty);
    expect(
      knowledge.lookup('起势基础的记录').records.every((r) => r['course_id'] == '001'),
      true,
    );
  });
  test(
    'score samples deduplicate observation IDs but retain equal new scores',
    () {
      final scores = ScoreHistory();
      scores.add({
        'segment_id': 'a',
        'match_time': 1.0,
        'match_video_time': 2.0,
        'matchScore': 80,
        'matchParts': {'肩': 75},
      }, now);
      scores.add({'segment_id': 'a', 'match_time': 1.0, 'matchScore': 80}, now);
      scores.add({'segment_id': 'a', 'match_time': 1.5, 'matchScore': 80}, now);
      scores.add({
        'segment_id': 'a',
        'match_time': 2.0,
        'matchScore': 100,
      }, now);
      expect(scores.samples.length, 3);
      expect(scores.summary['average'], closeTo(86.666, .001));
      expect(scores.summary['minimum'], 80);
      expect(scores.samples.first['parts'], {'肩': 75});
      final restored = ScoreHistory.fromJson(scores.samples);
      restored.add({
        'segment_id': 'a',
        'match_time': 2.0,
        'matchScore': 100,
      }, now);
      expect(restored.samples.length, 3);
    },
  );
  test(
    'date scope and course scope intersect and missing records stay missing',
    () {
      final data = recordedWorkouts(now);
      final k = FitnessKnowledge(data, now);
      expect(
        k
            .lookup('昨天练了什么')
            .records
            .every(
              (r) =>
                  DateTime.parse(r['started_at'] as String).toLocal().day == 5,
            ),
        true,
      );
      expect(k.lookup('2026-11-06的起势基础记录').records, isEmpty);
      expect(k.lookup('推荐今天练什么').wantsRecommendation, true);
      expect(k.lookup('你好').wantsRecords, false);
      expect(k.lookup('上次放松多少分').records.single['course_id'], '002');
      final overflow = FitnessKnowledge({
        'sessions': [
          {
            'id': 'overflow',
            'status': 'finished',
            'started_at': '2026-03-02T07:00:00+08:00',
          },
        ],
      }, now);
      expect(overflow.lookup('2026-02-30的训练记录').records, isEmpty);
    },
  );
  test(
    'memory correction, forgetting and suppression survive serialization',
    () {
      final profile = PersonalMemory.empty();
      expect(
        profile.apply(
          [
            {'key': 'duration', 'text': '喜欢十分钟练习'},
          ],
          source: 'chat:1',
          at: now,
        ),
        true,
      );
      profile.apply(
        [
          {'key': 'duration', 'text': '更喜欢五分钟'},
        ],
        source: 'user',
        at: now,
      );
      expect(profile.markdown, contains('更喜欢五分钟'));
      expect(profile.markdown, isNot(contains('喜欢十分钟练习')));
      profile.forget('duration');
      final restored = PersonalMemory.fromJson(
        jsonDecode(jsonEncode(profile.toJson())),
      );
      restored.apply(
        [
          {'key': 'duration', 'text': '喜欢十分钟练习'},
        ],
        source: 'chat:1',
        at: now,
      );
      expect(restored.entries, isEmpty);
      expect(restored.markdown, contains('我的AI档案'));
    },
  );
  test('unknown courses and previous week never return unrelated history', () {
    final k = FitnessKnowledge(recordedWorkouts(now), now);
    expect(k.lookup('上次八段锦训练的分数').records, isEmpty);
    final lastWeek = k.lookup('上周训练记录').records;
    expect(lastWeek, isNotEmpty);
    expect(
      lastWeek.every((r) {
        final day = DateTime.parse(r['started_at'] as String).toLocal();
        return !day.isBefore(DateTime(2026, 10, 26)) &&
            day.isBefore(DateTime(2026, 11, 2));
      }),
      true,
    );
  });
  test('missing exercise is not a measurement of zero', () {
    final day = HealthDay(
      date: now,
      sleepMinutes: 411,
      source: 'watch',
      zone: 'UTC',
    );
    final facts = FitnessKnowledge.periodSummary([day], [], now, now);
    expect(facts['exercise_total_minutes'], isNull);
    expect(facts['sleep_average_minutes'], 411);
    expect(facts['training_count'], 0);
  });
  test('forgetting blocks a retired source with a different model key', () {
    final memory = PersonalMemory.empty();
    memory.apply(
      [
        {'key': 'duration', 'text': '喜欢十分钟练习'},
      ],
      source: 'chat:1',
      at: now,
    );
    memory.forget('duration');
    final restored = PersonalMemory.fromJson(memory.toJson());
    restored.apply(
      [
        {'key': 'preferred_duration', 'text': '喜欢十分钟练习'},
      ],
      source: 'chat:1',
      at: now,
    );
    expect(restored.entries, isEmpty);
  });
}
