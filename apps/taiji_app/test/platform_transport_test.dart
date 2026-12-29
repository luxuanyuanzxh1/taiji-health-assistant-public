import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/platform/platform_transport.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'platform transport preserves native method arguments and return value',
    () async {
      const channel = MethodChannel('app.taiji/apple.v1');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (call) async => {
              'method': call.method,
              'session': (call.arguments as Map)['session_id'],
            },
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final result = await invokePlatform(channel.name, 'startCamera', {
        'session_id': 'practice-1',
      });
      expect(result, {'method': 'startCamera', 'session': 'practice-1'});
    },
  );
}
