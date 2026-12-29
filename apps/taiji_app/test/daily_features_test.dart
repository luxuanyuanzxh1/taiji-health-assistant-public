import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/features/pages.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;

void main() {
  testWidgets(
    'stream failure is visible and refresh uses actual audio status',
    (tester) async {
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      final bridge = TestBridge();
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
      await tester.ensureVisible(find.byKey(const Key('sound-settings')));
      await tester.tap(find.byKey(const Key('sound-settings')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('music-panel')));
      await tester.tap(find.byKey(const Key('music-panel')));
      await tester.pumpAndSettle();
      bridge.source.add({
        'type': 'speech_status',
        'status': 'speaking',
        'sequence': 1,
      });
      bridge.source.add({
        'type': 'music_status',
        'status': 'playing',
        'track_id': 'tea',
        'sequence': 2,
      });
      await tester.pumpAndSettle();
      expect(find.text('系统正在朗读'), findsOneWidget);
      expect(find.text('音景状态：播放中'), findsOneWidget);
      bridge.source.addError(StateError('synthetic audio error'));
      await tester.pumpAndSettle();
      expect(find.text('系统音频状态更新失败，请重新查询'), findsOneWidget);
      expect(find.text('系统正在朗读'), findsNothing);
      expect(find.text('音景状态：播放中'), findsNothing);
      final refresh = find.byKey(const Key('audio-status-refresh'));
      await tester.ensureVisible(refresh);
      bridge.audioReply = const BridgeReply('error', '合成查询失败');
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.textContaining('合成查询失败'), findsOneWidget);
      expect(find.text('系统正在朗读'), findsNothing);
      bridge.audioReply = const BridgeReply('ok', '', {
        'speech_status': 'idle',
        'music_status': 'paused',
        'track_id': 'tea',
        'position_seconds': 2.0,
      });
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.textContaining('合成查询失败'), findsNothing);
      expect(find.text('当前未朗读'), findsOneWidget);
      expect(find.text('音景状态：已暂停'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await bridge.source.close();
    },
  );
  testWidgets('companion exposes real local soundscape controls', (
    tester,
  ) async {
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeaturePage(
            route: 'companion',
            store: store,
            bridge: AppleBridge(),
            open: (_) async {},
            start: () async {},
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.byKey(const Key('sound-settings')));
    await tester.tap(find.byKey(const Key('sound-settings')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('music-panel')));
    await tester.tap(find.byKey(const Key('music-panel')));
    await tester.pumpAndSettle();
    expect(find.text('本地音景'), findsOneWidget);
    expect(find.byKey(const Key('music-play')), findsOneWidget);
  });
  testWidgets('failed local read disables complete export until retry', (
    tester,
  ) async {
    final store = AppStore(ReadFailurePersistence());
    await store.initialize();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FeaturePage(
            route: 'privacy',
            store: store,
            bridge: AppleBridge(),
            open: (_) async {},
            start: () async {},
          ),
        ),
      ),
    );
    expect(
      (tester.widget<OutlinedButton>(find.byKey(const Key('export-json'))))
          .onPressed,
      isNull,
    );
    expect(
      (tester.widget<OutlinedButton>(find.byKey(const Key('export-csv'))))
          .onPressed,
      isNull,
    );
    expect(find.textContaining('请先重试读取再导出'), findsOneWidget);
  });
  test('unconnected chat reports failure without claiming playback', () async {
    final store = AppStore(MemoryPersistence());
    await store.initialize();
    await store.sendMessage('播放沏茶音乐');
    expect(store.chat.last['source'], 'failed');
    expect(store.chat.last['text'], isNot(contains('已播放')));
  });
}

class ReadFailurePersistence extends MemoryPersistence {
  @override
  Future<Map<String, dynamic>?> load(String mode) async =>
      throw StateError('synthetic read failure');
}
