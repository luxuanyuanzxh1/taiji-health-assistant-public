import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/daily_features_controller.dart';

import 'voice_input_flow_test.dart' show RecordingBridge;

void main() {
  test('only a speaking-to-idle event proves a playback completion', () async {
    final bridge = RecordingBridge();
    final daily = DailyFeaturesController(bridge);
    await daily.initialize();
    bridge.source.add({
      'type': 'speech_status',
      'status': 'idle',
      'sequence': 1,
    });
    await Future<void>.delayed(Duration.zero);
    expect(daily.speechCompletions, 0);
    bridge.source.add({
      'type': 'speech_status',
      'status': 'speaking',
      'sequence': 2,
    });
    bridge.source.add({
      'type': 'speech_status',
      'status': 'idle',
      'sequence': 3,
    });
    await Future<void>.delayed(Duration.zero);
    expect(daily.speechCompletions, 1);
    bridge.source.add({
      'type': 'speech_status',
      'status': 'idle',
      'sequence': 4,
    });
    await Future<void>.delayed(Duration.zero);
    expect(daily.speechCompletions, 1);
    daily.dispose();
    await bridge.voice.close();
    await bridge.source.close();
  });
}
