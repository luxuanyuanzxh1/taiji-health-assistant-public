import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/domain/assistant_service.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'course_training_store_test.dart' show ReferenceCamera;
import 'fixtures/recorded_workouts.dart';

class FinalScoreCamera extends ReferenceCamera {
  @override
  Future<BridgeReply> stopCamera() async {
    final r = await super.stopCamera();
    return BridgeReply(r.status, r.message, {
      ...r.data,
      'match_time': 2.0,
      'match_video_time': 2.0,
      'matchScore': 96,
      'matchParts': {'上肢': 94},
      'matchReason': 'ready',
    });
  }
}

class FitnessDisk extends MemoryPersistence implements FitnessPersistence {
  int backups = 0;
  bool backupFails = false, fileFails = false;
  String? markdown;
  @override
  Future<void> prepareRecordImport() async {
    backups++;
    if (backupFails) throw StateError('fixture backup refused');
  }

  @override
  Future<void> writePersonalMemory(String text) async {
    if (fileFails) throw StateError('fixture file full');
    markdown = text;
  }
}

void main() {
  final now = DateTime(2026, 11, 6, 10);
  const courses = [
    {'id': '001', 'title': '起势基础', 'group': '零基础', 'seconds': 600},
  ];
  test(
    'finish includes final native observation once and queues the saved record',
    () async {
      final store = AppStore(FitnessDisk(), clock: () => now);
      addTearDown(store.dispose);
      await store.initialize();
      await store.configureFitness(courses);
      final camera = FinalScoreCamera();
      store.practiceCourseId = '001';
      store.practiceCourseTitle = '起势基础';
      expect(await store.beginTraining(camera: camera), true);
      store.cameraEvent({
        ...camera.frame(now, 1),
        'match_time': 1.0,
        'matchScore': 80,
        'matchParts': {'上肢': 78},
      });
      store.cameraEvent({
        ...camera.frame(now, 2),
        'match_time': 1.0,
        'matchScore': 80,
      });
      expect(await store.finishTraining(), true);
      final record = store.sessions
          .where((r) => r['id'] == store.resultSessionId)
          .single;
      expect(record['score_summary']['count'], 2);
      expect(record['score_summary']['average'], 88);
      expect((record['score_samples'] as List).last['parts'], {'上肢': 94});
      expect(record['last_match_score'], 96);
    },
  );
  test(
    'loading courses never imports, fills gaps or writes preferences',
    () async {
      final disk = FitnessDisk()..backupFails = true;
      disk.values['healthkit'] = {
        'chat': [
          {'role': 'user', 'text': 'fixture retained'},
        ],
        'days': recordedWorkouts(now)['days'],
        'personalMemory': {'entries': []},
        'personalizationEnabled': false,
      };
      final before = await disk.load('healthkit');
      final store = AppStore(disk, clock: () => now);
      addTearDown(store.dispose);
      await store.initialize();
      expect(await store.configureFitness(courses), true);
      expect(await store.configureFitness(courses), true);
      expect(store.sessions, isEmpty);
      expect(store.days.single.sleepMinutes, 411);
      expect(store.days.single.exerciseMinutes, isNull);
      expect(store.reportDays.single.source, 'watch');
      expect(store.recommendedCourse()?['id'], '001');
      expect(store.personalizationEnabled, isFalse);
      expect(disk.markdown, isNull);
      expect(disk.backups, 0);
      expect(disk.values['healthkit'], before);
    },
  );

  FitnessDisk withWorkouts() =>
      FitnessDisk()..values['healthkit'] = recordedWorkouts(now);
  test(
    'record context and actions share IDs without calls on course discovery',
    () async {
      final payloads = <Map<String, String>>[];
      final store = AppStore(
        withWorkouts(),
        clock: () => now,
        assistantService: RemoteAssistantAdapter(
          transport: (p, c) async {
            payloads.add(p);
            return {'text': '这是上次训练的总结。'};
          },
        ),
      );
      addTearDown(store.dispose);
      await store.initialize();
      await store.configureFitness(courses);
      expect(payloads, isEmpty);
      expect(await store.sendMessage('上次练习多少分'), true);
      final context = jsonDecode(payloads.single['context']!);
      final id = context['records'].single['id'];
      expect(store.chat.last['record_ids'], [id]);
      expect(await store.sendMessage('今天适合练什么'), true);
      expect(store.chat.last['course']['id'], '001');
      await store.rateCourse('001', false);
      expect(
        store.fitnessContextFor('2099-01-01的训练'),
        contains('"records":[]'),
      );
    },
  );
  test('report caches actual receipts and failed refresh preserves previous report', () async {
    var calls = 0, fail = false;
    final store = AppStore(
      withWorkouts(),
      clock: () => now,
      assistantService: RemoteAssistantAdapter(
        transport: (p, c) async {
          calls++;
          expect(p['purpose'], 'report');
          return fail
              ? {'error': 'fixture unavailable'}
              : {'text': '本次练习完成，建议放松肩部。'};
        },
      ),
    );
    addTearDown(store.dispose);
    await store.initialize();
    await store.configureFitness(courses);
    final row = store.fitnessKnowledge.finished.first;
    expect(await store.generateTrainingReport(row), true);
    expect(await store.generateTrainingReport(row), true);
    expect(calls, 1);
    fail = true;
    expect(
      await store.generateTrainingReport({
        ...row,
        'active_milliseconds': 123000,
      }),
      false,
    );
    expect(
      store.fitnessReport('training:${row['id']}')?['text'],
      contains('完成'),
    );
  });
  test('foreground voice cancels and awaits a manual report before transport starts', () async {
    final reportGate = Completer<Map<String, Object?>>();
    var reportCancelled = false;
    final store = AppStore(
      withWorkouts(),
      clock: () => now,
      assistantService: RemoteAssistantAdapter(
        transport: (p, c) {
          if (p['purpose'] == 'report') {
            c.whenCancelled.then((_) => reportCancelled = true);
            return reportGate.future;
          }
          expect(
            reportCancelled,
            true,
            reason: 'foreground must wait for background cancellation',
          );
          return Future.value({'text': '你好。'});
        },
      ),
    );
    addTearDown(store.dispose);
    await store.initialize();
    await store.configureFitness(courses);
    final row = store.fitnessKnowledge.finished.first;
    final pending = store.generateTrainingReport(row);
    await Future<void>.delayed(Duration.zero);
    expect(await store.sendMessage('你好', voice: true), true);
    expect(await pending, false);
    expect(store.fitnessReport('training:${row['id']}'), isNull);
    reportGate.complete({'text': '迟到的报告'});
  });
  test(
    'memory extraction, correction, suppression and file retry persist',
    () async {
      final disk = FitnessDisk()
        ..values['healthkit'] = {'personalizationEnabled': true};
      final store = AppStore(
        disk,
        clock: () => now,
        assistantService: RemoteAssistantAdapter(
          transport: (p, c) async {
            if (p['purpose'] != 'memory') return {'text': '记住了。'};
            final context = jsonDecode(p['context']!);
            final source = context['new_user_statements'].first['id'];
            return {
              'text': jsonEncode({
                'memories': [
                  {'key': 'duration', 'text': '喜欢十分钟的练习', 'source_id': source},
                ],
              }),
            };
          },
        ),
      );
      addTearDown(store.dispose);
      await store.initialize();
      await store.configureFitness(courses);
      await store.sendMessage('我喜欢十分钟的练习');
      await store.runFitnessWork();
      expect(disk.markdown, contains('十分钟'));
      disk.fileFails = true;
      expect(await store.editPersonalMemory('duration', '我喜欢五分钟练习'), true);
      expect(store.memoryFileError, isNotNull);
      final reload = AppStore(disk, clock: () => now);
      addTearDown(reload.dispose);
      await reload.initialize();
      expect(reload.personalMemoryMarkdown, contains('五分钟'));
      disk.fileFails = false;
      await store.retryMemoryFile();
      expect(disk.markdown, contains('五分钟'));
      await store.forgetPersonalMemory('duration');
      await store.sendMessage('继续聊');
      await store.runFitnessWork();
      expect(store.personalMemory.entries, isEmpty);
      expect(disk.markdown, isNot(contains('十分钟')));
    },
  );
  test(
    'memory consumes all pending report revisions in bounded batches',
    () async {
      final seen = <String>[];
      var memoryCalls = 0;
      final store = AppStore(
        withWorkouts(),
        clock: () => now,
        assistantService: RemoteAssistantAdapter(
          transport: (p, c) async {
            if (p['purpose'] == 'memory') {
              memoryCalls++;
              final context = jsonDecode(p['context']!);
              seen.addAll(
                (context['record_trends'] as List).map(
                  (r) => r['id'] as String,
                ),
              );
              return {'text': '{"memories":[]}'};
            }
            return {'text': '完成本次训练，注意放松。'};
          },
        ),
      );
      addTearDown(store.dispose);
      await store.initialize();
      await store.configureFitness(courses);
      for (final row in store.fitnessKnowledge.finished.take(3)) {
        expect(await store.generateTrainingReport(row), true);
      }
      await store.runFitnessWork();
      expect(seen.toSet().length, 3);
      expect(memoryCalls, 2);
      await store.runFitnessWork();
      expect(memoryCalls, 2);
    },
  );
}
