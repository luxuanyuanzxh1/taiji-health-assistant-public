import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/daily_features_controller.dart';
import 'package:taiji_app/features/pages.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;

class VoiceBridge extends TestBridge {
  @override
  Future<BridgeReply> voiceStatus() async =>
      const BridgeReply('ok', '', {'can_speak': true, 'connected': false});
  int cloudCalls = 0;
  String? cloudText;
  @override
  Future<BridgeReply> stopSpeech() async => const BridgeReply('ok', '', {
    'speech_status': 'idle',
    'music_status': 'stopped',
  });
  @override
  Future<BridgeReply> speakCloud(String text, double volume) async {
    cloudCalls++;
    cloudText = text;
    return const BridgeReply('error', '未连接本机语音中转');
  }
}

void main() {
  test('cloud dispatch and generating event do not claim playback', () async {
    final bridge = VoiceBridge();
    final controller = DailyFeaturesController(bridge);
    await controller.initialize();
    await controller.speak('非私人短句', 0.5);
    expect(bridge.cloudCalls, 0);
    expect((await controller.speak('非私人短句', 0.5, cloud: true)).ok, false);
    expect(bridge.cloudText, '非私人短句');
    bridge.source.add({
      'type': 'speech_status',
      'status': 'generating',
      'sequence': 1,
    });
    await Future<void>.delayed(Duration.zero);
    expect(controller.speechStatus, 'generating');
    controller.dispose();
    await bridge.source.close();
  });

  testWidgets(
    'cloud selection needs consent and sample sends only fixed text',
    (tester) async {
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      final bridge = VoiceBridge();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'companion',
              store: store,
              bridge: bridge,
              open: (_) async {},
              start: () async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(bridge.cloudCalls, 0);
      await tester.ensureVisible(find.byKey(const Key('sound-settings')));
      await tester.tap(find.byKey(const Key('sound-settings')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('cloud-voice-select')));
      await tester.tap(find.byKey(const Key('cloud-voice-select')));
      await tester.pumpAndSettle();
      expect(find.textContaining('发送给 MiniMax'), findsOneWidget);
      await tester.tap(find.text('暂不启用'));
      await tester.pumpAndSettle();
      expect(bridge.cloudCalls, 0);
      expect(find.byKey(const Key('cloud-voice-preview')), findsNothing);
      await tester.tap(find.byKey(const Key('cloud-voice-select')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('同意并启用'));
      await tester.pumpAndSettle();
      expect(bridge.cloudCalls, 0);
      await tester.tap(find.byKey(const Key('cloud-voice-preview')));
      await tester.pumpAndSettle();
      expect(bridge.cloudCalls, 1);
      expect(bridge.cloudText, '慢慢来，不用着急。放松肩膀，轻轻呼吸。我会陪你一起，找到舒服的节奏。');
      expect(find.text('未连接本机语音中转'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
      await bridge.source.close();
    },
  );
}
