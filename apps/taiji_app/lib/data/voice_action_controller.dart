import '../domain/domain.dart';
import '../domain/training_plan.dart';
import '../domain/voice_actions.dart';
import 'app_store.dart';
import 'apple_bridge.dart';
import 'daily_features_controller.dart';

class VoiceActionResult {
  const VoiceActionResult(
    this.text, {
    this.success = false,
    this.route,
    this.course,
    this.cloudSpeech = false,
    this.metadata = const {},
  });
  final String text;
  final bool success, cloudSpeech;
  final String? route;
  final Map<String, dynamic>? course;
  final Map<String, dynamic> metadata;
}

class _PendingAction {
  _PendingAction(
    this.expires, {
    this.action,
    this.plan,
    this.choices = const [],
  });
  final DateTime expires;
  final VoiceAction? action;
  final Map<String, dynamic>? plan;
  final List<Map<String, dynamic>> choices;
}

class VoiceActionController {
  VoiceActionController({
    required this.store,
    required this.daily,
    required this.bridge,
    required this.currentCourse,
    required this.start,
  });
  final AppStore store;
  final DailyFeaturesController daily;
  final AppleBridge bridge;
  final String? Function() currentCourse;
  final Future<bool> Function() start;
  _PendingAction? _pending;
  String? _resolvedCourse;
  Map<String, dynamic>? _oldReminder;
  final _completed = <String, VoiceActionResult>{};
  int _generation = 0, _sequence = 0, _voiceGeneration = 0, _contextEpoch = -1;
  bool busy = false, _disposed = false;
  void interruptReply() {
    _generation++;
    store.cancelAutomationWork();
  }

  void cancel() {
    interruptReply();
    _pending = null;
  }

  void dispose() {
    _disposed = true;
    cancel();
  }

  bool _current(int token) =>
      !_disposed &&
      token == _generation &&
      store.automationActive &&
      store.voiceIntent == _voiceGeneration &&
      store.automationEpoch == _contextEpoch;
  _PendingAction _makePending({
    VoiceAction? action,
    Map<String, dynamic>? plan,
    List<Map<String, dynamic>> choices = const [],
  }) => _PendingAction(
    store.clock().add(const Duration(minutes: 2)),
    action: action,
    plan: plan,
    choices: choices,
  );

