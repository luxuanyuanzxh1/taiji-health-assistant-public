import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/daily_features_controller.dart';

class TestBridge extends AppleBridge {
  @override
  Stream<Map<String, dynamic>> get voiceEvents => const Stream.empty();
  @override
  Future<BridgeReply> voiceStatus() async => const BridgeReply('ok', '', {
    'can_speak': false,
    'connected': false,
    'recording_status': 'idle',
  });
  @override
  Future<BridgeReply> cancelVoice() async => const BridgeReply('ok', '');
  final source = StreamController<Map<String, dynamic>>.broadcast();
  BridgeReply musicReply = const BridgeReply('error', 'not playing');
  final exportResult = Completer<BridgeReply>();
  Map<String, dynamic>? capturedExport;
  @override
  Stream<Map<String, dynamic>> get audioEvents => source.stream;
  BridgeReply audioReply = const BridgeReply('ok', '', {
    'speech_status': 'idle',
    'music_status': 'stopped',
    'track_id': null,
    'position_seconds': 0.0,
  });
  @override
  Future<BridgeReply> audioStatus() async => audioReply;
  @override
  Future<BridgeReply> reminderStatus() async => const BridgeReply('ok', '', {
    'enabled': false,
    'authorization': 'denied',
    'hour': 9,
    'minute': 0,
    'quiet_enabled': true,
    'quiet_start': 1320,
    'quiet_end': 480,
    'next_fire': null,
  });
  @override
  Future<BridgeReply> music(
    String action,
    String trackId,
    double volume,
  ) async => musicReply;
  @override
  Future<BridgeReply> speak(String text, double volume) async =>
      const BridgeReply('ok', 'accepted', {'accepted': true});
  @override
  Future<BridgeReply> export(String format, Map<String, dynamic> payload) {
    capturedExport = payload;
    return exportResult.future;
  }
}

void main() {
  test(
    'audio query clears stream error only on actual successful status reply',
    () async {
      final bridge = TestBridge();
      final c = DailyFeaturesController(bridge);
      await c.initialize();
      bridge.source.add({
        'type': 'speech_status',
        'status': 'speaking',
        'sequence': 1,
      });
      bridge.source.addError(StateError('synthetic stream failure'));
      await Future<void>.delayed(Duration.zero);
      expect(c.statusMessage, '系统音频状态更新失败，请重新查询');
      bridge.audioReply = const BridgeReply('error', '合成查询失败');
      await c.refresh();
      expect(c.statusMessage, contains('合成查询失败'));
      bridge.audioReply = const BridgeReply('ok', '', {
        'speech_status': 'idle',
        'music_status': 'paused',
        'track_id': 'tea',
        'position_seconds': 2.0,
      });
      await c.refresh();
      expect(c.statusMessage, isNull);
      expect(c.speechStatus, 'idle');
      expect(c.musicStatus, 'paused');
      c.dispose();
      await bridge.source.close();
    },
  );
  test(
    'active export freezes a deep payload snapshot and rejects duplicate',
    () async {
      final bridge = TestBridge();
      final c = DailyFeaturesController(bridge);
      final payload = <String, dynamic>{
        'state': {
          'chat': [
            {'text': 'before'},
          ],
        },
      };
      final pending = c.export('json', payload);
      ((payload['state'] as Map)['chat'] as List).clear();
      expect(
        ((bridge.capturedExport!['state'] as Map)['chat'] as List).length,
        1,
      );
      expect((await c.export('csv', payload)).status, 'error');
      bridge.exportResult.complete(
        const BridgeReply('error', 'synthetic system failure'),
      );
      expect((await pending).status, 'error');
      expect(c.exportBusy, false);
      c.dispose();
      await bridge.source.close();
    },
  );
  test(
    'dispatch acceptance never claims speaking; only actual status event does',
    () async {
      final b = TestBridge();
      final c = DailyFeaturesController(b);
      await c.initialize();
      await c.speak('合成测试', 0.5);
      expect(c.speechStatus, 'idle');
      b.source.add({
        'type': 'speech_status',
        'status': 'speaking',
        'sequence': 2,
      });
      await Future<void>.delayed(Duration.zero);
      expect(c.speechStatus, 'speaking');
      b.source.add({'type': 'speech_status', 'status': 'idle', 'sequence': 1});
      await Future<void>.delayed(Duration.zero);
      expect(c.speechStatus, 'speaking');
      c.dispose();
      await b.source.close();
    },
  );
  test('failure does not claim playing and event errors are visible', () async {
    final b = TestBridge();
    final c = DailyFeaturesController(b);
    await c.initialize();
    expect((await c.music('play', 'tea', 0.5)).ok, isFalse);
    expect(c.musicStatus, 'stopped');
    b.source.addError(StateError('synthetic stream failure'));
    await Future<void>.delayed(Duration.zero);
    expect(c.statusMessage, contains('状态'));
    c.dispose();
    await b.source.close();
  });
  test(
    'reminder uses actual denied state and cancelled export releases busy',
    () async {
      final b = TestBridge();
      final c = DailyFeaturesController(b);
      await c.initialize();
      expect(c.reminder['enabled'], false);
      expect(c.reminder['authorization'], 'denied');
      final pending = c.export('json', {'data_mode': 'demo'});
      expect(c.exportBusy, true);
      b.exportResult.complete(const BridgeReply('cancelled', '已取消导出'));
      expect((await pending).status, 'cancelled');
      expect(c.exportBusy, false);
      c.dispose();
      await b.source.close();
    },
  );
}
