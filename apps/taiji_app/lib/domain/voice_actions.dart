import 'dart:convert';

class VoiceAction {
  const VoiceAction(this.kind, [this.params = const {}]);
  final String kind;
  final Map<String, dynamic> params;
  Map<String, dynamic> toJson() => {'kind': kind, 'params': params};
}

class VoiceParse {
  const VoiceParse(this.actions);
  final List<VoiceAction> actions;
}

class VoiceCommands {
  static const kinds = {
    'open',
    'recommend',
    'favorite',
    'practice',
    'start',
    'pause',
    'resume',
    'finish',
    'music_play',
    'music_pause',
    'music_stop',
    'reminder',
    'reminder_off',
    'plan',
    'show_plan',
    'compare',
    'report',
    'prefer',
    'confirm',
    'cancel',
    'undo',
  };
  static bool _guard(String t) =>
      RegExp(r'不|没|勿|别|无需|如果|假如|怎么|怎样|是什么意思|为什么|[“”「」"‘’]').hasMatch(t) ||
      t.contains("'") ||
      (RegExp(r'吗$|么$|能否|可否|可以').hasMatch(t) && !t.contains('帮我'));
  static bool blocked(String text) => _guard(text);
  static VoiceParse checked(VoiceParse value) => fromModel(
    jsonEncode({'actions': value.actions.map((a) => a.toJson()).toList()}),
  );
  static String _clean(String text) =>
      text.replaceAll(RegExp(r'[\s。！？!?]'), '');
  static bool mayNeedModel(String text) =>
      !_guard(text) &&
      RegExp(r'帮我|请.*(?:打开|安排|收藏|提醒)|(?:打开|暂停|继续|结束|关掉|加入|收藏|提醒|安排|复盘|报告|比较)')
          .hasMatch(text);

  static VoiceParse? parse(String text) {
    final t = _clean(text);
    if (t.isEmpty) return null;
    if (RegExp(r'^(取消|算了|先算了|不用了|取消刚才的操作)$').hasMatch(t)) {
      return const VoiceParse([VoiceAction('cancel')]);
    }
    if (_guard(t)) return null;
    if (RegExp(r'^(确认|确定|就这样|就这样安排|按这个安排|保存计划|确认保存|是的|好|好的)$').hasMatch(t)) {
      return const VoiceParse([VoiceAction('confirm')]);
    }
    if (RegExp(r'^(撤销|撤销刚才的提醒|恢复原提醒)$').hasMatch(t)) {
      return const VoiceParse([VoiceAction('undo')]);
    }
    if (RegExp(r'提醒|闹钟').hasMatch(t)) {
      if (RegExp(r'关闭|关掉|取消').hasMatch(t)) {
        return const VoiceParse([VoiceAction('reminder_off')]);
      }
      return VoiceParse([VoiceAction('reminder', clockParams(t))]);
    }
    final minutes = _amount(t, r'([零一二两三四五六七八九十百\d]+)分钟');
    if (RegExp(r'查看|打开|看看').hasMatch(t) &&
        RegExp(r'周计划|本周训练|训练计划').hasMatch(t)) {
      return const VoiceParse([VoiceAction('show_plan')]);
    }
    if (!RegExp(r'报告|周报').hasMatch(t) &&
        RegExp(r'安排|制定|规划|生成').hasMatch(t) &&
        RegExp(r'这周|本周|每周|一周|周计划').hasMatch(t)) {
      final count = _amount(t, r'(?:每周|一周)([一二两三四五六七\d]+)次') ?? 3;
      final weekdays = RegExp(r'(?:周|星期)([一二三四五六日天])(?!次)')
          .allMatches(t)
          .map((m) => '一二三四五六日'.indexOf(m[1]!.replaceAll('天', '日')) + 1)
          .toSet()
          .toList();
      return VoiceParse([
        VoiceAction('plan', {
          'count': count,
          'minutes': minutes ?? 10,
          if (weekdays.isNotEmpty) 'weekdays': weekdays,
        }),
      ]);
    }
    if (RegExp(r'报告|周报').hasMatch(t) && RegExp(r'生成|总结|读|朗读|复盘').hasMatch(t)) {
      return VoiceParse([
        VoiceAction('report', {'read': RegExp(r'读|听|朗读').hasMatch(t)}),
      ]);
    }
    if (RegExp(r'比较|对比|下降|哪项.*低').hasMatch(t) &&
        RegExp(r'周|匹配|分').hasMatch(t)) {
      return VoiceParse([
        VoiceAction('compare', {'full_previous': t.contains('完整上周')}),
      ]);
    }
    if (RegExp(r'多推荐|喜欢这节|更喜欢这种|以后.*这种').hasMatch(t)) {
      return VoiceParse([
        VoiceAction('prefer', {'query': t}),
      ]);
    }
    if (RegExp(r'选课|选一节|推荐').hasMatch(t) &&
        RegExp(r'进入|带我|准备|选课').hasMatch(t)) {
      return VoiceParse([
        VoiceAction('recommend', {'query': t, 'minutes': ?minutes}),
      ]);
    }
    final pieces = t
        .replaceAll('结束并保存', '结束保存')
        .split(RegExp(r'并且|然后|并|再|[，,；;]'))
        .where((e) => e.isNotEmpty)
        .toList();
    if (pieces.length > 3) return null;
    final actions = <VoiceAction>[];
    for (final p in pieces) {
      final a = _single(p);
      if (a == null) return null;
      actions.add(a);
    }
    return actions.isEmpty ? null : VoiceParse(actions);
  }

