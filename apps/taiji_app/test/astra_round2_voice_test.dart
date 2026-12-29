import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/features/pages.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'astra_round2_training_test.dart' show GateSave;
import 'voice_input_flow_test.dart' show RecordingBridge;

class DelayedVoice extends RecordingBridge {
  final stopGate = Completer<BridgeReply>();
  @override
  Future<BridgeReply> stopSpeech() => stopGate.future;
}

class DelayedTranscript extends RecordingBridge {
  final gate = Completer<BridgeReply>();
  @override
  Future<BridgeReply> transcribeVoice() => gate.future;
}

class LateRecord extends RecordingBridge {
  final first = Completer<BridgeReply>();
  bool running = false;
  @override
  Future<BridgeReply> startVoice() async {
    records++;
    if (records == 1) return first.future;
    running = true;
    voice.add({'status': 'recording'});
    return const BridgeReply('ok', '');
  }

  @override
  Future<BridgeReply> cancelVoice() async {
    running = false;
    return const BridgeReply('ok', '');
  }
}

Widget page(AppStore s, AppleBridge b) => MaterialApp(
  home: Scaffold(
    body: FeaturePage(
      route: 'companion',
      store: s,
      bridge: b,
      open: (_) async {},
      start: () async {},
    ),
  ),
);
void main() {
  testWidgets('obsolete start receipt cannot cancel newer recording', (
    t,
  ) async {
    final s = AppStore(MemoryPersistence());
    await s.initialize();
    final b = LateRecord();
    await t.pumpWidget(page(s, b));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('record-voice')));
    await t.pump();
    await t.pumpWidget(const MaterialApp(home: Text('away')));
    await t.pumpAndSettle();
    await t.pumpWidget(page(s, b));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('record-voice')));
    await t.pumpAndSettle();
    expect(b.running, true);
    b.first.complete(const BridgeReply('cancelled', '旧请求已取消'));
    await t.pumpAndSettle();
    expect(b.running, true);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('sending old draft cannot erase text entered during save', (
    t,
  ) async {
    final p = GateSave();
    final s = AppStore(p);
    await s.initialize();
    final b = RecordingBridge();
    await t.pumpWidget(page(s, b));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('chat-input')), '查看方案');
    p.gate = Completer<void>();
    await t.pump();
    await t.tap(find.byKey(const Key('send-message')));
    await t.pump();
    await t.enterText(find.byKey(const Key('chat-input')), '下一条草稿');
    p.gate!.complete();
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byKey(const Key('chat-input'))).controller!.text,
      '下一条草稿',
    );
    await t.pumpWidget(const SizedBox());
  });
  testWidgets(
    'leaving while audio preflight is pending cannot start microphone',
    (t) async {
      final s = AppStore(MemoryPersistence());
      await s.initialize();
      final b = DelayedVoice();
      await t.pumpWidget(page(s, b));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('record-voice')));
      await t.pump();
      await t.pumpWidget(const MaterialApp(home: Text('left')));
      b.stopGate.complete(const BridgeReply('ok', ''));
      await t.pumpAndSettle();
      expect(b.records, 0);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('late transcript is appended without erasing an edited draft', (
    t,
  ) async {
    final s = AppStore(MemoryPersistence());
    await s.initialize();
    final b = DelayedTranscript();
    await t.pumpWidget(page(s, b));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('record-voice')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('finish-dictation')));
    await t.pump();
    await t.enterText(find.byKey(const Key('chat-input')), '新的草稿');
    b.gate.complete(const BridgeReply('ok', '已转写', {'text': '晚到的转写'}));
    await t.pumpAndSettle();
    expect(
      t.widget<TextField>(find.byKey(const Key('chat-input'))).controller!.text,
      '新的草稿 晚到的转写',
    );
    expect(s.chat, isEmpty);
  });
}
