import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/features/pages.dart';
import 'package:taiji_app/domain/assistant_service.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'voice_input_flow_test.dart' show RecordingBridge;

class TrainingAutomationBridge extends RecordingBridge {
  final modeCalls = <bool>[];
  int previews = 0;
  @override
  Future<BridgeReply> trainingVoiceMode(bool enabled) async {
    modeCalls.add(enabled);
    return BridgeReply('ok', '', {'enabled': enabled});
  }

  @override
  Future<BridgeReply> startCamera(String id) async {
    previews++;
    return const BridgeReply('ok', '');
  }

  @override
  Future<BridgeReply> prepareCourseVideo(String id) async =>
      const BridgeReply('ok', '');
  @override
  Future<BridgeReply> stopCamera() async => const BridgeReply('ok', '');
  @override
  Future<BridgeReply> transcribeVoice() async {
    voice.add({'status': 'idle'});
    return const BridgeReply('ok', '', {'text': '收藏这节课'});
  }

  @override
  Future<BridgeReply> speak(String text, double volume) async {
    source.add({
      'type': 'speech_status',
      'status': 'speaking',
      'sequence': 100,
    });
    source.add({'type': 'speech_status', 'status': 'idle', 'sequence': 101});
    return const BridgeReply('ok', '');
  }
}

class ReportVoiceBridge extends RecordingBridge {
  int sequence = 0;
  final spoken = <String>[];
  @override
  Future<BridgeReply> transcribeVoice() async {
    voice.add({'status': 'idle'});
    return const BridgeReply('ok', '', {'text': '生成本周报告并读给我听'});
  }

  @override
  Future<BridgeReply> speakCloud(String text, double volume) async {
    spoken.add(text);
    source.add({
      'type': 'speech_status',
      'status': 'speaking',
      'sequence': ++sequence,
    });
    return const BridgeReply('ok', '');
  }

  @override
  Future<BridgeReply> stopSpeech() async {
    source.add({
      'type': 'speech_status',
      'status': 'idle',
      'sequence': ++sequence,
    });
    return const BridgeReply('ok', '', {
      'speech_status': 'idle',
      'music_status': 'stopped',
    });
  }
}

class GeneratingReportVoiceBridge extends ReportVoiceBridge {
  final pending = Completer<BridgeReply>();
  bool generating = false;
  @override
  Future<BridgeReply> speakCloud(String text, double volume) {
    generating = true;
    spoken.add(text);
    source.add({
      'type': 'speech_status',
      'status': 'generating',
      'sequence': ++sequence,
    });
    return pending.future;
  }

  @override
  Future<BridgeReply> stopSpeech() async {
    if (generating && !pending.isCompleted) {
      pending.complete(const BridgeReply('cancelled', '用户停止'));
    }
    return super.stopSpeech();
  }
}

void main() {
  testWidgets(
    'covered preparation never reopens the camera on foreground return',
    (t) async {
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      store.practiceCourseId = '015';
      final bridge = TrainingAutomationBridge();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'prepare',
              store: store,
              bridge: bridge,
              open: (_) async {},
              start: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(bridge.previews, 1);
      Navigator.of(t.element(find.byType(FeaturePage))).push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('训练结果')),
        ),
      );
      await t.pumpAndSettle();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pumpAndSettle();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(bridge.previews, 1);
      await t.pumpWidget(const SizedBox());
      store.dispose();
      await bridge.source.close();
      await bridge.voice.close();
    },
  );
  for (final generating in [false, true]) {
    testWidgets(
      'stopping a multi-sentence weekly report cancels every queued sentence and resumes listening (generating=$generating)',
      (t) async {
        final disk = MemoryPersistence();
        disk.values['healthkit'] = {
          'fitnessEnabled': true,
          'personalizationEnabled': true,
        };
        final store = AppStore(
          disk,
          assistantService: RemoteAssistantAdapter(
            transport: (_, _) async => {'text': '第一条报告内容。第二条报告内容。第三条报告内容。'},
          ),
        );
        await store.initialize();
        final bridge = generating
            ? GeneratingReportVoiceBridge()
            : ReportVoiceBridge();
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
        expect(bridge.spoken, hasLength(1));
        await t.tap(find.byKey(const Key('voice-stop-reply')));
        await t.pumpAndSettle();
        await t.pump(const Duration(milliseconds: 200));
        await t.pumpAndSettle();
        expect(bridge.spoken, hasLength(1));
        expect(bridge.records, greaterThanOrEqualTo(2));
        await t.pumpWidget(const SizedBox());
        store.dispose();
        await bridge.source.close();
        await bridge.voice.close();
      },
    );
  }
  testWidgets(
    'weekly plan route previews before saving and exposes actual course start',
    (t) async {
      final store = AppStore(
        MemoryPersistence(),
        clock: () => DateTime(2026, 11, 6),
      );
      await store.initialize();
      store.fitnessCourses = [
        {'id': '001', 'title': '起势基础', 'seconds': 500},
      ];
      final bridge = TrainingAutomationBridge();
      final routes = <String>[];
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'weekly-plan',
              store: store,
              bridge: bridge,
              open: (r) async {
                routes.add(r);
              },
              start: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('本周训练'), findsWidgets);
      await t.tap(find.byKey(const Key('plan-generate')));
      await t.pumpAndSettle();
      expect(store.weekPlan, isNull);
      await t.ensureVisible(find.byKey(const Key('plan-save')));
      await t.tap(find.byKey(const Key('plan-save')));
      await t.pumpAndSettle();
      expect(store.weekPlan!['entries'], hasLength(3));
      await t.ensureVisible(
        find.byKey(const ValueKey('plan-course-2026-11-06')),
      );
      await t.tap(find.byKey(const ValueKey('plan-course-2026-11-06')));
      await t.pumpAndSettle();
      expect(routes, ['course:001']);
      await t.pumpWidget(const SizedBox());
      store.dispose();
      await bridge.source.close();
      await bridge.voice.close();
    },
  );
  testWidgets(
    'training mic uses real voice loop and local receipt; background does not auto resume',
    (t) async {
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      store.practiceCourseId = '001';
      store.fitnessCourses = [
        {'id': '001', 'title': '起势基础', 'seconds': 500},
      ];
      final bridge = TrainingAutomationBridge();
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FeaturePage(
              route: 'prepare',
              store: store,
              bridge: bridge,
              open: (_) async {},
              start: () async {},
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('training-voice-control')));
      await t.pumpAndSettle();
      expect(bridge.modeCalls.last, true);
      expect(bridge.records, 1);
      bridge.voice.add({'status': 'ready'});
      await t.pumpAndSettle();
      expect(store.courseNumbers(favorites: true), {1});
      final before = bridge.records;
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await t.pumpAndSettle();
      t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await t.pumpAndSettle();
      expect(bridge.records, before);
      expect(bridge.modeCalls.last, false);
      await t.pumpWidget(const SizedBox());
      store.dispose();
      await bridge.source.close();
      await bridge.voice.close();
    },
  );
}
