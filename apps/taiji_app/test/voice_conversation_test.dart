import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/domain.dart';
import 'package:taiji_app/features/pages.dart';
import 'package:taiji_app/features/visuals.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'voice_input_flow_test.dart' show RecordingBridge;

class ConversationalBridge extends RecordingBridge {
  String? spoken;
  int sequence = 0;
  @override
  Future<BridgeReply> speakCloud(String text, double volume) async {
    spoken = text;
    source.add({
      'type': 'speech_status',
      'status': 'speaking',
      'sequence': ++sequence,
    });
    return const BridgeReply('ok', '');
  }
}

class SlowTranscription extends RecordingBridge {
  final pending = Completer<BridgeReply>();
  int cancellations = 0;
  @override
  Future<BridgeReply> transcribeVoice() => pending.future;
  @override
  Future<BridgeReply> cancelVoice() async {
    cancellations++;
    return const BridgeReply('ok', '');
  }
}

void main() {
  testWidgets(
    'voice starts first sentence while model reply is still pending',
    (t) async {
      final bridge = ConversationalBridge();
      final gate = Completer<Map<String, Object?>>();
      final store = AppStore(
        MemoryPersistence(),
        assistantService: RemoteAssistantAdapter(
          transport: (_, _) async => throw StateError('not streaming'),
          progressTransport: (_, _, onPartial) {
            onPartial('你好。');
            return gate.future;
          },
        ),
      );
      await store.initialize();
      await t.pumpWidget(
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
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('voice-chat')));
      await t.pumpAndSettle();
      bridge.voice.add({'status': 'ready'});
      await t.pumpAndSettle();
      expect(store.assistantBusy, true);
      expect(store.chat, isEmpty);
      expect(bridge.spoken, '你好。');
      await t.tap(find.byKey(const Key('voice-end')));
      await t.pumpAndSettle();
      gate.complete({'text': '你好。后面的话。'});
      await t.pumpAndSettle();
      expect(bridge.spoken, '你好。');
      expect(store.chat, isEmpty);
      await t.pumpWidget(const SizedBox());
      await bridge.voice.close();
      await bridge.source.close();
    },
  );

  for (final failure in {
    'input_unavailable': '没有收到麦克风信号',
    'detection_failed': '人声检测暂不可用',
  }.entries) {
    testWidgets('${failure.key} pauses without upload and can retry', (
      t,
    ) async {
      final bridge = RecordingBridge();
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      await t.pumpWidget(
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
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('voice-chat')));
      await t.pumpAndSettle();
      bridge.voice.add({'status': failure.key});
      await t.pumpAndSettle();
      expect(find.textContaining(failure.value), findsOneWidget);
      expect(bridge.records, 1);
      expect(bridge.uploads, 0);
      await t.tap(find.byKey(const Key('voice-mute')));
      await t.pumpAndSettle();
      expect(bridge.records, 2);
      expect(find.text('正在聆听'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
      await bridge.voice.close();
      await bridge.source.close();
    });
  }
  testWidgets(
    'conversation resumes listening after silence and stops on exit',
    (t) async {
      final bridge = RecordingBridge();
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      await t.pumpWidget(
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
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('voice-chat')));
      await t.pumpAndSettle();
      expect(bridge.records, 1);
      bridge.voice.add({'status': 'quiet'});
      await t.pumpAndSettle();
      expect(bridge.records, 2);
      expect(bridge.uploads, 0);
      await t.tap(find.byKey(const Key('voice-end')));
      await t.pumpAndSettle();
      bridge.voice.add({'status': 'quiet'});
      await t.pumpAndSettle();
      expect(bridge.records, 2);
      await t.pumpWidget(const SizedBox());
      await bridge.voice.close();
      await bridge.source.close();
    },
  );
  testWidgets('voice conversation opens a sound-reactive view and exits', (
    t,
  ) async {
    final bridge = RecordingBridge();
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    await t.pumpWidget(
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
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('voice-chat')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('voice-orb')), findsOneWidget);
    expect(find.byType(TaijiMark), findsOneWidget);
    final restingPosition = t.getTopLeft(find.byKey(const Key('voice-orb')));
    bridge.voice.add({'status': 'recording', 'level': .8});
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(
      t.widget<AnimatedScale>(find.byKey(const Key('voice-orb-scale'))).scale,
      greaterThan(1),
    );
    expect(
      t.getTopLeft(find.byKey(const Key('voice-orb'))).dx,
      lessThan(restingPosition.dx),
      reason: '音量变化必须改变屏幕上图形的位置，而不只是更新参数',
    );
    bridge.voice.add({'status': 'recording', 'level': 0.0});
    await t.pump();
    await t.pump();
    await t.pump(const Duration(milliseconds: 120));
    expect(
      t.getTopLeft(find.byKey(const Key('voice-orb'))).dx,
      closeTo(restingPosition.dx, .01),
    );
    await t.tap(find.byKey(const Key('voice-end')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('chat-input')), findsOneWidget);
    await t.pumpWidget(const SizedBox());
    await bridge.voice.close();
    await bridge.source.close();
  });
  testWidgets('a stuck transcription times out and offers retry', (t) async {
    final bridge = SlowTranscription();
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    await t.pumpWidget(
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
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('voice-chat')));
    await t.tap(find.byKey(const Key('voice-chat')));
    await t.pumpAndSettle();
    bridge.voice.add({'status': 'ready'});
    await t.pump();
    expect(bridge.records, 1);
    await t.pump(const Duration(seconds: 31));
    await t.pump();
    expect(find.textContaining('语音识别超时'), findsWidgets);
    expect(find.byKey(const Key('voice-end')), findsOneWidget);
    expect(bridge.cancellations, greaterThan(0));
    await t.pumpWidget(const SizedBox());
    await bridge.voice.close();
    await bridge.source.close();
  });
  testWidgets('voice chat sends the transcript and reads the reply', (t) async {
    final bridge = ConversationalBridge();
    final payloads = <Map<String, String>>[];
    final store = AppStore(
      MemoryPersistence(),
      assistantService: RemoteAssistantAdapter(
        transport: (payload, _) async {
          payloads.add(payload);
          return {'text': '慢慢练习'};
        },
      ),
    );
    await store.initialize();
    await t.pumpWidget(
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
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('voice-chat')));
    await t.tap(find.byKey(const Key('voice-chat')));
    await t.pumpAndSettle();
    expect(bridge.records, 1);
    expect(bridge.uploads, 0);
    bridge.voice.add({'status': 'ready'});
    await t.pumpAndSettle();
    expect(bridge.uploads, 1);
    expect(store.chat.last['text'], '慢慢练习');
    expect(bridge.spoken, '慢慢练习');
    bridge.source.add({
      'type': 'speech_status',
      'status': 'idle',
      'sequence': ++bridge.sequence,
    });
    await t.pumpAndSettle();
    expect(bridge.records, 2, reason: '回复播放结束后继续聆听');
    bridge.voice.add({'status': 'ready'});
    await t.pumpAndSettle();
    expect(payloads, hasLength(2));
    expect(jsonDecode(payloads.last['history']!), [
      {'role': 'user', 'content': '查看方案'},
      {'role': 'assistant', 'content': '慢慢练习'},
    ]);
    await t.tap(find.byKey(const Key('voice-end')));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
    await bridge.voice.close();
    await bridge.source.close();
  });
}
