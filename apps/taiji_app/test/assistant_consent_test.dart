import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/assistant_service.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;

void main() {
  testWidgets('message entry sends directly without a confirmation dialog', (
    t,
  ) async {
    var calls = 0;
    Map<String, String>? payload;
    final s = AppStore(
      MemoryPersistence(),
      assistantService: RemoteAssistantAdapter(
        transport: (p, c) async {
          calls++;
          payload = p;
          return {'text': '合成服务回复'};
        },
      ),
    );
    await s.initialize();
    await s.chooseMode(s.mode);
    await t.pumpWidget(TaijiApp(store: s, bridge: TestBridge()));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-companion')));
    await t.pumpAndSettle();
    Future<void> send(String text) async {
      await t.enterText(find.byKey(const Key('chat-input')), text);
      await t.pump();
      await t.tap(find.byKey(const Key('send-message')));
      await t.pumpAndSettle();
    }

    await send('合成短句');
    expect(find.text('确认联网回答'), findsNothing);
    expect(calls, 1);
    expect(payload, {'text': '合成短句'});
    expect(s.chat.last['source'], 'remote');
    expect(find.text('MiniMax 联网回答'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump();
  });
  testWidgets('sent text appears immediately while reply is pending', (
    t,
  ) async {
    final response = Completer<Map<String, Object?>>();
    final store = AppStore(
      MemoryPersistence(),
      assistantService: RemoteAssistantAdapter(
        transport: (_, _) => response.future,
      ),
    );
    await store.initialize();
    await store.chooseMode(store.mode);
    await t.pumpWidget(TaijiApp(store: store, bridge: TestBridge()));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-companion')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('chat-input')), '先显示这句话');
    await t.pump();
    await t.tap(find.byKey(const Key('send-message')));
    await t.pump();
    expect(find.text('先显示这句话'), findsOneWidget);
    expect(
      t.widget<TextField>(find.byKey(const Key('chat-input'))).controller!.text,
      isEmpty,
    );
    expect(store.chat, isEmpty);
    response.complete({'text': '收到了'});
    await t.pumpAndSettle();
    expect(find.text('先显示这句话'), findsOneWidget);
    expect(find.text('收到了'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}
