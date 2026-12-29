import 'package:flutter/services.dart';

import '../platform/platform_transport.dart';

abstract class LocalPersistence {
  Future<Map<String, dynamic>?> load(String mode);
  Future<void> save(String mode, Map<String, dynamic> payload);
  Future<void> clearAll();
}

abstract interface class FitnessPersistence {
  Future<void> prepareRecordImport();
  Future<void> writePersonalMemory(String markdown);
}

class BridgeReply {
  const BridgeReply(this.status, this.message, [this.data = const {}]);
  final String status, message;
  final Map<String, dynamic> data;
  bool get ok => status == 'ok';
  factory BridgeReply.fromMap(Map<String, dynamic> value) => BridgeReply(
    value['status'] as String,
    value['message'] as String? ?? '',
    Map<String, dynamic>.from(value['data'] as Map? ?? {}),
  );
}

class AppleBridge implements LocalPersistence, FitnessPersistence {
  static const channel = MethodChannel('app.taiji/apple.v1');
  static const events = EventChannel('app.taiji/events.v1');
  @override
  Future<Map<String, dynamic>?> load(String mode) async {
    final response = await invokePlatform(channel.name, 'load', {'mode': mode});
    return response == null ? null : Map<String, dynamic>.from(response as Map);
  }

  @override
  Future<void> save(String mode, Map<String, dynamic> payload) =>
      invokePlatform(channel.name, 'save', {'mode': mode, 'payload': payload});
  @override
  Future<void> clearAll() => invokePlatform(channel.name, 'clearAll');
  @override
  Future<void> prepareRecordImport() =>
      invokePlatform(channel.name, 'prepareRecordImport');
  @override
  Future<void> writePersonalMemory(String markdown) => invokePlatform(
    channel.name,
    'writePersonalMemory',
    {'markdown': markdown},
  );
  Future<BridgeReply> requestHealth() => _invoke('requestHealth');
  Future<BridgeReply> playCourse(int number) =>
      _invoke('playCourse', {'number': number});
  Future<BridgeReply> cancelCourse() => _invoke('cancelCourse');
  Future<BridgeReply> prepareCourseVideo(String courseId) =>
      _invoke('prepareCourseVideo', {'course_id': courseId});
  Future<BridgeReply> trainingVoiceMode(bool enabled) =>
      _invoke('trainingVoiceMode', {'enabled': enabled});
  Future<BridgeReply> consumeReminderTap() => _invoke('consumeReminderTap');
  Future<BridgeReply> syncHealth() => _invoke('syncHealth');
  Future<BridgeReply> healthClock(String batchId, List<DateTime> instants) =>
      _invoke('healthClock', {
        'batch_id': batchId,
        'instants': instants.map((i) => i.toUtc().toIso8601String()).toList(),
      });
  Future<BridgeReply> commitHealthSync(
    String batchId,
    Map<String, dynamic> payload,
  ) => _invoke('commitHealthSync', {'batch_id': batchId, 'payload': payload});
  Future<BridgeReply> cancelHealthSync() => _invoke('cancelHealthSync');
  static const courseTemplateId = 'course-reference';
  static const courseTemplateVersion = 'course-pose-v2';
  static const _courseChannel = MethodChannel('taiji/course_media');

