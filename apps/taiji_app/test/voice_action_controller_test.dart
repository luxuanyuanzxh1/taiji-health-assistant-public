import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/daily_features_controller.dart';
import 'package:taiji_app/data/voice_action_controller.dart';
import 'package:taiji_app/domain/assistant_service.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;

class ActionBridge extends TestBridge {
  Map<String, dynamic> reminder = {
    'enabled': false,
    'hour': 9,
    'minute': 0,
    'quiet_enabled': true,
    'quiet_start': 1320,
    'quiet_end': 480,
  };
  bool reject = false;
  @override
  Future<BridgeReply> reminderStatus() async => BridgeReply('ok', '', reminder);
  @override
  Future<BridgeReply> reminders({
    required bool enabled,
    required int hour,
    required int minute,
    bool quietEnabled = true,
    int quietStart = 1320,
    int quietEnd = 480,
  }) async {
    if (reject) return const BridgeReply('denied', '通知未允许');
    reminder = {
      'enabled': enabled,
      'hour': hour,
      'minute': minute,
      'quiet_enabled': quietEnabled,
      'quiet_start': quietStart,
      'quiet_end': quietEnd,
      'next_fire': '2026-11-06T20:00:00+08:00',
    };
    return BridgeReply('ok', '', reminder);
  }
}

class CommandService implements AssistantService {
  final requests = <AssistantRequest>[];
  @override
  String get remoteDestination => 'fixture';
  @override
  Future<AssistantAnswer> respond(
    AssistantRequest r,
    AssistantCancellation c,
  ) async {
    requests.add(r);
    return const AssistantAnswer('{"actions":[{"kind":"pause","params":{}}]}');
  }
}

