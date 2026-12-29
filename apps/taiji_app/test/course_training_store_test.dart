import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/domain.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'astra_round2_training_test.dart' show SegmentCamera;

class ReferenceCamera extends SegmentCamera {
  final references = <String>[], startedCourses = <String>[];
  bool referenceAvailable = true;
  Completer<bool>? referenceGate;
  @override
  Future<bool> selectCourseReference(String id) async {
    references.add(id);
    return referenceGate == null
        ? referenceAvailable
        : await referenceGate!.future;
  }

  @override
  Future<BridgeReply> startCourseCamera(String sessionId, String courseId) {
    startedCourses.add(courseId);
    return super.startCamera(sessionId);
  }

  @override
  Future<BridgeReply> stopCamera() async {
    final reply = await super.stopCamera();
    return BridgeReply(reply.status, reply.message, {
      ...reply.data,
      'matchScore': 99,
    });
  }
}

void main() {
  test('course checkpoints keep only the latest validated match, restore their source and omit opening cycles', () async {
    var now = DateTime.utc(2026, 11, 5, 6);
    final disk = MemoryPersistence(), camera = ReferenceCamera();
    final store = AppStore(disk, clock: () => now);
    await store.initialize();
    store.practiceCourseId = '059';
    store.practiceCourseTitle = '云手';
    expect(store.selectedPlan, 'rest');
    expect(await store.beginTraining(camera: camera), true);
    expect(camera.startedCourses, ['059']);
    final session = store.active!.id;
    final firstSegment = camera.segment;
    camera.cycles = 3;
    store.cameraEvent({...camera.frame(now, 1), 'matchScore': 71});
    store.cameraEvent({...camera.frame(now, 2), 'matchScore': 83});
    store.cameraEvent({
      ...camera.frame(now, 2),
      'matchScore': 85,
    }); // same sequence
    store.cameraEvent({
      ...camera.frame(now, 3),
      'session_id': 'obsolete',
      'matchScore': 86,
    });
    store.cameraEvent({
      ...camera.frame(now, 4),
      'segment_id': 'obsolete',
      'matchScore': 87,
    });
    store.cameraEvent({
      ...camera.frame(now.subtract(const Duration(seconds: 5)), 5),
      'matchScore': 88,
    });
    store.cameraEvent({
      ...camera.frame(now, 6),
      'status': 'low_confidence',
      'matchScore': 89,
    });
    store.cameraEvent({...camera.frame(now, 7), 'matchScore': 101});
    store.cameraEvent({...camera.frame(now, 8), 'matchScore': null});
    now = now.add(const Duration(seconds: 5));
    expect(await store.pauseTraining(), true);
    final first = store.sessions.single;
    expect(first['course_id'], '059');
    expect(first['course_title'], '云手');
    expect(first['template_id'], AppleBridge.courseTemplateId);
    expect(first['template_version'], AppleBridge.courseTemplateVersion);
    expect(first['target_cycles'], isNull);
    expect(first['valid_cycles'], isNull);
    expect(first['completion_fraction'], isNull);
    expect(first['score'], isNull);
    expect(first['last_match_score'], 83);

    final restored = AppStore(disk, clock: () => now);
    await restored.initialize();
    expect(restored.practiceCourseId, '059');
    expect(restored.practiceCourseTitle, '云手');
    expect(restored.active!.status, TrainingStatus.paused);
    camera.referenceAvailable = false;
    expect(await restored.resumeTraining(camera: camera), false);
    expect(restored.error, contains('参考不可用'));
    expect(restored.active!.status, TrainingStatus.paused);
    expect(camera.startedCourses, ['059']);
    camera.referenceAvailable = true;
    expect(await restored.resumeTraining(camera: camera), true);
    expect(camera.references, ['059', '059', '059']);
    expect(camera.startedCourses, ['059', '059']);
    expect(restored.active!.id, session);
    expect(restored.cameraData['matchScore'], isNull);
    restored.cameraEvent({
      ...camera.frame(now, 1),
      'segment_id': firstSegment,
      'matchScore': 98,
    });
    expect(await restored.checkpointTraining(force: true), true);
    expect(restored.sessions.single['last_match_score'], 83);
    restored.cameraEvent({...camera.frame(now, 1), 'matchScore': 0});
    restored.cameraEvent({...camera.frame(now, 2), 'matchScore': null});
    expect(await restored.finishTraining(), true);
    final row = restored.sessions.single;
    expect(row['last_match_score'], 0);
    expect(row['score'], isNull);
    expect(row['valid_cycles'], isNull);
    expect(restored.practiceCourseId, isNull);
    expect(restored.practiceCourseTitle, isNull);
    now = now.add(const Duration(seconds: 5));
    await restored.selectPlan('qishi-1');
    expect(await restored.beginTraining(camera: camera), true);
    final ordinary = restored.sessions.last;
    expect(ordinary.containsKey('course_id'), false);
    expect(ordinary.containsKey('last_match_score'), false);
    expect(ordinary['target_cycles'], engineeringTargetCycles);
    expect(ordinary['template_id'], 'qishi-1');
  });

  test('leaving during reference selection never starts the camera or saves a false course', () async {
    final store = AppStore(MemoryPersistence()), camera = ReferenceCamera();
    await store.initialize();
    store.practiceCourseId = 'clip-1';
    store.practiceCourseTitle = '本地练习';
    camera.referenceGate = Completer<bool>();
    final pending = store.beginTraining(camera: camera);
    store.cancelPendingTraining();
    camera.referenceGate!.complete(true);
    expect(await pending, false);
    expect(camera.startedCourses, isEmpty);
    expect(store.sessions, isEmpty);
    camera.referenceGate = null;
    camera.referenceAvailable = false;
    expect(await store.beginTraining(camera: camera), false);
    expect(store.error, contains('参考不可用'));
    expect(camera.startedCourses, isEmpty);
    expect(store.sessions, isEmpty);
  });
}