  Future<bool> selectCourseReference(String courseId) async {
    try {
      return await invokePlatform(_courseChannel.name, 'setReference', {
            'id': courseId,
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<BridgeReply> startCourseCamera(String sessionId, String courseId) =>
      _invoke('startCamera', {
        'session_id': sessionId,
        'course_id': courseId,
        'template_id': courseTemplateId,
        'template_version': courseTemplateVersion,
      });

  Future<BridgeReply> startCamera(String sessionId) => _invoke('startCamera', {
    'session_id': sessionId,
    'template_id': 'qishi',
    'template_version': '0.1',
  });
  Future<BridgeReply> cameraSource([String? source]) =>
      _invoke('cameraSource', source == null ? {} : {'source': source});
  static const cameraChannel = EventChannel('app.taiji/camera.v1');
  static final _cameraEvents = platformEvents(cameraChannel.name);
  Stream<Map<String, dynamic>> get cameraEvents => _cameraEvents;
  static const voiceChannel = EventChannel('app.taiji/voice.v1');
  static final _voiceEvents = platformEvents(voiceChannel.name);
  Stream<Map<String, dynamic>> get voiceEvents => _voiceEvents;
  Future<BridgeReply> voiceStatus() => _invoke('voiceStatus');
  Future<BridgeReply> configureMiniMax() => _invoke('configureMiniMax');
  Future<BridgeReply> jevStatus() => _invoke('jevStatus');
  Future<BridgeReply> configureJev() => _invoke('configureJev');
  Future<BridgeReply> authorizeJev() => _invoke('authorizeJev');
  Future<BridgeReply> disableJev() => _invoke('disableJev');
  Future<BridgeReply> authorizeJevCoach() => _invoke('authorizeJevCoach');
  Future<BridgeReply> disableJevCoach() => _invoke('disableJevCoach');
  Future<Map<String, dynamic>> evaluateJevCoach(
    Map<String, Object?> payload,
  ) async {
    final result = await _invoke('evaluateJevCoach', {'payload': payload});
    if (!result.ok) throw StateError(result.message);
    return result.data;
  }

  Future<Map<String, dynamic>> evaluateJev(Map<String, Object?> payload) async {
    final result = await _invoke('evaluateJev', {'payload': payload});
    if (!result.ok) throw StateError(result.message);
    return result.data;
  }

  Future<BridgeReply> startVoice() => _invoke('startVoice');
  Future<BridgeReply> stopVoice() => _invoke('stopVoice');
  Future<BridgeReply> cancelVoice() => _invoke('cancelVoice');
  Future<BridgeReply> transcribeVoice() => _invoke('transcribeVoice');
  static const chatChannel = EventChannel('app.taiji/chat.v1');
  static final _chatEvents = platformEvents(chatChannel.name);
  static int _chatSequence = 0;
  Future<BridgeReply> cloudChat(
    String text, {
    List<Map<String, String>> history = const [],
    bool voice = false,
    String context = '',
    String purpose = 'chat',
    void Function(String fragment)? onPartial,
  }) async {
    final id = 'chat-${++_chatSequence}';
    final subscription = onPartial == null
        ? null
        : _chatEvents.listen((event) {
            final data = event as Map;
            if (data['id'] == id && data['text'] is String) {
              onPartial(data['text'] as String);
            }
          });
    try {
      return await _invoke('cloudChat', {
        'text': text,
        'voice': voice,
        if (context.isNotEmpty) 'context': context,
        if (purpose != 'chat') 'purpose': purpose,
        if (onPartial != null) 'stream_id': id,
        if (history.isNotEmpty) 'history': history,
      });
    } finally {
      await subscription?.cancel();
    }
  }

  Future<void> recordVoiceLatency(Map<String, int> values) async {
    await _invoke('voiceLatency', values);
  }

  Future<BridgeReply> cancelCloudChat() => _invoke('cancelCloudChat');
  Future<BridgeReply> disconnectVoice() => _invoke('disconnectVoice');
  Future<BridgeReply> appInfo() => _invoke('appInfo');
  Future<BridgeReply> webSyncStatus() => _invoke('webSyncStatus');
  Future<BridgeReply> webSyncSnapshot() => _invoke('webSyncSnapshot');
  Future<BridgeReply> commitWebSync(Map<String, dynamic> payload) =>
      _invoke('commitWebSync', payload);
  Future<BridgeReply> stopCamera() => _invoke('stopCamera');
  Future<BridgeReply> speak(String text, double volume) =>
      _invoke('speak', {'text': text, 'volume': volume});
  Future<BridgeReply> speakCloud(String text, double volume) =>
      _invoke('speakCloud', {'text': text, 'volume': volume});
  static final _audioEvents = platformEvents(events.name);
  Stream<Map<String, dynamic>> get audioEvents => _audioEvents;
  Future<BridgeReply> audioStatus() => _invoke('audioStatus');
  Future<BridgeReply> music(String action, String trackId, double volume) =>
      _invoke('music', {
        'action': action,
        'track_id': trackId,
        'volume': volume,
      });
  Future<BridgeReply> reminderStatus() => _invoke('reminderStatus');
  Future<BridgeReply> stopSpeech() => _invoke('stopSpeech');
  Future<BridgeReply> export(String format, Map<String, dynamic> payload) =>
      _invoke('export', {'format': format, 'payload': payload});
  Future<BridgeReply> reminders({
    required bool enabled,
    required int hour,
    required int minute,
    bool quietEnabled = true,
    int quietStart = 1320,
    int quietEnd = 480,
  }) => _invoke('reminders', {
    'enabled': enabled,
    'hour': hour,
    'minute': minute,
    'quiet_enabled': quietEnabled,
    'quiet_start': quietStart,
    'quiet_end': quietEnd,
  });
  Future<BridgeReply> _invoke(
    String method, [
    Map<String, dynamic>? arguments,
  ]) async {
    try {
      final value = await invokePlatform(channel.name, method, arguments);
      return value == null
          ? const BridgeReply('error', '系统未返回结果')
          : BridgeReply.fromMap(Map<String, dynamic>.from(value as Map));
    } on PlatformException catch (error) {
      return BridgeReply('error', error.message ?? '系统功能失败');
    } on TypeError {
      return const BridgeReply('error', '系统返回了无效状态');
    } on MissingPluginException {
      return const BridgeReply('unavailable', '当前版本暂未接入此系统能力');
    }
  }
}
