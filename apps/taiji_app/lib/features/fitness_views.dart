import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../data/app_store.dart';
import '../domain/fitness_knowledge.dart';
import '../domain/health.dart';
import 'visuals.dart';

class FitnessReportCard extends StatefulWidget {
  const FitnessReportCard({
    super.key,
    required this.store,
    required this.reportKey,
    required this.contextValue,
    required this.generate,
    this.title = 'AI 健康评估与建议',
  });
  final AppStore store;
  final String reportKey, contextValue, title;
  final Future<bool> Function() generate;
  @override
  State<FitnessReportCard> createState() => _FitnessReportCardState();
}

class _FitnessReportCardState extends State<FitnessReportCard> {
  @override
  void initState() {
    super.initState();
    _generate();
  }

  @override
  void didUpdateWidget(FitnessReportCard old) {
    super.didUpdateWidget(old);
    if (old.contextValue != widget.contextValue ||
        old.reportKey != widget.reportKey) {
      _generate();
    }
  }

  void _generate() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.store.personalizationEnabled &&
          widget.store.fitnessReport(widget.reportKey)?['context'] !=
              widget.contextValue) {
        unawaited(widget.generate());
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.store,
    builder: (context, _) {
      final report = widget.store.fitnessReport(widget.reportKey);
      final loading = widget.store.generatingReport == widget.reportKey;
      return Surface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.title,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            if (report != null) ...[
              Text(report['text'] as String),
              const SizedBox(height: 8),
              Text(
                'MiniMax · ${_date(report['generated_at'])}',
                style: const TextStyle(color: muted, fontSize: 12),
              ),
              if (report['context'] != widget.contextValue)
                const Text('记录已有更新，请重新生成。'),
            ] else
              Text(loading ? '正在结合记录整理评估…' : '结合这段时间的记录，整理练习建议。'),
            if (loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 10),
                child: LinearProgressIndicator(),
              ),
            if (widget.store.fitnessError != null)
              Text(
                widget.store.fitnessError!,
                style: const TextStyle(fontSize: 13),
              ),
            TextButton.icon(
              onPressed: loading || !widget.store.personalizationEnabled
                  ? null
                  : widget.generate,
              icon: const Icon(Icons.auto_awesome_outlined, size: 18),
              label: Text(
                !widget.store.personalizationEnabled
                    ? '请先在我的AI档案开启'
                    : report == null
                    ? '生成评估'
                    : '更新评估',
              ),
            ),
          ],
        ),
      );
    },
  );
}

class TrainingHistoryPage extends StatefulWidget {
  const TrainingHistoryPage({super.key, required this.store});
  final AppStore store;
  @override
  State<TrainingHistoryPage> createState() => _TrainingHistoryPageState();
}

class _TrainingHistoryPageState extends State<TrainingHistoryPage> {
  DateTimeRange? range;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('运动记录')),
    body: ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final all = widget.store.fitnessKnowledge.finished;
        final rows = range == null
            ? all
            : all.where((r) {
                final at = DateTime.tryParse(r['started_at'] as String? ?? '')
                    ?.toLocal();
                return at != null &&
                    !civilDate(at).isBefore(civilDate(range!.start)) &&
                    !civilDate(at).isAfter(civilDate(range!.end));
              }).toList();
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => setState(() => range = null),
                    child: const Text('全部日期'),
                  ),
                  TextButton(
                    onPressed: () => setState(
                      () => range = DateTimeRange(
                        start: widget.store.clock().subtract(
                          const Duration(days: 6),
                        ),
                        end: widget.store.clock(),
                      ),
                    ),
                    child: const Text('最近7天'),
                  ),
                  TextButton.icon(
                    key: const Key('training-date-filter'),
                    onPressed: () async {
                      final dates =
                          all
                              .map(
                                (r) => DateTime.tryParse(
                                  r['started_at'] as String? ?? '',
                                )?.toLocal(),
                              )
                              .whereType<DateTime>()
                              .toList()
                            ..sort();
                      final selected = await showDateRangePicker(
                        context: context,
                        firstDate: dates.isEmpty ? DateTime(2020) : dates.first,
                        lastDate: widget.store.clock(),
                        initialDateRange: range,
                      );
                      if (selected != null && mounted) {
                        setState(() => range = selected);
                      }
                    },
                    icon: const Icon(Icons.date_range, size: 18),
                    label: Text(
                      range == null
                          ? '选择日期'
                          : '${_date(range!.start.toIso8601String()).substring(0, 10)} — ${_date(range!.end.toIso8601String()).substring(0, 10)}',
                    ),
                  ),
                ],
              ),
            ),
            Text('${rows.length} 次训练', style: const TextStyle(color: muted)),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('这段时间没有训练记录。'))
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (context, index) => TrainingRecordTile(
                        store: widget.store,
                        row: rows[index],
                      ),
                    ),
            ),
          ],
        );
      },
    ),
  );
}

