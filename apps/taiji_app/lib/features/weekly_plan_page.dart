import 'package:flutter/material.dart';

import '../data/app_store.dart';
import '../data/apple_bridge.dart';
import '../domain/training_plan.dart';

class WeeklyPlanPage extends StatefulWidget {
  const WeeklyPlanPage({
    super.key,
    required this.store,
    required this.bridge,
    required this.open,
  });
  final AppStore store;
  final AppleBridge bridge;
  final Future<void> Function(String) open;
  @override
  State<WeeklyPlanPage> createState() => _WeeklyPlanPageState();
}

class _WeeklyPlanPageState extends State<WeeklyPlanPage> {
  int count = 3, minutes = 10;
  Map<String, dynamic>? draft;
  String? message;
  bool working = false;
  @override
  void dispose() {
    widget.bridge.stopSpeech();
    super.dispose();
  }

  Future<void> generate() async {
    try {
      setState(
        () => draft = WeekPlan.create(
          widget.store.clock(),
          widget.store.fitnessCourses,
          count,
          minutes,
        ),
      );
    } on ArgumentError {
      setState(() => message = '没有符合时长的可用课程，请增加时长后重试。');
    }
  }

  Future<void> save() async {
    if (draft == null || working) return;
    setState(() => working = true);
    final ok = await widget.store.saveWeekPlan(draft!);
    if (mounted) {
      setState(() {
        working = false;
        message = ok ? '本周计划已保存' : '没有保存成功，原计划保留。';
        if (ok) draft = null;
      });
    }
  }

  Future<void> report() async {
    setState(() => working = true);
    final ok = await widget.store.generateWeekReview();
    if (mounted) {
      setState(() {
        working = false;
        message = ok ? '本周AI报告已生成，仅使用获准记录。' : '报告尚未生成，请稍后重试。';
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final s = widget.store, plan = draft ?? s.weekPlan;
      final finished = plan == null
          ? <String>{}
          : WeekPlan.completed(plan, s.sessions);
      final entries = plan?['entries'] as List? ?? [];
      final monday = weekStart(s.clock());
      final comparison = s.comparisonFacts(),
          a = comparison['current'] as Map,
          b = comparison['previous'] as Map;
      final review = s.fitnessReport(s.weekReviewKey);
      return ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            '本周训练',
            style: TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          const Text('安排留在本机；完成只来自实际保存的练习。'),
          if (message != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(message!, key: const Key('plan-message')),
            ),
          Wrap(
            spacing: 16,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownButton<int>(
                value: count,
                items: [
                  for (var i = 1; i <= 7; i++)
                    DropdownMenuItem(value: i, child: Text('每周$i次')),
                ],
                onChanged: (v) => setState(() => count = v!),
              ),
              DropdownButton<int>(
                value: minutes,
                items: [
                  for (final i in [5, 10, 15, 20, 30, 60])
                    DropdownMenuItem(value: i, child: Text('每次不超过$i分钟')),
                ],
                onChanged: (v) => setState(() => minutes = v!),
              ),
            ],
          ),
          OutlinedButton.icon(
            key: const Key('plan-generate'),
            onPressed: working ? null : generate,
            icon: const Icon(Icons.auto_awesome_outlined),
            label: Text(s.weekPlan == null ? '生成本周计划' : '预览调整后的计划'),
          ),
          if (draft != null) ...[
            const Text(
              '计划预览 · 确认后保存',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            if (entries.length < count) Text('本周剩余日期只能安排${entries.length}次。'),
            FilledButton(
              key: const Key('plan-save'),
              onPressed: working ? null : save,
              child: const Text('确认保存本周计划'),
            ),
            TextButton(
              onPressed: () => setState(() => draft = null),
              child: const Text('取消调整'),
            ),
          ],
          if (plan == null)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Text('还没有计划，可以先生成预览，也可以在语音里说“帮我安排这周”。'),
            ),
          for (var i = 0; i < 7; i++)
            Builder(
              builder: (context) {
                final date = planDate(
                  DateTime.utc(monday.year, monday.month, monday.day + i),
                );
                final entry = entries
                    .where((e) => e['date'] == date)
                    .firstOrNull;
                final done =
                    entry != null &&
                    finished.contains('$date:${entry['course_id']}');
                return Card(
                  color: Colors.white,
                  child: ListTile(
                    leading: Icon(
                      done
                          ? Icons.check_circle
                          : entry == null
                          ? Icons.spa_outlined
                          : Icons.play_circle_outline,
                      color: Colors.black,
                    ),
                    title: Text('$date · 周${'一二三四五六日'[i]}'),
                    subtitle: Text(
                      entry == null
                          ? '自由安排 / 休息'
                          : '${entry['title']} · ${((entry['seconds'] as num) / 60).toStringAsFixed(1)}分钟${done ? ' · 已练' : ' · 待练'}',
                    ),
                    trailing: entry == null || draft != null
                        ? null
                        : IconButton(
                            key: ValueKey('plan-course-$date'),
                            tooltip: '进入课程准备',
                            icon: const Icon(Icons.chevron_right),
                            onPressed: () async {
                              await s.logCourseAdoption(
                                entry['course_id'] as String,
                                'weekly_plan',
                              );
                              if (mounted) {
                                await widget.open(
                                  'course:${entry['course_id']}',
                                );
                              }
                            },
                          ),
                  ),
                );
              },
            ),
          const SizedBox(height: 20),
          const Text(
            '两周回顾',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
          ),
          Text(
            '${a['from']} — ${a['through']}\n${a['count']}次练习 · ${a['minutes']}分钟\n对比 ${b['from']} — ${b['through']}\n${b['count']}次练习 · ${b['minutes']}分钟',
          ),
          const Text('按相同经过天数比较。缺失不补零，跨课均值不判断动作退步。'),
          for (final row in comparison['comparable'] as List)
            Text(
              '课程${row['course_id']} · ${row['rule']}：${(row['parts'] as Map).entries.map((e) => '${matchingPartLabel(e.key.toString())} ${((e.value as num) >= 0 ? '+' : '')}${e.value}').join('，')}',
            ),
          FilledButton.icon(
            key: const Key('week-ai-report'),
            onPressed: working ? null : report,
            icon: const Icon(Icons.description_outlined),
            label: Text(working ? '正在处理…' : '生成本周AI报告'),
          ),
          if (review != null) ...[
            const Text(
              'AI报告 · 仅使用获准记录',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            Text(review['text'] as String),
            Wrap(
              children: [
                TextButton.icon(
                  onPressed: () async {
                    final r = await widget.bridge.speak(
                      review['text'] as String,
                      s.volume,
                    );
                    if (mounted && !r.ok) setState(() => message = r.message);
                  },
                  icon: const Icon(Icons.volume_up_outlined),
                  label: const Text('朗读报告'),
                ),
                TextButton(
                  onPressed: widget.bridge.stopSpeech,
                  child: const Text('停止朗读'),
                ),
              ],
            ),
            if (s.recommendedCourse() != null)
              OutlinedButton.icon(
                onPressed: () =>
                    widget.open('course:${s.recommendedCourse()!['id']}'),
                icon: const Icon(Icons.play_arrow),
                label: Text('练一练 · ${s.recommendedCourse()!['title']}'),
              ),
          ],
        ],
      );
    },
  );
}
