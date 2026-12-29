import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taiji_app/data/apple_bridge.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  const enabled = bool.fromEnvironment('RUN_TTS_FIXTURE');
  if (!enabled) return;
  final bridge = AppleBridge();

  setUpAll(() async {
    final client = HttpClient()..findProxy = (_) => 'DIRECT';
    try {
      final request = await client.getUrl(
        Uri.parse('http://localhost:8766/health'),
      );
      final response = await request.close();
      final body = jsonDecode(await utf8.decoder.bind(response).join());
      expect(
        body['fixture_only'],
        true,
        reason: 'Never run fixture tests against a paid relay',
      );
    } finally {
      client.close(force: true);
    }
  });

  testWidgets('fixture MP3 actually plays alongside music and stops', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: SizedBox()));
    expect((await bridge.music('play', 'tea', 0.4)).ok, true);
    final response = await bridge.speakCloud('fixture-success', 0.5);
    expect(response.ok, true, reason: response.message);
    final state = (await bridge.audioStatus()).data;
    expect(state['speech_status'], 'speaking');
    expect(state['music_status'], 'playing');
    final stopped = await bridge.stopSpeech();
    expect(stopped.ok, true);
    expect(stopped.data['speech_status'], 'idle');
    await bridge.music('stop', 'tea', 0.4);
  });

  testWidgets('generation cancelled before late MP3 cannot restart', (
    tester,
  ) async {
    final pending = bridge.speakCloud('fixture-delay', 0.4);
    for (var i = 0; i < 30; i++) {
      if ((await bridge.audioStatus()).data['speech_status'] == 'generating') {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect((await bridge.audioStatus()).data['speech_status'], 'generating');
    expect((await bridge.stopSpeech()).ok, true);
    expect((await pending).status, 'cancelled');
    await Future<void>.delayed(const Duration(seconds: 5));
    expect((await bridge.audioStatus()).data['speech_status'], 'idle');
  });

  testWidgets('provider failure stays idle and local speech remains usable', (
    tester,
  ) async {
    final failed = await bridge.speakCloud('fixture-error', 0.4);
    expect(failed.ok, false);
    expect(failed.message, '合成测试错误');
    expect((await bridge.audioStatus()).data['speech_status'], 'idle');
    expect((await bridge.speak('这是不含私人信息的本机朗读测试。', 0.4)).ok, true);
    var started = false;
    for (var i = 0; i < 30; i++) {
      if ((await bridge.audioStatus()).data['speech_status'] == 'speaking') {
        started = true;
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(started, true);
    expect((await bridge.stopSpeech()).data['speech_status'], 'idle');
  });
}