  Future<VoiceActionResult?> submit(String text, {String? requestId}) async {
    final id = requestId ?? 'action-${++_sequence}';
    if (_completed.containsKey(id)) return _completed[id];
    if (busy || _disposed) return const VoiceActionResult('上一项操作还在处理，请稍等。');
    final token = _generation;
    if (_contextEpoch != store.automationEpoch) _pending = null;
    _contextEpoch = store.automationEpoch;
    _voiceGeneration = store.voiceIntent;
    busy = true;
    _resolvedCourse = null;
    try {
      await store.pauseAutomationWork();
      if (!_current(token)) return const VoiceActionResult('本次操作已取消，没有继续执行。');
      if (_pending != null && !store.clock().isBefore(_pending!.expires)) {
        _pending = null;
      }
      if (text.contains('提醒') &&
          RegExp(r'明天|后天|今晚|一次|分钟后|小时后').hasMatch(text)) {
        _pending = null;
        return await _record(
          id,
          text,
          const VoiceActionResult('当前支持每日训练提醒，尚未设置一次性提醒。可以说“每天晚上八点提醒我”。'),
        );
      }
      var parsed = VoiceCommands.parse(text);
      final previous = _pending;
      if (parsed?.actions.singleOrNull?.kind == 'cancel') {
        _pending = null;
        return await _record(
          id,
          text,
          const VoiceActionResult('已取消待确认的安排，已经完成的操作仍保留。', success: true),
        );
      }
      if (previous != null && parsed == null) {
        if (VoiceCommands.blocked(text)) {
          _pending = null;
          return null;
        }
        if (previous.action?.kind == 'reminder') {
          final clock = VoiceCommands.clockParams(text);
          if (clock.isNotEmpty) {
            parsed = VoiceParse([VoiceAction('reminder', clock)]);
          }
        } else if (previous.choices.isNotEmpty) {
          final match = RegExp(r'第?([一二三四五12345])(?:节|个|课)?').firstMatch(text);
          final index = match == null ? null : VoiceCommands.number(match[1]!);
          final chosen = index != null && index <= previous.choices.length
              ? previous.choices[index - 1]
              : previous.choices
                    .where((c) => text.contains(c['title'] as String))
                    .firstOrNull;
          if (chosen != null) {
            parsed = VoiceParse([
              VoiceAction(previous.action!.kind, {
                ...previous.action!.params,
                'query': chosen['id'],
              }),
            ]);
          }
        }
      }
      if (parsed?.actions.singleOrNull?.kind == 'confirm') {
        _pending = null;
        if (previous == null) {
          return await _record(
            id,
            text,
            const VoiceActionResult('没有待确认的操作，请重新告诉我要做什么。'),
          );
        }
        if (previous.plan != null) {
          final saved = await store.saveWeekPlan(previous.plan!);
          return await _record(
            id,
            text,
            VoiceActionResult(
              saved ? '本周训练计划已保存，可从本周训练进入课程。' : '计划没有保存成功，原计划保留，请重试。',
              success: saved,
              metadata: {'show_plan': true},
            ),
          );
        }
        if (previous.action != null && previous.choices.isEmpty) {
          parsed = VoiceParse([previous.action!]);
        } else {
          return await _record(
            id,
            text,
            const VoiceActionResult('请说课程名称或第几节，我再继续。'),
          );
        }
      } else if (parsed != null) {
        _pending = null;
      }
      if (parsed == null && VoiceCommands.mayNeedModel(text)) {
        parsed = await store.parseVoiceCommand(text);
        if (!_current(token)) return const VoiceActionResult('本次操作已取消，没有继续执行。');
        if (parsed == null) {
          return await _record(
            id,
            text,
            const VoiceActionResult('这项操作没有执行。请说明要操作的课程、时间或训练。'),
          );
        }
      }
      if (parsed == null) {
        _pending = null;
        return null;
      }
      parsed = VoiceCommands.checked(parsed);
      if (parsed.actions.any((a) => a.kind == 'finish') &&
          !RegExp(r'结束|保存|练完').hasMatch(text)) {
        return await _record(
          id,
          text,
          const VoiceActionResult('没有明确听到结束保存，本次未结束练习。'),
        );
      }
      final results = <VoiceActionResult>[];
      for (final action in parsed.actions) {
        if (!_current(token)) break;
        final result = await _execute(action, token);
        results.add(result);
        if (!result.success || result.route != null) break;
      }
      if (results.isEmpty) return const VoiceActionResult('本次操作已取消，没有继续执行。');
      final last = results.last;
      final stopped = results.length < parsed.actions.length;
      final result = VoiceActionResult(
        results.map((r) => r.text).join('\n') + (stopped ? '\n后续操作尚未执行。' : ''),
        success: !stopped && results.every((r) => r.success),
        route: _current(token) ? last.route : null,
        course: last.course,
        cloudSpeech: results.every((r) => r.cloudSpeech),
        metadata: {for (final r in results) ...r.metadata},
      );
      return await _record(id, text, result);
    } catch (_) {
      return await _record(
        id,
        text,
        const VoiceActionResult('操作未能确认完成，请查看当前状态后重试。'),
      );
    } finally {
      busy = false;
      store.finishAutomationWork();
    }
  }

  Future<VoiceActionResult> _record(
    String id,
    String text,
    VoiceActionResult result,
  ) async {
    final saved = await store.saveActionConversation(
      text,
      result.text,
      metadata: {
        ...result.metadata,
        if (result.course != null) 'course': result.course,
        'cloud_speech': result.cloudSpeech,
      },
    );
    final receipt = saved
        ? result
        : VoiceActionResult(
            '${result.text}\n对话记录暂未保存。',
            success: result.success,
            route: result.route,
            course: result.course,
            cloudSpeech: result.cloudSpeech,
            metadata: result.metadata,
          );
    _completed[id] = receipt;
    if (_completed.length > 32) _completed.remove(_completed.keys.first);
    return receipt;
  }

