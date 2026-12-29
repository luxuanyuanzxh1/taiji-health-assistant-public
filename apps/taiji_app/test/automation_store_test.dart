import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/domain/training_plan.dart';
import 'package:taiji_app/data/app_store.dart';

import 'app_flow_test.dart' show MemoryPersistence;

void main() {
  const courses = [
    {'id': '001', 'title': '起势', 'seconds': 500},
  ];
  final now = DateTime(2026, 11, 6, 10);
  Map<String, dynamic> row(
    String id,
    int day,
    double score, {
    String course = '001',
    String version = 'v2',
  }) => {
    'id': id,
    'started_at': DateTime(2026, 11, day, 9).toIso8601String(),
    'status': 'finished',
    'active_milliseconds': 600000,
    'course_id': course,
    'template_version': version,
    'score_summary': {
      'average': score,
      'parts': {'上肢': score},
    },
  };
  test('week plan schedules future days and keeps actual course duration', () {
    final plan = WeekPlan.create(now, courses, 3, 10);
    final entries = plan['entries'] as List;
    expect(entries.length, 3);
    expect(
      entries.every(
        (e) => !DateTime.parse(e['date']).isBefore(DateTime(2026, 11, 6)),
      ),
      true,
    );
    expect(entries.first['seconds'], 500);
    expect(
      WeekPlan.create(DateTime(2026, 11, 8), courses, 3, 10)['entries'],
      hasLength(1),
    );
  });
  test('saved plan and adoption survive real persistence and only finished sessions complete a day', () async {
    final disk = MemoryPersistence();
    final s = AppStore(disk, clock: () => now);
    await s.initialize();
    final plan = WeekPlan.create(now, courses, 3, 10);
    expect(await s.saveWeekPlan(plan), true);
    expect(await s.logCourseAdoption('001', 'plan'), true);
    s.dispose();
    final restored = AppStore(disk, clock: () => now);
    addTearDown(restored.dispose);
    await restored.initialize();
    expect(restored.weekPlan?['entries'], hasLength(3));
    expect(restored.courseAdoptions.single['course_id'], '001');
    expect(
      WeekPlan.completed(plan, [row('a', 6, 80), row('a', 6, 80)]),
      hasLength(1),
    );
    expect(
      WeekPlan.completed(plan, [
        {...row('b', 6, 80), 'status': 'paused'},
      ]),
      isEmpty,
    );
  });
  test('comparison matches elapsed days and compares parts within identical course/rule', () {
    final facts = TrainingComparison.build([
      row('old', 30, 90), // October supplied below instead.
      {
        ...row('previous', 1, 80),
        'started_at': DateTime(2026, 10, 30, 9).toIso8601String(),
      },
      row('current', 6, 70),
      row('different', 6, 100, course: '002'),
      row('newrule', 6, 100, version: 'v4'),
      row('sunday', 1, 10),
    ], now);
    expect(facts['current']['count'], 3);
    expect(facts['previous']['count'], 1);
    expect(facts['comparable'], hasLength(1));
    expect(facts['comparable'][0]['parts']['上肢'], -10);
    expect(facts['previous']['through'], '2026-10-30');
  });
  test('cloud comparison never includes private old workouts and empty scores stay absent', () async {
    final disk = MemoryPersistence();
    disk.values['healthkit'] = {
      'sessions': [row('private', 6, 99), row('allowed', 6, 70)],
      'aiRecordIds': ['allowed'],
    };
    final s = AppStore(disk, clock: () => now);
    addTearDown(s.dispose);
    await s.initialize();
    expect(s.comparisonFacts()['current']['count'], 2);
    expect(s.comparisonFacts(authorizedOnly: true)['current']['count'], 1);
    expect(TrainingComparison.build([], now)['current']['matching'], isNull);
    expect(
      s.comparisonFacts(authorizedOnly: true).toString(),
      isNot(contains('99')),
    );
  });
}
