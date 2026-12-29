import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/domain/assistant_service.dart';
import 'package:taiji_app/data/app_store.dart';

import 'app_flow_test.dart' show MemoryPersistence;

void main() {
  test(
    'voice fragments arrive before completion and stop after cancellation',
    () async {
      final gate = Completer<Map<String, Object?>>();
      final received = <String>[];
      late void Function(String) fragment;
      final store = AppStore(
        MemoryPersistence(),
        assistantService: RemoteAssistantAdapter(
          transport: (_, _) async =>
              throw StateError('whole-reply transport selected'),
          progressTransport: (payload, cancellation, onPartial) {
            expect(payload['mode'], 'voice');
            fragment = onPartial;
            onPartial('你好。');
            return gate.future;
          },
        ),
      );
      await store.initialize();
      final pending = store.sendMessage(
        '合成测试',
        voice: true,
        onPartial: received.add,
      );
      await Future<void>.delayed(Duration.zero);
      expect(received, ['你好。']);
      expect(
        store.chat,
        isEmpty,
        reason: 'a fragment is not a completed saved answer',
      );
      store.cancelAssistant();
      fragment('迟到片段。');
      gate.complete({'text': '你好。迟到片段。'});
      expect(await pending, false);
      expect(received, ['你好。']);
      expect(store.chat, isEmpty);
    },
  );

  test('reports the actual connection failure without a local reply', () async {
    final service = RemoteAssistantAdapter(
      transport: (_, _) async => {'error': '这台设备尚未连接云服务，请先完成配对。'},
    );
    final result = await service.respond(
      const AssistantRequest('你好', ''),
      AssistantCancellation(),
    );
    expect(result.origin, AssistantOrigin.failed);
    expect(result.text, contains('尚未连接云服务'));
  });
  test('missing transport returns a failure, never a local answer', () async {
    final answer = await const RemoteAssistantAdapter().respond(
      const AssistantRequest('测试', '摘要'),
      AssistantCancellation(),
    );
    expect(answer.origin, AssistantOrigin.failed);
    expect(answer.text, contains('未连接'));
  });
  test(
    'authorized context is sent with text; invalid output fails',
    () async {
      final service = RemoteAssistantAdapter(
        transport: (p, c) async {
          expect(p, {'text': '合成短句', 'context': '批准的摘要'});
          return {'text': 42};
        },
      );
      final answer = await service.respond(
        const AssistantRequest('合成短句', '批准的摘要', remoteConsent: true),
        AssistantCancellation(),
      );
      expect(answer.origin, AssistantOrigin.failed);
    },
  );
  test(
    'timeout and caller cancellation notify the transport and never retry',
    () async {
      for (final timeout in [true, false]) {
        var calls = 0;
        final token = AssistantCancellation();
        AssistantCancellation? upstream;
        final service = RemoteAssistantAdapter(
          timeout: const Duration(milliseconds: 10),
          transport: (p, c) {
            calls++;
            upstream = c;
            return Completer<Map<String, Object?>>().future;
          },
        );
        final pending = service.respond(
          const AssistantRequest('测试', '摘要', remoteConsent: true),
          token,
        );
        if (!timeout) token.cancel();
        expect((await pending).origin, AssistantOrigin.failed);
        expect(token.cancelled, !timeout);
        expect(calls, 1);
        expect(upstream?.cancelled, true);
      }
    },
  );
  test('the injected service is used by the real message entry and cancelled answers cannot repopulate cleared data', () async {
    final gate = Completer<Map<String, Object?>>();
    var calls = 0;
    final store = AppStore(
      MemoryPersistence(),
      assistantService: RemoteAssistantAdapter(
        transport: (p, c) {
          calls++;
          return gate.future;
        },
      ),
    );
    await store.initialize();
    await store.chooseMode(store.mode);
    final pending = store.sendMessage(
      '合成短句',
      remoteConsent: true,
      authorizedSummary: '批准的摘要',
    );
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
    await store.clearLocal();
    gate.complete({'text': '迟到答案'});
    expect(await pending, false);
    expect(store.chat, isEmpty);
  });
  test('successful and timed-out injected answers are committed with the correct origin', () async {
    for (final timeout in [false, true]) {
      var calls = 0;
      final store = AppStore(
        MemoryPersistence(),
        assistantService: RemoteAssistantAdapter(
          timeout: const Duration(milliseconds: 5),
          transport: (p, c) {
            calls++;
            return timeout
                ? Completer<Map<String, Object?>>().future
                : Future.value({'text': '合成远程回执'});
          },
        ),
      );
      await store.initialize();
      await store.chooseMode(store.mode);
      expect(
        await store.sendMessage(
          '合成短句',
          remoteConsent: true,
          authorizedSummary: '合成摘要',
        ),
        true,
      );
      expect(store.chat.last['source'], timeout ? 'failed' : 'remote');
      expect(calls, 1);
    }
  });
}