void main() {
  late AppStore store;
  late MemoryPersistence disk;
  late ActionBridge bridge;
  late DailyFeaturesController daily;
  late VoiceActionController controller;
  setUp(() async {
    disk = MemoryPersistence();
    store = AppStore(disk, clock: () => DateTime(2026, 11, 6, 10));
    await store.initialize();
    store.fitnessCourses = [
      {'id': '001', 'title': '起势基础', 'seconds': 500},
      {'id': '002', 'title': '云手基础', 'seconds': 800},
    ];
    bridge = ActionBridge();
    daily = DailyFeaturesController(bridge);
    await daily.initialize();
    controller = VoiceActionController(
      store: store,
      daily: daily,
      bridge: bridge,
      currentCourse: () => '001',
      start: () async => false,
    );
  });
  tearDown(() async {
    controller.dispose();
    daily.dispose();
    store.dispose();
    await bridge.source.close();
  });
  test('explicit course favorites are saved once per request and ordinary chat stays remote', () async {
    final a = await controller.submit('收藏这节课', requestId: 'same');
    expect(a!.success, true);
    expect(store.courseNumbers(favorites: true), {1});
    expect(await controller.submit('收藏这节课', requestId: 'same'), same(a));
    expect(store.chat, hasLength(2));
    expect(await controller.submit('不要结束'), isNull);
    expect(await controller.submit('你今天怎么样'), isNull);
  });
  test('failed mutation and missing training never claim success', () async {
    disk.fail = true;
    expect((await controller.submit('收藏这节课'))!.success, false);
    expect(store.courseNumbers(favorites: true), isEmpty);
    disk.fail = false;
    expect((await controller.submit('结束并保存'))!.success, false);
    expect(store.sessions, isEmpty);
  });
  test('unknown course cannot silently open current course', () async {
    final a = await controller.submit('打开太极天书课');
    expect(a!.route, isNull);
    expect(a.success, false);
    final b = await controller.submit('今天只有十分钟，帮我选课并进入准备');
    expect(b!.route, 'course:001');
    expect(b.text, contains('8分20秒'));
    expect((await controller.submit('打开第二课'))!.route, 'course:002');
    expect((await controller.submit('打开我第一次练的那节课'))!.route, isNull);
  });
  test(
    'one-time reminder requests never silently become daily reminders',
    () async {
      final result = await controller.submit('明天晚上八点提醒我练习');
      expect(result!.success, false);
      expect(bridge.reminder['enabled'], false);
      expect(result.text, contains('一次性'));
    },
  );
  test(
    'new mic turn retains clarification but leaving the page cancels it',
    () async {
      await controller.submit('安排这周，每周三次，每次十分钟');
      store.voiceIntent++;
      expect((await controller.submit('确认'))!.success, true);
      await controller.submit('安排这周，每周两次，每次十分钟');
      store.cancelVoiceIntent();
      expect((await controller.submit('确认'))!.success, false);
      expect(store.weekPlan!['requested_count'], 3);
    },
  );
  test('ambiguous clock waits for clarification then verifies actual schedule; undo restores', () async {
    final a = await controller.submit('每天八点提醒我');
    expect(a!.text, contains('早上'));
    expect(bridge.reminder['enabled'], false);
    final b = await controller.submit('晚上八点');
    expect(b!.success, true);
    expect(bridge.reminder['hour'], 20);
    expect((await controller.submit('撤销刚才的提醒'))!.success, true);
    expect(bridge.reminder['enabled'], false);
    bridge.reject = true;
    expect((await controller.submit('每天晚上八点提醒我'))!.success, false);
  });
  test('plan is only persisted by a fresh explicit confirmation', () async {
    expect(
      (await controller.submit('安排这周，每周三次，每次十分钟'))!.text,
      contains('就这样安排'),
    );
    expect(store.weekPlan, isNull);
    expect((await controller.submit('就这样安排'))!.success, true);
    expect(store.weekPlan!['entries'], hasLength(3));
    await controller.submit('安排这周，每周两次，每次十分钟');
    controller.cancel();
    expect((await controller.submit('确认'))!.success, false);
    expect(store.weekPlan!['requested_count'], 3);
  });
  test('compound failure stops dependent following action', () async {
    disk.fail = true;
    final a = await controller.submit('收藏这节课并加入我的跟练');
    expect(a!.success, false);
    expect(store.courseNumbers(favorites: false), isEmpty);
  });
  test('prefer this kind resolves the current course and persists the explicit preference', () async {
    await store.rateCourse('002', true);
    expect(store.recommendedCourse()!['id'], '002');
    final result = await controller.submit('以后多推荐这种');
    expect(result!.success, true);
    expect(store.recommendedCourse()!['id'], '001');
    expect(store.chat.last['memory_statement'], contains('起势基础'));
  });
  test(
    'compound explicit course target is reused when no course page is open',
    () async {
      final c = VoiceActionController(
        store: store,
        daily: daily,
        bridge: bridge,
        currentCourse: () => null,
        start: () async => false,
      );
      final result = await c.submit('收藏第2课并加入我的跟练');
      expect(result!.success, true);
      expect(store.courseNumbers(favorites: true), {2});
      expect(store.courseNumbers(favorites: false), {2});
      c.dispose();
    },
  );
  test('spoken comparison translates native score part names', () async {
    disk.values['healthkit'] = {
      'sessions': [
        {
          'id': 'old',
          'status': 'finished',
          'started_at': '2026-10-30T09:00:00',
          'course_id': '001',
          'template_version': 'v2',
          'score_summary': {
            'parts': {'arms': 90},
          },
        },
        {
          'id': 'new',
          'status': 'finished',
          'started_at': '2026-11-06T09:00:00',
          'course_id': '001',
          'template_version': 'v2',
          'score_summary': {
            'parts': {'arms': 80},
          },
        },
      ],
    };
    await store.initialize();
    final result = await controller.submit('哪项匹配度下降了');
    expect(result!.text, contains('手臂下降10'));
    expect(result.text, isNot(contains('arms')));
  });
  test('natural command fallback sends no old health or history and fails honestly', () async {
    final service = CommandService();
    final other = AppStore(MemoryPersistence(), assistantService: service);
    await other.initialize();
    final c = VoiceActionController(
      store: other,
      daily: daily,
      bridge: bridge,
      currentCourse: () => null,
      start: () async => false,
    );
    final result = await c.submit('请帮我把这一轮先歇一歇');
    expect(result!.success, false);
    expect(service.requests.single.purpose, 'command');
    expect(service.requests.single.summary, isEmpty);
    expect(service.requests.single.history, isEmpty);
    c.dispose();
    other.dispose();
  });
}
