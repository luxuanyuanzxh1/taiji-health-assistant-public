import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/domain.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;

void main() {
  testWidgets(
    'calendar periods include leap day without overlap and count only saved days',
    (tester) async {
      final persistence = MemoryPersistence();
      await persistence.save('settings', {'firstRun': false});
      await persistence.save('healthkit', {
        'days': [
          for (final (date, sleep) in [
            (DateTime.utc(2024, 2, 29), 420.0),
            (DateTime.utc(2023, 9, 30), 300.0),
          ])
            HealthDay(
              date: date,
              sleepMinutes: sleep,
              source: 'test.watch',
              zone: 'UTC',
            ).toJson(),
        ],
      });
      final store = AppStore(persistence, clock: () => DateTime(2024, 3, 10));
      await store.initialize();
      final bridge = TestBridge();
      await tester.pumpWidget(TaijiApp(store: store, bridge: bridge));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byKey(const Key('tab-records')));
      await tester.tap(find.byKey(const Key('tab-records')));
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      String value(String key) =>
          tester.widget<Text>(find.byKey(Key(key))).data!;
      await tap(find.text('月'));
      expect(value('report-range'), '2024年3月1日 — 3月10日');
      expect(value('sleep-average'), '—');
      await tap(find.byTooltip('上一期间'));
      expect(value('report-range'), '2024年2月1日 — 2月29日');
      expect(value('sleep-average'), '7小时0分');
      await tap(find.text('六个月'));
      expect(value('report-range'), '2023年10月1日 — 2024年3月10日');
      expect(value('sleep-average'), '7小时0分');
      await tap(find.byTooltip('上一期间'));
      expect(value('report-range'), '2023年4月1日 — 9月30日');
      expect(value('sleep-average'), '5小时0分');
      await tap(find.byTooltip('下一期间'));
      expect(value('sleep-average'), '7小时0分');
      expect(find.text('来源与记录明细'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await bridge.source.close();
    },
  );
  testWidgets(
    'switching a historical source also switches the saved regularity',
    (tester) async {
      final persistence = MemoryPersistence();
      final entries = [('watch-a', 360.0, 15), ('watch-b', 480.0, 105)];
      await persistence.save('settings', {'firstRun': false});
      await persistence.save('healthkit', {
        'days': [
          for (final (source, sleep, _) in entries)
            HealthDay(
              date: DateTime.utc(2024, 2, 29),
              sleepMinutes: sleep,
              source: source,
              zone: 'UTC',
              revisionStatus: 'not_reconciled',
            ).toJson(),
        ],
        'snapshots': [
          for (final (source, _, shift) in entries)
            {
              'as_of': '2024-02-29T12:00:00',
              'source': source,
              'zone': 'UTC',
              'state': 'insufficient_data',
              'regularity': {'raw': shift},
            },
        ],
      });
      final store = AppStore(persistence, clock: () => DateTime(2024, 3, 10));
      await store.initialize();
      final bridge = TestBridge();
      await tester.pumpWidget(TaijiApp(store: store, bridge: bridge));
      await tester.pumpAndSettle();
      Future<void> tap(Finder target) async {
        await tester.ensureVisible(target);
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      await tap(find.byKey(const Key('tab-records')));
      await tap(find.text('月'));
      await tap(find.byTooltip('上一期间'));
      final sourcePicker = find.byType(DropdownButtonFormField<String>);
      expect(sourcePicker, findsOneWidget);
      final firstSleep = tester
          .widget<Text>(find.byKey(const Key('sleep-average')))
          .data;
      final firstIsA = firstSleep == '6小时0分';
      expect(firstSleep, isIn(['6小时0分', '8小时0分']));
      expect(find.text('偏移 ${firstIsA ? 15 : 105} 分钟'), findsOneWidget);
      expect(find.textContaining('含历史快照'), findsOneWidget);
      await tap(sourcePicker);
      final opposite = 'watch-${firstIsA ? "b" : "a"}';
      final menu = find.textContaining(opposite).last;
      await tap(menu);
      expect(
        tester.widget<Text>(find.byKey(const Key('sleep-average'))).data,
        firstIsA ? '8小时0分' : '6小时0分',
      );
      expect(find.text('偏移 ${firstIsA ? 105 : 15} 分钟'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await bridge.source.close();
    },
  );
  for (final scale in [1.0, 3.0]) {
    testWidgets(
      'phone report timeline follows the selected dates and opens day and month at $scale',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(390, 844);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final p = MemoryPersistence();
        await p.save('settings', {'firstRun': false});
        await p.save('healthkit', {
          'days': [
            for (final day in [
              DateTime.utc(2024, 2, 28),
              DateTime.utc(2024, 3, 8),
            ])
              HealthDay(
                date: day,
                sleepMinutes: 445,
                source: 'fixture.watch',
                zone: 'UTC',
              ).toJson(),
          ],
          'snapshots': [
            for (final date in ['2024-02-28', '2024-03-08'])
              {
                'as_of': '${date}T11:00:00',
                'source': 'fixture.watch',
                'zone': 'UTC',
                'state': 'qian',
              },
          ],
        });
        final store = AppStore(p, clock: () => DateTime(2024, 3, 10));
        await store.initialize();
        final bridge = TestBridge();
        await tester.pumpWidget(TaijiApp(store: store, bridge: bridge));
        await tester.pumpAndSettle();
        Future<void> tap(Finder target) async {
          await tester.ensureVisible(target);
          await tester.tap(target);
          await tester.pumpAndSettle();
        }

        Finder day(String iso) => find.byKey(ValueKey('history-day-$iso'));
        Finder month(int number) =>
            find.byKey(ValueKey('history-month-2024-$number'));
        Future<void> dialogDay(String iso, String state) async {
          await tap(day(iso));
          expect(
            tester.widget<Text>(find.byKey(const Key('report-day-state'))).data,
            state,
          );
        }

        await tap(find.byKey(const Key('tab-records')));
        expect(find.textContaining('有效记录至 2024年3月8日'), findsNothing);
        if (scale == 1) {
          final regularity = find.text('作息规律');
          expect(tester.getBottomLeft(regularity).dy, lessThan(760));
        }
        expect(day('2024-03-03'), findsNothing);
        await dialogDay('2024-03-08', '乾 · 活跃平稳');
        expect(find.textContaining('2024年3月8日当时保存'), findsOneWidget);
        await tap(find.text('关闭'));
        await tap(find.byTooltip('上一期间'));
        expect(day('2024-03-08'), findsNothing);
        await dialogDay('2024-03-03', '— · 暂不定态');
        expect(find.text('这一天没有已保存的状态。'), findsOneWidget);
        await tap(find.text('关闭'));
        await tap(find.text('日'));
        await tap(find.byTooltip('上一期间'));
        expect(day('2024-03-03'), findsOneWidget);
        expect(day('2024-03-10'), findsNothing);
        await tap(find.text('月'));
        await tap(find.byTooltip('上一期间'));
        expect(day('2024-02-29'), findsOneWidget);
        await dialogDay('2024-02-28', '乾 · 活跃平稳');
        await tap(find.text('关闭'));
        await tap(find.text('六个月'));
        expect(
          find.byKey(const ValueKey('history-month-2023-10')),
          findsOneWidget,
        );
        await tap(month(2));
        await dialogDay('2024-02-28', '乾 · 活跃平稳');
        await tap(find.text('关闭'));
        await tap(find.byTooltip('关闭月份'));
        await tap(month(1));
        await dialogDay('2024-01-01', '— · 暂不定态');
        await tap(find.text('关闭'));
        await tap(find.byTooltip('关闭月份'));
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await bridge.source.close();
      },
    );
  }
}
