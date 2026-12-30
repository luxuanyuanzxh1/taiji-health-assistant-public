import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/record_history.dart';
import 'package:taiji_app/domain/health.dart';
import 'package:taiji_app/domain/assistant_service.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'course_training_store_test.dart' show ReferenceCamera;
import 'fixtures/recorded_workouts.dart';

final _now = DateTime(2026, 11, 6, 10);
const _courses = [
  {'id': '001', 'title': '起势基础', 'group': '零基础', 'seconds': 600},
];
const _seedId = 'training-2026-11-05-1';

Map<String, dynamic> _mixed() {
  final measured = recordedWorkouts(_now);
  final oldDay = HealthDay(
    date: _now.subtract(const Duration(days: 1)),
    sleepMinutes: 501,
    exerciseMinutes: 63,
    source: 'App记录',
    zone: 'Asia/Shanghai',
  );
  return {
    ...measured,
    'fitnessImportVersion': 1,
    'fitnessEnabled': true,
    'personalizationEnabled': false,
    'days': [
      {
        ...(measured['days'] as List).single as Map,
        'sleep_midpoint_minutes': 330,
        'exercise_minutes': 45,
        'steps': 6000,
        'workout_minutes': 12,
        'field_sources': {
          'sleep_minutes': 'watch',
          'sleep_midpoint_minutes': 'App记录',
          'exercise_minutes': 'App记录',
          'steps': 'App记录',
          'workout_minutes': 'App记录',
        },
      },
      oldDay.toJson(),
    ],
    'sessions': [
      ...measured['sessions'],
      {
        'id': _seedId,
        'status': 'finished',
        'data_mode': 'healthkit',
        'template_id': 'course-reference',
        'template_version': 'course-pose-v2',
        'started_at': _now.toUtc().toIso8601String(),
        'course_title': 'old sample',
        'active_milliseconds': 480000,
      },
    ],
    'snapshots': [
      {'source': 'App记录', 'state': 'kun', 'as_of': '2026-11-05T10:00:00Z'},
      {'source': 'watch', 'state': 'qian', 'as_of': '2026-11-01T10:00:00Z'},
    ],
    'aiRecordIds': [_seedId, 'saved-1'],
    'aiDayIds': [oldDay.id],
    'reportQueue': [_seedId, 'saved-1'],
    'lastFinishedSession': _seedId,
    'chat': [
      {
        'role': 'assistant',
        'text': 'retained',
        'record_ids': [_seedId, 'saved-1'],
      },
    ],
    'memoryReportRevision': jsonEncode({
      'training:$_seedId': 'old revision',
      'training:saved-1': 'retained revision',
    }),
    'fitnessReports': {
      'training:$_seedId': {'text': 'old sample'},
      'training:saved-1': {'text': 'saved workout'},
      'health:2026-11-01:2026-11-06': {'text': 'old sample'},
      'week-review:2026-11-02:2026-11-06': {'text': 'old sample'},
    },
  };
}

Future<AppStore> _open(MemoryPersistence disk) async {
  final store = AppStore(disk, clock: () => _now);
  addTearDown(store.dispose);
  await store.initialize();
  expect(store.loadFailed, isFalse);
  return store;
}