  static VoiceAction? _single(String t) {
    if (t.contains('音乐') || t.contains('音景')) {
      if (RegExp(r'关掉|关闭|停止').hasMatch(t)) {
        return const VoiceAction('music_stop');
      }
      if (RegExp(r'暂停').hasMatch(t)) return const VoiceAction('music_pause');
      if (RegExp(r'播放|打开|继续').hasMatch(t)) {
        return const VoiceAction('music_play');
      }
    }
    if (t.contains('收藏')) {
      return VoiceAction('favorite', {
        'query': t,
        'saved': !RegExp(r'取消|移出|移除').hasMatch(t),
      });
    }
    if (t.contains('我的跟练') && RegExp(r'加入|添加|移出|移除').hasMatch(t)) {
      return VoiceAction('practice', {
        'query': t,
        'saved': !RegExp(r'移出|移除').hasMatch(t),
      });
    }
    if (RegExp(r'^(?:帮我|请)?(?:暂停|暂停一下|暂停练习|暂停训练|先停一下|停一下)$').hasMatch(t)) {
      return const VoiceAction('pause');
    }
    if (RegExp(r'^(?:帮我|请)?(?:继续|继续练习|继续训练|恢复练习|恢复训练)$').hasMatch(t)) {
      return const VoiceAction('resume');
    }
    if (RegExp(r'^(?:帮我|请)?(?:结束|结束保存|结束练习|结束训练|结束并保存|保存这次练习)$').hasMatch(t)) {
      return const VoiceAction('finish');
    }
    if (RegExp(r'^(?:帮我|请)?(?:开始练习|开始训练|开始跟练|开始|准备好了)$').hasMatch(t)) {
      return const VoiceAction('start');
    }
    if (RegExp(r'打开|进入').hasMatch(t) && RegExp(r'课|起势|练习').hasMatch(t)) {
      return VoiceAction('open', {'query': t});
    }
    return null;
  }

  static int? number(String text) {
    final n = int.tryParse(text);
    if (n != null) return n;
    const digits = {
      '零': 0,
      '一': 1,
      '二': 2,
      '两': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
    };
    if (digits.containsKey(text)) return digits[text];
    if (text.contains('十')) {
      final p = text.split('十');
      if (p.length == 2) {
        return (p.first.isEmpty ? 1 : digits[p.first] ?? 0) * 10 +
            (p.last.isEmpty ? 0 : digits[p.last] ?? 0);
      }
    }
    return null;
  }