class TrainingRecordTile extends StatelessWidget {
  const TrainingRecordTile({super.key, required this.store, required this.row});
  final AppStore store;
  final Map<String, dynamic> row;
  @override
  Widget build(BuildContext context) {
    final average = (row['score_summary'] as Map?)?['average'] as num?;
    return ListTile(
      key: ValueKey('record-${row['id']}'),
      leading: const Icon(Icons.self_improvement),
      title: Text(row['course_title'] as String? ?? '起势练习'),
      subtitle: Text(
        '${_date(row['started_at'])} · ${((row['active_milliseconds'] as num? ?? 0) / 60000).toStringAsFixed(1)} 分钟${average == null ? '' : ' · 匹配度 ${average.toStringAsFixed(1)}'}',
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              TrainingRecordPage(store: store, id: row['id'] as String),
        ),
      ),
    );
  }
}

class TrainingRecordPage extends StatelessWidget {
  const TrainingRecordPage({super.key, required this.store, required this.id});
  final AppStore store;
  final String id;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final row = store.sessions.where((r) => r['id'] == id).firstOrNull;
      if (row == null) {
        return Scaffold(
          appBar: AppBar(title: const Text('训练记录')),
          body: const Center(child: Text('没有找到这条记录。')),
        );
      }
      final summary = Map<String, dynamic>.from(
        row['score_summary'] as Map? ?? {},
      );
      final samples = (row['score_samples'] as List? ?? []).cast<Map>();
      final parts = summary['parts'] as Map? ?? {};
      return Scaffold(
        appBar: AppBar(title: Text(row['course_title'] as String? ?? '起势练习')),
        body: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Text(
              _date(row['started_at']),
              style: const TextStyle(color: muted),
            ),
            const SizedBox(height: 12),
            Surface(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${((row['active_milliseconds'] as num? ?? 0) / 60000).toStringAsFixed(1)} 分钟',
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Text('主动练习时长 · 不含暂停'),
                  Text(
                    '完整动作 ${row['valid_cycles'] ?? '—'} 次 · 有效画面 ${row['coverage'] == null ? '—' : '${((row['coverage'] as num) * 100).round()}%'}',
                  ),
                  const Divider(height: 26),
                  Text(
                    '平均动作匹配度 ${_number(summary['average'])}',
                    style: const TextStyle(fontSize: 20),
                  ),
                  Text(
                    '有效打分 ${summary['count'] ?? 0} 次 · 范围 ${_number(summary['minimum'])}–${_number(summary['maximum'])}',
                  ),
                  if (summary['average'] == null &&
                      row['last_match_score'] != null)
                    Text('最近一次匹配度 ${_number(row['last_match_score'])}'),
                  for (final e in parts.entries)
                    Text('${e.key}：${_number(e.value)}'),
                  const Text(
                    '动作匹配度用于对照课程，不代表专业动作评分。',
                    style: TextStyle(color: muted, fontSize: 12),
                  ),
                  if (samples.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Semantics(
                      label: '评分过程，共${samples.length}次有效打分',
                      child: SizedBox(
                        height: 95,
                        width: double.infinity,
                        child: CustomPaint(painter: _ScorePainter(samples)),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _ScoreSamplesPage(samples: samples),
                        ),
                      ),
                      child: Text('查看全部 ${samples.length} 次打分'),
                    ),
                  ],
                ],
              ),
            ),
            if (store.fitnessEnabled)
              FitnessReportCard(
                store: store,
                reportKey: 'training:$id',
                title: 'AI 训练总结',
                contextValue: jsonEncode(FitnessKnowledge.recordSummary(row)),
                generate: () => store.generateTrainingReport(row),
              ),
          ],
        ),
      );
    },
  );
}