void main() {
  test(
    'blank install, local courses, onboarding and restart never seed records',
    () async {
      final disk = MemoryPersistence();
      final store = await _open(disk);
      expect(await store.configureFitness([]), isFalse);
      expect(await store.configureFitness(_courses), isTrue);
      expect(await store.configureFitness(_courses), isTrue);
      expect(disk.values, isEmpty);
      expect(await store.chooseMode(DataMode.healthkit), isTrue);
      expect(disk.values['healthkit'], isEmpty);
      final again = await _open(disk);
      expect(await again.configureFitness(_courses), isTrue);
      expect(again.sessions, isEmpty);
      expect(again.reportDays, isEmpty);
      expect(again.snapshots, isEmpty);
      expect(again.snapshot.state, isNull);
      expect(again.fitnessKnowledge.lookup('上次训练').records, isEmpty);
      expect(again.personalizationEnabled, isFalse);
      expect(again.recommendedCourse()?['id'], '001');
      expect(disk.values['healthkit'], isEmpty);
    },
  );

  test('legacy samples, mixed fields and derived reports are excluded without writing', () async {
    final disk = MemoryPersistence()..values['healthkit'] = _mixed();
    final original = await disk.load('healthkit');
    final store = await _open(disk);
    await store.configureFitness(_courses);
    final day = store.days.single;
    expect(day.sleepMinutes, 411);
    expect(day.sleepMidpointMinutes, isNull);
    expect(day.exerciseMinutes, isNull);
    expect(day.steps, isNull);
    expect(day.workoutMinutes, isNull);
    expect(day.source, 'watch');
    expect(day.fieldSources, {'sleep_minutes': 'watch'});
    expect(store.reportDays.single.source, 'watch');
    expect(store.snapshots.single['source'], 'watch');
    expect(store.sessions, hasLength(3));
    expect(store.resultSessionId, isNull);
    expect(store.chat.single['text'], 'retained');
    expect(store.chat.single['record_ids'], ['saved-1']);
    expect(
      store.fitnessKnowledge.lookup('上次训练').records.single['id'],
      'saved-1',
    );
    expect(store.fitnessReport('training:$_seedId'), isNull);
    expect(store.fitnessReport('training:saved-1')?['text'], 'saved workout');
    expect(store.fitnessReport('health:2026-11-01:2026-11-06'), isNull);
    expect(store.fitnessReport(store.weekReviewKey), isNull);
    final context = jsonDecode(
      store.healthReportContext(_now.subtract(const Duration(days: 7)), _now),
    );
    expect(context['health_days'], 0);
    expect(context['training_count'], 1);
    expect(store.fitnessContextFor('上次训练'), isNot(contains(_seedId)));
    expect(store.fitnessContextFor('推荐课程'), isNot(contains('old sample')));
    final export = store.exportPayload()['state'] as Map;
    expect(export['sessions'], hasLength(3));
    expect(export['aiRecordIds'], ['saved-1']);
    expect(export['aiDayIds'], isEmpty);
    expect(export['reportQueue'], ['saved-1']);
    expect(jsonDecode(export['memoryReportRevision']), {
      'training:saved-1': 'retained revision',
    });
    expect(export['days'].single['exercise_minutes'], isNull);
    expect(jsonEncode(export), isNot(contains('old sample')));
    expect(jsonEncode(export), isNot(contains(_seedId)));
    expect(disk.values['healthkit'], original);
  });

  test(
    'report-derived trends do not bring retired examples back into context',
    () async {
      final disk = MemoryPersistence()
        ..values['healthkit'] = {
          ..._mixed(),
          'personalizationEnabled': true,
          'personalMemory': {
            'entries': [
              {'source': 'user', 'key': 'goal', 'text': 'user preference'},
              {
                'source': 'dialogue:1/reports',
                'key': 'saved',
                'text': 'saved workout',
                'source_ids': ['report:training:saved-1'],
              },
              {
                'source': 'dialogue:1/reports',
                'key': 'stale',
                'text': 'old trend',
                'source_ids': ['report:training:$_seedId'],
              },
            ],
          },
        };
      final store = await _open(disk);
      final context = store.fitnessContextFor('推荐课程');
      expect(context, contains('user preference'));
      expect(context, contains('saved workout'));
      expect(context, isNot(contains('old trend')));
      expect(jsonEncode(store.exportPayload()), isNot(contains('old trend')));
      expect(
        (disk.values['healthkit']!['personalMemory']['entries'] as List),
        hasLength(3),
      );
    },
  );

  test(
    'preserve real zeros, similar IDs, real sources and time zone boundaries',
    () async {
      final today = HealthDay(
        date: _now,
        source: 'phone',
        zone: 'UTC',
        exerciseMinutes: 0,
        steps: 0,
      );
      final day = HealthDay(
        date: _now,
        source: 'watch',
        zone: 'Asia/Shanghai',
        exerciseMinutes: 30,
      );
      final disk = MemoryPersistence()
        ..values['healthkit'] = {
          'fitnessImportVersion': 1,
          'fitnessEnabled': true,
          'days': [today.toJson(), day.toJson()],
          'sessions': [
            {
              'id': 'training-2026-11-04-1',
              'status': 'finished',
              'template_id': 'user',
            },
            {'id': 'training-custom', 'status': 'finished'},
          ],
        };
      final store = await _open(disk);
      expect(store.reportDays.map((d) => d.source), ['phone', 'watch']);
      expect(store.reportDays.map((d) => d.zone), ['UTC', 'Asia/Shanghai']);
      expect(store.reportDays.first.exerciseMinutes, 0);
      expect(store.reportDays.first.steps, 0);
      expect(store.sessions, hasLength(2));
    },
  );

  test(
    'explicit demo rows never become evidence, even in a mislabeled store',
    () async {
      final disk = MemoryPersistence()
        ..values['healthkit'] = {
          'days': [
            HealthDay(
              date: _now,
              mode: DataMode.demo,
              source: 'example',
              zone: 'UTC',
            ).toJson(),
            HealthDay(
              date: _now,
              source: 'report.preview',
              zone: 'UTC',
            ).toJson(),
          ],
          'sessions': [
            {'id': 'example', 'data_mode': 'demo', 'status': 'finished'},
          ],
          'snapshots': [
            {'data_mode': 'demo', 'state': 'kun'},
          ],
        };
      final store = await _open(disk);
      expect(store.reportDays, isEmpty);
      expect(store.sessions, isEmpty);
      expect(store.snapshots, isEmpty);
      expect(store.fitnessKnowledge.finished, isEmpty);
      expect(store.exportPayload()['state']['days'], isEmpty);
    },
  );

  test(
    'no empty or generated reports are submitted to the assistant',
    () async {
      final disk = MemoryPersistence()
        ..values['healthkit'] = {
          ..._mixed(),
          'personalizationEnabled': true,
          'aiRecordIds': [_seedId],
        };
      var calls = 0;
      final store = AppStore(
        disk,
        clock: () => _now,
        assistantService: RemoteAssistantAdapter(
          transport: (p, c) async {
            calls++;
            return {'text': 'unused'};
          },
        ),
      );
      addTearDown(store.dispose);
      await store.initialize();
      expect(
        await store.generateTrainingReport(
          (disk.values['healthkit']!['sessions'] as List).last,
        ),
        isFalse,
      );
      expect(
        await store.generateHealthReport(
          _now.subtract(const Duration(days: 6)),
          _now,
        ),
        isFalse,
      );
      expect(calls, 0);
    },
  );

  test('saving real training keeps old storage intact and does not revive examples', () async {
    final disk = MemoryPersistence()..values['healthkit'] = _mixed();
    final previous = await disk.load('healthkit');
    final store = await _open(disk);
    await store.configureFitness(_courses);
    store.practiceCourseId = '001';
    store.practiceCourseTitle = '起势基础';
    expect(await store.beginTraining(camera: ReferenceCamera()), isTrue);
    expect(await store.finishTraining(), isTrue);
    final saved = store.resultSessionId;
    expect(saved, isNotNull);
    expect(store.sessions, hasLength(4));
    expect(store.sessions.last['id'], saved);
    final raw = disk.values['healthkit']!;
    expect(raw['days'], previous!['days']);
    expect((raw['sessions'] as List).take(4), previous['sessions']);
    final again = await _open(disk);
    expect(again.sessions, hasLength(4));
    expect(again.sessions.last['id'], saved);
    expect(again.days.single.sleepMinutes, 411);
    expect(again.days.single.steps, isNull);
    expect(again.snapshot.state, isNull);
  });

  test(
    'saved course workouts stay accessible if the video is no longer installed',
    () async {
      final disk = MemoryPersistence()
        ..values['healthkit'] = recordedWorkouts(_now);
      final store = await _open(disk);
      await store.configureFitness([]);
      expect(store.fitnessEnabled, isTrue);
      expect(store.fitnessKnowledge.finished, hasLength(3));
      expect(store.recommendedCourse(), isNull);
    },
  );

  test(
    'legacy projection is idempotent; no guessing based on plausible values',
    () {
      final data = _mixed();
      final before = jsonEncode(data);
      final visible = RecordHistory(data).export();
      expect(RecordHistory(visible).export(), visible);
      expect(jsonEncode(data), before);
      final samples = [
        for (final name in ['watch', 'phone', 'App记录'])
          HealthDay(
            id: 'custom-$name',
            date: _now,
            sleepMinutes: 505,
            steps: 4200,
            source: name,
            zone: 'UTC',
          ).toJson(),
      ];
      expect(RecordHistory({'days': samples}).days, samples);
    },
  );
}
