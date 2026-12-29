import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';

import 'app_flow_test.dart' show MemoryPersistence;

class CameraReceipt extends AppleBridge {
  @override
  Stream<Map<String, dynamic>> get cameraEvents => const Stream.empty();
  bool available = true;
  int starts = 0, stops = 0;
  String? sessionId, segment;
  @override
  Future<BridgeReply> startCamera(String id) async {
    starts++;
    sessionId = id;
    segment = 'segment-$starts';
    return BridgeReply(available ? 'ok' : 'denied', '', {
      'session_id': id,
      'segment_id': segment,
    });
  }

  @override
  Future<BridgeReply> stopCamera() async {
    stops++;
    return BridgeReply('ok', '', {
      'session_id': sessionId,
      'segment_id': segment,
      'valid_cycles': 3,
      'coverage': 0.9,
      'frames': 100,
      'valid_frames': 90,
    });
  }
}

class DelayedCamera extends CameraReceipt {
  Completer<BridgeReply>? startGate, stopGate;
  @override
  Future<BridgeReply> startCamera(String id) async {
    starts++;
    sessionId = id;
    segment = "segment-$starts";
    return startGate == null
        ? BridgeReply('ok', '', {'session_id': id, 'segment_id': segment})
        : startGate!.future;
  }

  @override
  Future<BridgeReply> stopCamera() async {
    stops++;
    return stopGate == null
        ? BridgeReply('ok', '', {
            'session_id': sessionId,
            'segment_id': segment,
            'valid_cycles': 0,
          })
        : stopGate!.future;
  }
}

void main() {
  test('background cancellation rejects a late camera start receipt', () async {
    final s = AppStore(MemoryPersistence());
    await s.initialize();
    await s.selectPlan('qishi-1');
    final b = DelayedCamera()..startGate = Completer<BridgeReply>();
    final starting = s.beginTraining(camera: b);
    s.cancelPendingTraining();
    b.startGate!.complete(const BridgeReply('ok', ''));
    expect(await starting, false);
    expect(s.active, isNull);
    expect(s.sessions, isEmpty);
    expect(b.stops, 1);
  });
  test('double finish requests stop and persist only once', () async {
    final s = AppStore(MemoryPersistence());
    await s.initialize();
    await s.selectPlan('qishi-1');
    final b = DelayedCamera();
    expect(await s.beginTraining(camera: b), true);
    b.stopGate = Completer<BridgeReply>();
    final first = s.finishTraining();
    final second = s.finishTraining();
    b.stopGate!.complete(const BridgeReply('ok', '', {'valid_cycles': 0}));
    expect(await first, true);
    expect(await second, false);
    expect(b.stops, 1);
    expect(s.sessions.length, 1);
    expect(s.error, isNull);
  });
  test('camera receipt is required before creating a real session', () async {
    final s = AppStore(MemoryPersistence());
    await s.initialize();
    await s.selectPlan('qishi-1');
    final b = CameraReceipt()..available = false;
    expect(await s.beginTraining(camera: b), false);
    expect(s.sessions, isEmpty);
    b.available = true;
    expect(await s.beginTraining(camera: b), true);
    expect(s.active?.mode, 'healthkit');
    expect(await s.beginTraining(camera: b), false);
    expect(s.sessions.length, 1);
    expect(await s.pauseTraining(), true);
    expect(b.stops, 1);
    expect(await s.finishTraining(), true);
    expect(s.sessions.single['valid_cycles'], 3);
    expect(s.sessions.single['score'], isNull);
  });
  test('failed persistence releases a successfully started camera', () async {
    final p = MemoryPersistence();
    final s = AppStore(p);
    await s.initialize();
    await s.selectPlan('qishi-1');
    p.fail = true;
    final b = CameraReceipt();
    expect(await s.beginTraining(camera: b), false);
    expect(s.active, isNull);
    expect(b.stops, 1);
  });
}
