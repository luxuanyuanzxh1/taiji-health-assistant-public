import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/assistant_service.dart';
import 'package:taiji_app/domain/reply_display.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'course_training_store_test.dart' show ReferenceCamera;

void main() {
  setUpAll(() async {
    if (!const bool.fromEnvironment('TAIJI_UI_CAPTURE')) return;
    final font = FontLoader('PingFang SC')
      ..addFont(
        File(const String.fromEnvironment('TAIJI_UI_FONT'))
            .readAsBytes()
            .then(ByteData.sublistView),
      );
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await Future.wait([font.load(), icons.load()]);
  });
  test('removes formatting while keeping dates, punctuation and wording', () {
    expect(
      plainReply('**训练建议：**\n- 今天慢一点。\n- 2026-11-06，休息！'),
      '训练建议：\n今天慢一点。\n2026-11-06，休息！',
    );
    expect(plainReply('— 慢慢来，先休息。'), '— 慢慢来，先休息。');
  });

  testWidgets(
    'suggestions, plain reply, copying and reading stay interactive',
    (t) async {
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final store = AppStore(
        MemoryPersistence(),
        assistantService: RemoteAssistantAdapter(
          transport: (payload, cancellation) async => {
            'text': '**建议：**\n- 慢慢来。',
          },
        ),
      );
      await store.initialize();
      await store.chooseMode(store.mode);
      final bridge = ReferenceCamera();
      final captureKey = GlobalKey();
      if (const bool.fromEnvironment('TAIJI_UI_CAPTURE')) {
        t.view.physicalSize = const Size(393, 852);
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
      }
      await t.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: TaijiApp(store: store, bridge: bridge),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('tab-companion')));
      await t.pumpAndSettle();
      await t.tap(find.text('今天适合练什么？'));
      await t.pump();
      expect(
        t
            .widget<TextField>(find.byKey(const Key('chat-input')))
            .controller!
            .text,
        '今天适合练什么？',
      );
      expect(store.chat, isEmpty);
      await t.tap(find.byKey(const Key('send-message')));
      await t.pumpAndSettle();
      expect(find.text('建议：\n慢慢来。'), findsOneWidget);
      expect(find.text('MiniMax 联网回答'), findsNothing);
      expect(store.chat.last['text'], '**建议：**\n- 慢慢来。');
      if (const bool.fromEnvironment('TAIJI_UI_CAPTURE')) {
          t.testTextInput.hide();
        await t.pumpAndSettle();
        final boundary =
            captureKey.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        await t.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: 2);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final dir = Directory('../../reports/chat-polish-20261106');
          await dir.create(recursive: true);
          await File('${dir.path}/conversation.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await t.tap(find.byTooltip('复制回复'));
      await t.pump();
      expect(copied, '建议：\n慢慢来。');
      expect(find.byTooltip('朗读这段回复'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    },
  );
}
