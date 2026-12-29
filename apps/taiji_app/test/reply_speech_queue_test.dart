import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/domain/reply_speech_queue.dart';

void main() {
  test(
    'first sentence starts before the complete model reply arrives',
    () async {
      final played = <String>[];
      final first = Completer<void>();
      final q = ReplySpeechQueue((text) async {
        played.add(text);
        if (played.length == 1) await first.future;
      });
      q.add('你好。');
      await Future<void>.delayed(Duration.zero);
      expect(played, ['你好。']);
      q.add('我们慢慢开始。还有一句');
      final done = q.finish();
      await Future<void>.delayed(Duration.zero);
      expect(played, ['你好。']);
      first.complete();
      await done;
      expect(played, ['你好。', '我们慢慢开始。', '还有一句']);
    },
  );

  test(
    'cancellation never starts queued speech or a late stream fragment',
    () async {
      final played = <String>[];
      final gate = Completer<void>();
      final q = ReplySpeechQueue((text) async {
        played.add(text);
        await gate.future;
      });
      q.add('第一句。第二句。');
      await Future<void>.delayed(Duration.zero);
      q.cancel();
      q.add('迟到的句子。');
      gate.complete();
      await q.finish();
      expect(played, ['第一句。']);
    },
  );

  test('speech failure is surfaced and stops remaining requests', () async {
    var calls = 0;
    final q = ReplySpeechQueue((_) async {
      calls++;
      throw StateError('synthetic transport failure');
    });
    q.add('第一句。第二句。');
    await Future<void>.delayed(Duration.zero);
    await expectLater(q.finish(), throwsStateError);
    expect(calls, 1);
  });

  test('long replies are split without losing unicode or text', () async {
    final chunks = <String>[];
    final q = ReplySpeechQueue((text) async => chunks.add(text));
    final text = List.filled(230, '🙂').join();
    q.add(text);
    await q.finish();
    expect(chunks.join(), text);
    expect(chunks.every((s) => s.runes.length <= 120), true);
  });
}
