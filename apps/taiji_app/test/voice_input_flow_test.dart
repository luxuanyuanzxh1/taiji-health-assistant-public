import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/features/pages.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;

class RecordingBridge extends TestBridge {
  final voice = StreamController<Map<String, dynamic>>.broadcast();
  @override
  Future<BridgeReply> stopSpeech() async => const BridgeReply('ok', '', {
    'speech_status': 'idle',
    'music_status': 'stopped',
  });
  int records = 0, uploads = 0;
  final actions = <String>[];
  @override
  Stream<Map<String, dynamic>> get voiceEvents => voice.stream;
  @override
  Future<BridgeReply> voiceStatus() async => const BridgeReply('ok', '', {
    'can_speak': true,
    'connected': true,
    'recording_status': 'idle',
  });
  @override
  Future<BridgeReply> startVoice() async {
    records++;
    voice.add({'status': 'recording'});
    return const BridgeReply('ok', '本机录音');
  }

  @override
  Future<BridgeReply> stopVoice() async {
    voice.add({'status': 'ready'});
    return const BridgeReply('ok', '未上传');
  }

  @override
  Future<BridgeReply> transcribeVoice() async {
    uploads++;
    voice.add({'status': 'idle'});
    return const BridgeReply('ok', '已转写', {'text': '查看方案'});
  }

  @override
  Future<BridgeReply> music(String action, String track, double volume) async {
    actions.add(action);
    return const BridgeReply('ok', '已确认');
  }
}

void main() {
  testWidgets('dictation displays sound level and fills editable text', (
    t,
  ) async {
    final s = AppStore(MemoryPersistence());
    await s.initialize();
    final b = RecordingBridge();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeaturePage(
            route: 'companion',
            store: s,
            bridge: b,
            open: (_) async {},
            start: () async {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('record-voice')));
    await t.pumpAndSettle();
    b.voice.add({'status': 'recording', 'level': .8});
    await t.pump();
    expect(find.byKey(const Key('dictation-waveform')), findsOneWidget);
    await t.tap(find.byKey(const Key('finish-dictation')));
    await t.pumpAndSettle();
    expect(b.uploads, 1);
    expect(s.chat, isEmpty);
    expect(
      t.widget<TextField>(find.byKey(const Key('chat-input'))).controller!.text,
      '查看方案',
    );
    await t.pumpWidget(const SizedBox());
    await b.source.close();
    await b.voice.close();
  });
  testWidgets('keyboard can open and dismiss by tapping outside', (t) async {
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    final bridge = RecordingBridge();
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
    await t.tap(find.byKey(const Key('chat-input')));
    await t.pump();
    expect(t.testTextInput.isVisible, isTrue);
    await t.tapAt(const Offset(5, 5));
    await t.pump();
    expect(t.testTextInput.isVisible, isFalse);
    await t.pumpWidget(const SizedBox());
    await bridge.voice.close();
    await bridge.source.close();
  });
  test('chat does not execute local music commands', () async {
    final s = AppStore(MemoryPersistence());
    await s.initialize();
    final b = RecordingBridge();
    await s.sendMessage('停止播放音乐', bridge: b);
    expect(b.actions, isEmpty);
    expect(s.chat.last['source'], 'failed');
    await s.sendMessage('训练时头晕', bridge: b);
    expect(b.actions, isEmpty);
    expect(s.chat.last['source'], 'failed');
    await b.source.close();
    await b.voice.close();
  });
  testWidgets('chat input remains visible with long history and keyboard', (
    t,
  ) async {
    t.view.physicalSize = const Size(375, 812);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final p = MemoryPersistence();
    await p.save('healthkit', {
      'chat': List.generate(
        60,
        (i) => {'role': i.isEven ? 'user' : 'assistant', 'text': '合成对话 $i'},
      ),
    });
    final s = AppStore(p);
    await s.initialize();
    final b = RecordingBridge();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeaturePage(
            route: 'companion',
            store: s,
            bridge: b,
            open: (_) async {},
            start: () async {},
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byKey(const Key('chat-input')).hitTestable(), findsOneWidget);
    await t.showKeyboard(find.byKey(const Key('chat-input')));
    t.view.viewInsets = const FakeViewPadding(bottom: 280);
    await t.pumpAndSettle();
    expect(find.byKey(const Key('voice-chat')).hitTestable(), findsOneWidget);
    await t.enterText(find.byKey(const Key('chat-input')), '你好');
    await t.pump();
    expect(find.byKey(const Key('send-message')).hitTestable(), findsOneWidget);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await b.source.close();
    await b.voice.close();
  });
}
