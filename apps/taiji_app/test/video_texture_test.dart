import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/features/camera_preview.dart';

void main() {
  testWidgets('iPhone video textures leave overlaid controls tappable', (
    t,
  ) async {
    const channel = MethodChannel('app.taiji/apple.v1');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      expect(call.method, 'videoTextures');
      return {
        'status': 'ok',
        'data': {'camera': 31, 'course': 32},
      };
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    var starts = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              const Positioned.fill(
                child: CameraPreview(points: {}, fullScreen: true),
              ),
              const Positioned(
                top: 10,
                right: 10,
                width: 148,
                height: 111,
                child: CourseVideoPreview(),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: FilledButton(
                  onPressed: () => starts++,
                  child: const Text('开始'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(UiKitView), findsNothing);
    expect(
      t
          .widgetList<Texture>(find.byType(Texture))
          .map((v) => v.textureId)
          .toSet(),
      {31, 32},
    );
    await t.tap(find.text('开始'));
    expect(starts, 1);
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}
