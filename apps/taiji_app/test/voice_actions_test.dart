import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/domain/voice_actions.dart';

void main() {
  test('common course and training commands produce typed actions', () {
    expect(VoiceCommands.parse('打开昨天那节课')!.actions.single.kind, 'open');
    expect(VoiceCommands.parse('结束并保存')!.actions.single.kind, 'finish');
    expect(VoiceCommands.parse('收藏这节课并加入我的跟练')!.actions.map((a) => a.kind), [
      'favorite',
      'practice',
    ]);
    expect(VoiceCommands.parse('把音乐关掉')!.actions.single.kind, 'music_stop');
  });
  test(
    'negation, quoted instructions and explanatory questions never execute',
    () {
      for (final text in [
        '不要结束',
        '如果我说暂停会怎样',
        '刚才没有让你收藏',
        '“结束并保存”是什么意思',
        '怎么取消收藏',
        '我没有说暂停',
        '不要暂停然后结束',
        '不用停止音乐',
        '不需要收藏这节课',
        "'结束'",
        '不播放音乐',
        '不打开这节课',
        '不加入我的跟练',
        '可以取消收藏这节课吗',
      ]) {
        expect(VoiceCommands.parse(text), isNull, reason: text);
        expect(VoiceCommands.mayNeedModel(text), false, reason: text);
      }
      expect(VoiceCommands.parse('三轮都正常'), isNull);
    },
  );
  test(
    'clock parsing preserves ambiguous time and supports Chinese numerals',
    () {
      final a = VoiceCommands.parse('每天晚上八点半提醒我练习')!.actions.single;
      expect(a.params, containsPair('hour', 20));
      expect(a.params['minute'], 30);
      expect(
        VoiceCommands.parse('每天八点提醒我')!.actions.single.params['ambiguous_hour'],
        8,
      );
      expect(
        VoiceCommands.parse('每天23:15提醒我')!.actions.single.params['hour'],
        23,
      );
      expect(
        VoiceCommands.parse('每天晚上8:00提醒我')!.actions.single.params['hour'],
        20,
      );
      expect(
        VoiceCommands.parse('每天8:00提醒我')!
            .actions
            .single
            .params['ambiguous_hour'],
        8,
      );
      expect(
        VoiceCommands.parse('每天晚上十二点提醒我')!.actions.single.params['hour'],
        0,
      );
    },
  );
  test('weekly plan and short-course requests carry actual constraints', () {
    final a = VoiceCommands.parse('帮我安排这周，每周三次，每次十分钟')!.actions.single;
    expect(a.kind, 'plan');
    expect(a.params['count'], 3);
    expect(a.params['minutes'], 10);
    expect(a.params.containsKey('weekdays'), false);
    expect(
      VoiceCommands.parse('今天只有十分钟，帮我选课并进入准备')!.actions.single.kind,
      'recommend',
    );
  });
  test('confirmation and cancel are distinguished from ordinary chat', () {
    expect(VoiceCommands.parse('就这样安排')!.actions.single.kind, 'confirm');
    expect(VoiceCommands.parse('取消刚才的操作')!.actions.single.kind, 'cancel');
    expect(VoiceCommands.parse('生成本周报告并读给我听')!.actions.single.kind, 'report');
    expect(VoiceCommands.parse('比较这周和上周')!.actions.single.kind, 'compare');
  });
  test('model proposals are bounded and fail closed', () {
    expect(
      VoiceCommands.fromModel('{"actions":[{"kind":"pause","params":{}}]}')
          .actions
          .single
          .kind,
      'pause',
    );
    for (final text in [
      '{"actions":[{"kind":"delete","params":{}}]}',
      '{"actions":[{"kind":"reminder","params":{"hour":28}}]}',
      '{"actions":[{"kind":"open","params":{"upload":true}}]}',
      '{"actions":[]}',
      '{"actions":[{"kind":"plan","params":{"count":99}}]}',
    ]) {
      expect(() => VoiceCommands.fromModel(text), throwsFormatException);
    }
  });
}