  List<Map<String, dynamic>> _coursesFor(String query) {
    final courses = store.fitnessCourses;
    if (RegExp(r'昨天|前天|上次|最近|\d月|\d{4}[-年/]').hasMatch(query)) {
      final ids = store.fitnessKnowledge
          .lookup('$query 训练记录')
          .records
          .map((r) => r['course_id'])
          .toSet();
      return courses.where((c) => ids.contains(c['id'])).toList();
    }
    final named = courses
        .where((c) => query.contains(c['title'] as String))
        .toList();
    if (named.isNotEmpty) return named;
    final digits =
        RegExp(r'(?:第)?([零一二两三四五六七八九十\d]{1,4})(?:节课?|课)')
            .firstMatch(query)?[1] ??
        RegExp(r'(?:编号|课程)([零一二两三四五六七八九十\d]{1,4})').firstMatch(query)?[1] ??
        RegExp(r'^\d{1,3}$').firstMatch(query)?[0];
    final number = digits == null ? null : VoiceCommands.number(digits);
    if (number != null) {
      return courses
          .where((c) => c['id'] == number.toString().padLeft(3, '0'))
          .toList();
    }

    if (RegExp(r'这节|这门|这种|刚才|推荐的|^(收藏|取消收藏|加入我的跟练|移出我的跟练)$').hasMatch(query)) {
      final id =
          currentCourse() ??
          _resolvedCourse ??
          store.chat.reversed
              .where((r) => r['course'] is Map)
              .firstOrNull?['course']?['id'];
      return courses.where((c) => c['id'] == id).toList();
    }
    return [];
  }

  String duration(num seconds) => '${seconds ~/ 60}分${seconds.round() % 60}秒';