class _ScoreSamplesPage extends StatelessWidget {
  const _ScoreSamplesPage({required this.samples});
  final List<Map> samples;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('全部有效打分')),
    body: ListView.builder(
      itemCount: samples.length,
      itemBuilder: (context, i) {
        final row = samples[i], parts = rowParts(samples[i]);
        return ListTile(
          title: Text('${i + 1}. 匹配度 ${_number(row['score'])}'),
          subtitle: Text(
            '${_date(row['at'])}${row['video_seconds'] == null ? '' : ' · 视频 ${(row['video_seconds'] as num).toStringAsFixed(1)} 秒'}\n$parts',
          ),
        );
      },
    ),
  );
}

String rowParts(Map row) => (row['parts'] as Map? ?? {}).entries
    .map((e) => '${e.key} ${_number(e.value)}')
    .join(' · ');

class _ScorePainter extends CustomPainter {
  _ScorePainter(this.samples);
  final List<Map> samples;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (var i = 0; i < samples.length; i++) {
      final x = samples.length == 1
          ? size.width / 2
          : i / (samples.length - 1) * size.width;
      final y =
          size.height * (1 - (samples[i]['score'] as num).toDouble() / 100);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = green
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_ScorePainter old) => old.samples != samples;
}

class PersonalMemoryPage extends StatelessWidget {
  const PersonalMemoryPage({super.key, required this.store});
  final AppStore store;
  Future<void> edit(BuildContext context, {Map<String, dynamic>? entry}) async {
    final controller = TextEditingController(
      text: entry?['text'] as String? ?? '',
    );
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(entry == null ? '记住我的偏好' : '纠正这条记忆'),
        content: TextField(
          controller: controller,
          maxLength: 200,
          maxLines: 3,
          decoration: const InputDecoration(hintText: '例如：我更喜欢十分钟的基础练习'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result != null && result.isNotEmpty) {
      await store.editPersonalMemory(
        entry?['key'] as String? ??
            'preference-${store.clock().microsecondsSinceEpoch}',
        result.replaceAll('\n', ' '),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('我的AI档案')),
    body: ListenableBuilder(
      listenable: store,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(18),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('持续了解我'),
            subtitle: const Text(
              '结合已允许的对话与训练记录更新偏好、报告和推荐。使用现有 MiniMax 余额，可随时关闭。',
            ),
            value: store.personalizationEnabled,
            onChanged: store.setPersonalization,
          ),
          const Text('档案在手机内保存为“我的AI档案.md”。你可以纠正或忘记任意一条。'),
          const SizedBox(height: 12),
          for (final entry in store.personalMemory.entries)
            Card(
              child: ListTile(
                title: Text(entry['text'] as String),
                subtitle: Text('更新于 ${_date(entry['updated_at'])}'),
                onTap: () => edit(context, entry: entry),
                trailing: IconButton(
                  tooltip: '忘记这条记忆',
                  icon: const Icon(Icons.close),
                  onPressed: () =>
                      store.forgetPersonalMemory(entry['key'] as String),
                ),
              ),
            ),
          if (store.personalMemory.entries.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('告诉助手你的目标或练习偏好，它会逐步记住。'),
            ),
          OutlinedButton.icon(
            onPressed: () => edit(context),
            icon: const Icon(Icons.add),
            label: const Text('补充我的偏好'),
          ),
          TextButton(
            onPressed: store.runFitnessWork,
            child: const Text('现在整理档案'),
          ),
          TextButton(
            onPressed: store.restorePersonalMemory,
            child: const Text('恢复上一版档案'),
          ),
          if (store.memoryFileError != null) ...[
            Text(store.memoryFileError!),
            TextButton(
              onPressed: store.retryMemoryFile,
              child: const Text('重试保存文件'),
            ),
          ],
          if (store.fitnessError != null) Text(store.fitnessError!),
          ExpansionTile(
            title: const Text('查看完整档案'),
            children: [SelectableText(store.personalMemoryMarkdown)],
          ),
        ],
      ),
    ),
  );
}

String _date(dynamic text) {
  final at = DateTime.tryParse(text as String? ?? '')?.toLocal();
  if (at == null) return '日期未留存';
  return '${at.year}-${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')} ${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
}

String _number(dynamic number) =>
    number is num ? number.toStringAsFixed(1) : '—';
