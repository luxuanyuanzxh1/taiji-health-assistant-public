import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'apple_bridge.dart';

class DailyFeaturesController extends ChangeNotifier {
  DailyFeaturesController(this.bridge);
  final AppleBridge bridge;
  StreamSubscription<Map<String, dynamic>>? _events;
  bool _disposed = false;
  int _sequence = -1;
  int speechCompletions = 0;
  String speechStatus = 'idle', musicStatus = 'stopped';
  String? trackId, statusMessage;
  double positionSeconds = 0;
  bool exportBusy = false;
  bool cloudAvailable = false, voiceAvailable = false;
  String recordingStatus = "idle";
  double voiceLevel = 0;
  StreamSubscription<Map<String, dynamic>>? _voiceEvents;
  Map<String, dynamic> reminder = {};
  Future<void> initialize() async {
    _events = bridge.audioEvents.listen(
      _event,
      onError: (_) {
        statusMessage = '系统音频状态更新失败，请重新查询';
        _notify();
      },
    );
    _voiceEvents = bridge.voiceEvents.listen(
      (event) {
        recordingStatus = event['status'] as String? ?? 'idle';
        voiceLevel = recordingStatus == 'recording'
            ? (event['level'] as num?)?.toDouble().clamp(0, 1) ?? voiceLevel
            : 0;
        if (event['connected'] is bool) {
          voiceAvailable = event['connected'] as bool;
        }
        if (event['can_speak'] is bool) {
          cloudAvailable = event['can_speak'] as bool;
        }
        _notify();
      },
      onError: (_) {
        recordingStatus = 'idle';
        _notify();
      },
    );
    await refresh();
  }

  Future<void> refresh() async {
    final audio = await bridge.audioStatus();
    if (_disposed) return;
    if (audio.ok) {
      _audio(audio.data);
      statusMessage = null;
    } else {
      statusMessage = audio.message.isEmpty
          ? '系统音频状态查询失败，请重试'
          : '系统音频状态查询失败：${audio.message}';
    }
    final reminders = await bridge.reminderStatus();
    if (_disposed) return;
    reminder = reminders.ok
        ? reminders.data
        : {
            'query_error': reminders.message.isEmpty
                ? '系统提醒查询失败，请重试'
                : reminders.message,
          };
    final voice = await bridge.voiceStatus();
    if (_disposed) return;
    cloudAvailable = voice.ok && voice.data['can_speak'] == true;
    voiceAvailable = voice.ok && voice.data['connected'] == true;
    recordingStatus = voice.data['recording_status'] as String? ?? 'idle';
    _notify();
  }

  void _event(Map<String, dynamic> event) {
    final sequence = event['sequence'];
    if (sequence is! int || sequence <= _sequence) return;
    _sequence = sequence;
    if (event['type'] == 'speech_status' &&
        ['idle', 'speaking', 'generating'].contains(event['status'])) {
      if (speechStatus == 'speaking' && event['status'] == 'idle') {
        speechCompletions++;
      }
      speechStatus = event['status'] as String;
    } else if (event['type'] == 'music_status' &&
        ['stopped', 'paused', 'playing'].contains(event['status'])) {
      musicStatus = event['status'] as String;
      trackId = event['track_id'] as String?;
    }
    _notify();
  }

  void _audio(Map<String, dynamic> data) {
    if (['idle', 'speaking', 'generating'].contains(data['speech_status'])) {
      speechStatus = data['speech_status'] as String;
    }
    if (['stopped', 'paused', 'playing'].contains(data['music_status'])) {
      musicStatus = data['music_status'] as String;
    }
    trackId = data['track_id'] as String?;
    positionSeconds = (data['position_seconds'] as num?)?.toDouble() ?? 0;
  }

  Future<BridgeReply> speak(
    String text,
    double volume, {
    bool cloud = false,
  }) async {
    final reply = await (cloud
        ? bridge.speakCloud(text, volume)
        : bridge.speak(text, volume));
    // The acknowledgement accepts a request; it is not evidence of speaking.
    return reply;
  }

  Future<BridgeReply> stopSpeech() async {
    final reply = await bridge.stopSpeech();
    if (reply.ok) _audio(reply.data);
    _notify();
    return reply;
  }

  Future<BridgeReply> music(String action, String track, double volume) async {
    final reply = await bridge.music(action, track, volume);
    if (reply.ok) _audio(reply.data);
    _notify();
    return reply;
  }

  Future<BridgeReply> setReminder({
    required bool enabled,
    required int hour,
    required int minute,
    required bool quietEnabled,
    required int quietStart,
    required int quietEnd,
  }) async {
    final reply = await bridge.reminders(
      enabled: enabled,
      hour: hour,
      minute: minute,
      quietEnabled: quietEnabled,
      quietStart: quietStart,
      quietEnd: quietEnd,
    );
    // Re-read actual pending requests even after denial or a failed edit.
    final actual = await bridge.reminderStatus();
    if (!_disposed) {
      reminder = actual.ok
          ? actual.data
          : {
              'query_error': actual.message.isEmpty
                  ? '系统提醒查询失败，请重试'
                  : actual.message,
            };
    }
    _notify();
    return reply;
  }

  Future<BridgeReply> export(
    String format,
    Map<String, dynamic> payload,
  ) async {
    if (exportBusy) return const BridgeReply('error', '已有导出正在处理');
    exportBusy = true;
    _notify();
    try {
      return await bridge.export(
        format,
        jsonDecode(jsonEncode(payload)) as Map<String, dynamic>,
      );
    } finally {
      exportBusy = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_events?.cancel());
    unawaited(_voiceEvents?.cancel());
    super.dispose();
  }
}