  Future<VoiceActionResult> _execute(VoiceAction action, int token) async {
    final p = action.params, kind = action.kind;
    if (const {'open', 'favorite', 'practice', 'prefer'}.contains(kind)) {
      final choices = _coursesFor(p['query'] as String? ?? '这节课');
      if (choices.isEmpty) {
        return const VoiceActionResult('没有找到明确对应的可用课程，请说课程名称或编号。');
      }
      if (choices.length > 1) {
        final candidates = choices.take(5).toList();
        _pending = _makePending(action: action, choices: candidates);
        return VoiceActionResult(
          '找到了多节课，请选一节：${[for (var i = 0; i < candidates.length; i++) '${i + 1}、${candidates[i]['title']}'].join('；')}。',
        );
      }
      final c = choices.single, id = c['id'] as String;
      _resolvedCourse = id;
      if (kind == 'open') {
        return VoiceActionResult(
          '已找到${c['title']}，接下来打开课程准备。',
          success: true,
          route: 'course:$id',
          course: c,
        );
      }
      if (kind == 'prefer') {
        final ok = await store.rateCourse(id, true);
        return VoiceActionResult(
          ok ? '已记下这节课适合你，之后会优先推荐。' : '偏好没有保存成功，请重试。',
          success: ok,
          course: c,
          metadata: ok
              ? {'memory_statement': '用户明确希望以后多推荐${c['title']}这类课程。'}
              : const {},
        );
      }
      final number = int.tryParse(id);
      if (number == null) {
        return const VoiceActionResult('这类课程暂不支持此语音列表操作，请从课程页管理。');
      }
      final saved = p['saved'] != false;
      final ok = await store.setCourseSaved(
        number,
        favorites: kind == 'favorite',
        saved: saved,
      );
      return VoiceActionResult(
        ok
            ? '${c['title']}已${kind == 'favorite' ? (saved ? '收藏' : '取消收藏') : (saved ? '加入我的跟练' : '移出我的跟练')}。'
            : '列表没有保存成功，请重试。',
        success: ok,
        course: c,
      );
    }
    if (kind == 'recommend') {
      final minutes = p['minutes'] as int?;
      final courses = [...store.fitnessCourses];
      final preferred = store.recommendedCourse();
      courses.sort(
        (a, b) => a['id'] == preferred?['id']
            ? -1
            : b['id'] == preferred?['id']
            ? 1
            : 0,
      );
      final available = courses
          .where(
            (c) =>
                (c['seconds'] as num? ?? 0) > 0 &&
                (minutes == null || (c['seconds'] as num) <= minutes * 60),
          )
          .toList();
      if (available.isEmpty) {
        final known =
            courses.where((c) => (c['seconds'] as num? ?? 0) > 0).toList()
              ..sort(
                (a, b) => (a['seconds'] as num).compareTo(b['seconds'] as num),
              );
        if (known.isEmpty) return const VoiceActionResult('没有可用的课程，请先检查本机课程。');
        final c = known.first;
        _pending = _makePending(
          action: VoiceAction('open', {'query': c['id']}),
        );
        return VoiceActionResult(
          '没有符合时长的课。最短的${c['title']}需要${duration(c['seconds'] as num)}，要打开这节吗？',
          course: c,
        );
      }
      final c = available.first;
      final adopted = await store.logCourseAdoption(
        c['id'] as String,
        'voice_recommendation',
      );
      return VoiceActionResult(
        '为你选了${c['title']}，实际时长${duration(c['seconds'] as num)}，接下来进入准备。${adopted ? '' : '采纳记录暂未保存。'}',
        success: true,
        route: 'course:${c['id']}',
        course: c,
      );
    }
    if (kind == 'plan') {
      final minutes = p['minutes'] as int? ?? 10,
          count = p['count'] as int? ?? 3;
      Map<String, dynamic> plan;
      try {
        plan = WeekPlan.create(
          store.clock(),
          store.fitnessCourses,
          count,
          minutes,
          weekdays: (p['weekdays'] as List?)?.cast<int>(),
        );
      } on ArgumentError {
        return const VoiceActionResult('没有符合时长的课程，计划尚未改动。请增加时长或选择其他课。');
      }
      if ((plan['entries'] as List).isEmpty) {
        return const VoiceActionResult('本周指定日期已经过去，计划未保存。请换一个日期。');
      }
      _pending = _makePending(plan: plan);
      final entries = plan['entries'] as List;
      return VoiceActionResult(
        '${store.weekPlan == null ? '拟安排' : '拟调整本周计划为'}：${entries.map((e) => '${e['date']} ${e['title']}（${duration(e['seconds'] as num)}）').join('；')}。${entries.length < count ? '本周剩余日期只能安排${entries.length}次。' : ''}说“就这样安排”后保存，或取消。',
        metadata: {'plan_preview': plan, 'show_plan': true},
      );
    }
    if (kind == 'show_plan') {
      return VoiceActionResult(
        store.weekPlan == null ? '还没有本周计划，可以说每周练几次、每次几分钟。' : '本周训练计划已打开。',
        success: true,
        route: 'weekly-plan',
      );
    }
    if (kind == 'reminder' || kind == 'reminder_off' || kind == 'undo') {
      return _reminder(action, token);
    }
    if (kind.startsWith('music_')) {
      final command = kind.substring(6);
      final response = await daily.music(command, daily.trackId ?? 'tea', 0.6);
      final expected = command == 'play'
          ? 'playing'
          : command == 'pause'
          ? 'paused'
          : 'stopped';
      final ok = response.ok && daily.musicStatus == expected;
      return VoiceActionResult(
        ok
            ? '音景已${command == 'play'
                  ? '播放'
                  : command == 'pause'
                  ? '暂停'
                  : '关闭'}。'
            : '音景操作未确认完成：${response.message}',
        success: ok,
        metadata: ok
            ? {'music_action': command, 'end_listening': command == 'play'}
            : const {},
      );
    }
    if (kind == 'start') {
      final ok = await start();
      return VoiceActionResult(
        ok ? '练习已开始。' : '请先进入课程准备页，确认画面后说开始。',
        success: ok,
        route: ok ? null : 'training-courses',
      );
    }
    if (kind == 'pause' || kind == 'resume' || kind == 'finish') {
      if (store.active == null) {
        return const VoiceActionResult('当前没有进行中的练习，尚未执行。');
      }
      if (kind == 'pause') {
        final ok =
            store.active!.status == TrainingStatus.paused ||
            await store.pauseTraining();
        await daily.stopSpeech();
        return VoiceActionResult(
          ok ? '练习已暂停。' : '暂停未确认，请查看当前训练状态。',
          success: ok,
        );
      }
      if (kind == 'resume') {
        final ok =
            store.active!.status == TrainingStatus.running ||
            await store.resumeTraining(camera: bridge);
        return VoiceActionResult(
          ok ? '练习已继续。' : '尚未恢复练习，请检查相机后重试。',
          success: ok,
        );
      }
      final ok = await store.finishTraining();
      await daily.stopSpeech();
      return VoiceActionResult(
        ok ? '本次练习已结束并保存。' : '结果尚未保存，请保持App打开并重试保存。',
        success: ok,
        route: ok ? 'result' : null,
      );
    }
    if (kind == 'compare') {
      final facts = store.comparisonFacts(
        fullPrevious: p['full_previous'] == true,
      );
      final a = facts['current'] as Map, b = facts['previous'] as Map;
      final declines = <String>[];
      for (final c in facts['comparable'] as List) {
        for (final e in (c['parts'] as Map).entries) {
          if ((e.value as num) < 0) {
            declines.add(
              '课程${c['course_id']}的${matchingPartLabel(e.key.toString())}下降${-(e.value as num)}',
            );
          }
        }
      }
      return VoiceActionResult(
        '${a['from']}至${a['through']}练了${a['count']}次、${a['minutes']}分钟；对比${b['from']}至${b['through']}的${b['count']}次、${b['minutes']}分钟。${declines.isEmpty ? '没有足够的同课同规则分项下降依据。' : '${declines.join('；')}。'}这是动作匹配度变化。',
        success: true,
        metadata: {'comparison': facts},
      );
    }
    if (kind == 'report') {
      final ok = await store.generateWeekReview();
      final report = ok ? store.fitnessReport(store.weekReviewKey) : null;
      return VoiceActionResult(
        report == null
            ? '周报尚未生成，请稍后重试。'
            : '仅根据获准用于AI的记录生成本周报告，完整内容可在下方查看。\n${report['text']}',
        success: report != null,
        cloudSpeech: report != null,
        course: store.recommendedCourse(),
        metadata: {
          'week_report': true,
          'read_requested': p['read'] == true,
          if (report != null)
            'speech_text':
                '本周报告已生成。${String.fromCharCodes((report['text'] as String).runes.take(160))}。完整报告和课程建议在屏幕上。',
        },
      );
    }
    return const VoiceActionResult('没有待确认的操作，请重新说明。');
  }

  Future<VoiceActionResult> _reminder(VoiceAction action, int token) async {
    final p = action.params;
    if (action.kind == 'reminder' && p['hour'] == null) {
      _pending = _makePending(action: action);
      return VoiceActionResult(
        p['ambiguous_hour'] != null
            ? '是早上还是晚上${p['ambiguous_hour']}点？请说完整时间。'
            : '请说每天几点提醒，并说明早上还是晚上。',
      );
    }
    final status = await bridge.reminderStatus();
    if (!_current(token)) return const VoiceActionResult('提醒修改已取消，未继续执行。');
    if (!status.ok) return const VoiceActionResult('无法读取当前提醒，尚未修改，请重试。');
    final before = Map<String, dynamic>.from(status.data);
    final target = action.kind == 'undo' ? _oldReminder : before;
    if (target == null) return const VoiceActionResult('没有可撤销的提醒修改。');
    final enabled = action.kind == 'undo'
        ? target['enabled'] == true
        : action.kind != 'reminder_off';
    final hour = action.kind == 'reminder'
        ? p['hour'] as int
        : target['hour'] as int? ?? 9;
    final minute = action.kind == 'reminder'
        ? p['minute'] as int? ?? 0
        : target['minute'] as int? ?? 0;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      return const VoiceActionResult('时间无效，提醒尚未修改。');
    }
    final reply = await daily.setReminder(
      enabled: enabled,
      hour: hour,
      minute: minute,
      quietEnabled: target['quiet_enabled'] != false,
      quietStart: target['quiet_start'] as int? ?? 1320,
      quietEnd: target['quiet_end'] as int? ?? 480,
    );
    final actual = daily.reminder;
    final ok =
        reply.ok &&
        actual['query_error'] == null &&
        actual['enabled'] == enabled &&
        (!enabled ||
            (actual['hour'] == hour &&
                actual['minute'] == minute &&
                actual['next_fire'] != null));
    if (ok) _oldReminder = action.kind == 'undo' ? null : before;
    return VoiceActionResult(
      ok
          ? (enabled
                ? '每日提醒已由系统确认：${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}，可说“撤销刚才的提醒”。'
                : '本App每日提醒已关闭。')
          : '提醒没有确认修改成功：${reply.message}',
      success: ok,
    );
  }
}
