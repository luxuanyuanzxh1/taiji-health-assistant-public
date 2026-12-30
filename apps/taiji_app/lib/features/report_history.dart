import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../domain/domain.dart';
import 'visuals.dart';

class ReportHistory extends StatelessWidget {
  const ReportHistory({
    super.key,
    required this.period,
    required this.start,
    required this.end,
    required this.today,
    required this.saved,
    required this.current,
    required this.preview,
  });

  final int period;
  final DateTime start, end, today;
  final Map<DateTime, Map<String, dynamic>> saved;
  final StateSnapshot? current;
  final bool preview;

  bool _isLive(DateTime day) => day == today && current != null;

  EightState? _state(DateTime day) => _isLive(day)
      ? current!.state
      : EightState.values
            .where((state) => state.name == saved[day]?['state'])
            .firstOrNull;

  String _date(DateTime day) => '${day.year}年${day.month}月${day.day}日';

  void _showDay(BuildContext context, DateTime day) {
    final state = _state(day);
    final snapshot = saved[day];
    final text = state == null
        ? (preview && _isLive(day) ? '坤' : '— · 暂不定态')
        : '${state.chineseName} · ${state.label}';
    final String detail;
    if (_isLive(day)) {
      detail = state == null ? '' : '根据今日可比记录计算。';
    } else if (snapshot == null) {
      detail = '这一天没有已保存的状态。';
    } else {
      detail = '这是${_date(day)}当时保存的判定，之后的同步更改未在此重新核对。';
    }
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_date(day)),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text,
                key: const Key('report-day-state'),
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 20,
                ),
              ),
              if (detail.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(detail),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Widget _day(BuildContext context, DateTime day, double width) {
    final state = _state(day);
    final selected = day == today;
    final displayState =
        state ?? (preview && _isLive(day) ? EightState.kun : null);
    final symbol = displayState?.chineseName ?? '—';
    return SizedBox(
      width: width,
      child: Semantics(
        label: '${_date(day)}，${displayState?.chineseName ?? "无可用状态"}',
        button: true,
        child: InkWell(
          key: ValueKey(
            'history-day-${day.toIso8601String().split("T").first}',
          ),
          borderRadius: BorderRadius.circular(8),
          onTap: () => _showDay(context, day),
          child: ExcludeSemantics(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  margin: const EdgeInsets.symmetric(vertical: 2),
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: displayState == null
                        ? Colors.transparent
                        : selected
                        ? green
                        : sage,
                    border: Border.all(
                      color: displayState == null
                          ? muted.withValues(alpha: .4)
                          : Colors.transparent,
                    ),
                  ),
                  child: Text(
                    symbol,
                    style: TextStyle(
                      fontFamily: kIsWeb ? 'TaijiSans' : 'Songti SC',
                      fontWeight: FontWeight.w600,
                      color: selected && displayState != null
                          ? Colors.white
                          : green,
                    ),
                  ),
                ),
                Text(
                  '${day.month}/${day.day}',
                  style: const TextStyle(color: muted, fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<DateTime> _dates(DateTime first, DateTime last) => [
    for (
      var date = first;
      !date.isAfter(last);
      date = date.add(const Duration(days: 1))
    )
      date,
  ];

  void _showMonth(BuildContext context, DateTime month) {
    final nextMonth = DateTime.utc(month.year, month.month + 1);
    final last = nextMonth.isAfter(end)
        ? end
        : nextMonth.subtract(const Duration(days: 1));
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: .65,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 0, 6),
                    child: Text(
                      '${month.year}年${month.month}月 · 状态历史',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭月份',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: LayoutBuilder(
                  builder: (context, box) {
                    final width =
                        box.maxWidth /
                        (MediaQuery.textScalerOf(context).scale(1) > 1.5
                            ? 3
                            : 7);
                    return Wrap(
                      runSpacing: 6,
                      children: [
                        for (final date in _dates(month, last))
                          _day(context, date, width),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      final isHalf = period == 3;
      final width = (box.maxWidth / (isHalf ? 6 : 7))
          .clamp(scale > 1.5 ? 88.0 : 40.0, double.infinity)
          .toDouble();
      final first = period <= 1 ? end.subtract(const Duration(days: 6)) : start;
      if (!isHalf) {
        return SingleChildScrollView(
          key: ValueKey('history-strip-$period-$first'),
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final day in _dates(first, end)) _day(context, day, width),
            ],
          ),
        );
      }
      final months = [
        for (var i = 0; i < 6; i++) DateTime.utc(start.year, start.month + i),
      ];
      return SingleChildScrollView(
        key: ValueKey('history-months-$first'),
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final month in months)
              Builder(
                builder: (context) {
                  final last = DateTime.utc(month.year, month.month + 1, 0);
                  final known = _dates(
                    month,
                    last.isAfter(end) ? end : last,
                  ).where((day) => _state(day) != null).length;
                  return SizedBox(
                    width: width,
                    child: TextButton(
                      key: ValueKey(
                        'history-month-${month.year}-${month.month}',
                      ),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        minimumSize: const Size(0, 44),
                      ),
                      onPressed: () => _showMonth(context, month),
                      child: Column(
                        children: [
                          Text(
                            '${month.month}月',
                            style: const TextStyle(
                              color: green,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            known == 0 ? '—' : '$known 天',
                            style: const TextStyle(color: muted, fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
          ],
        ),
      );
    },
  );
}