  static int? _amount(String text, String pattern) {
    final value = RegExp(pattern).firstMatch(text)?[1];
    return value == null ? null : number(value);
  }

  static Map<String, dynamic> clockParams(String t) {
    final digital = RegExp(r'(\d{1,2})[:：](\d{1,2})').firstMatch(t);
    int? hour;
    var minute = 0;
    if (digital != null) {
      hour = int.parse(digital[1]!);
      minute = int.parse(digital[2]!);
    } else {
      final m = RegExp(r'([零一二两三四五六七八九十\d]+)[点时](半|一刻|三刻|[零一二两三四五六七八九十\d]+分?)?')
          .firstMatch(t);
      if (m == null) return {};
      hour = number(m[1]!);
      final tail = m[2] ?? '';
      minute = tail == '半'
          ? 30
          : tail == '一刻'
          ? 15
          : tail == '三刻'
          ? 45
          : number(tail.replaceAll('分', '')) ?? 0;
    }
    if (hour == null) return {};
    final evening = RegExp(r'晚上|晚间|今晚|夜里|夜间').hasMatch(t);
    final pm = evening || RegExp(r'下午|午后|傍晚|中午').hasMatch(t);
    final am = RegExp(r'早上|早晨|上午|凌晨|清晨').hasMatch(t);
    if (evening && hour == 12) {
      hour = 0;
    } else if (pm && hour < 12) {
      hour += 12;
    } else if (t.contains('凌晨') && hour == 12) {
      hour = 0;
    }
    if (!pm && !am && hour >= 1 && hour <= 12) {
      return {'ambiguous_hour': hour, 'minute': minute};
    }
    return {'hour': hour, 'minute': minute};
  }

  static VoiceParse fromModel(String source) {
    final body = jsonDecode(
      source.replaceAll(RegExp(r'^```(?:json)?\s*|\s*```$'), '').trim(),
    );
    if (body is! Map ||
        body.keys.any((k) => k != 'actions') ||
        body['actions'] is! List) {
      throw const FormatException('invalid command');
    }
    final rows = body['actions'] as List;
    if (rows.isEmpty || rows.length > 3) {
      throw const FormatException('invalid count');
    }
    final result = <VoiceAction>[];
    for (final row in rows) {
      if (row is! Map ||
          row.keys.any((k) => k != 'kind' && k != 'params') ||
          !kinds.contains(row['kind']) ||
          row['params'] is! Map) {
        throw const FormatException('unknown command');
      }
      final p = Map<String, dynamic>.from(row['params'] as Map);
      const allowed = {
        'query',
        'minutes',
        'count',
        'weekdays',
        'hour',
        'minute',
        'ambiguous_hour',
        'saved',
        'read',
        'full_previous',
      };
      if (p.keys.any((k) => !allowed.contains(k))) {
        throw const FormatException('unknown parameter');
      }
      for (final k in [
        'hour',
        'minute',
        'minutes',
        'count',
        'ambiguous_hour',
      ]) {
        if (!p.containsKey(k)) continue;
        final v = p[k];
        final max = k == 'hour'
            ? 23
            : k == 'minute'
            ? 59
            : k == 'count'
            ? 7
            : k == 'ambiguous_hour'
            ? 12
            : 180;
        if (v is! int ||
            v < (k == 'hour' || k == 'minute' ? 0 : 1) ||
            v > max) {
          throw const FormatException('range');
        }
      }
      for (final k in ['saved', 'read', 'full_previous']) {
        if (p.containsKey(k) && p[k] is! bool) {
          throw const FormatException('boolean');
        }
      }
      if (p['query'] != null &&
          (p['query'] is! String || (p['query'] as String).length > 100)) {
        throw const FormatException('query');
      }
      if (p['weekdays'] != null &&
          (p['weekdays'] is! List ||
              (p['weekdays'] as List).any(
                (v) => v is! int || v < 1 || v > 7,
              ))) {
        throw const FormatException('weekdays');
      }
      result.add(VoiceAction(row['kind'] as String, p));
    }
    return VoiceParse(result);
  }
}
