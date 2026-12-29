import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/data/daily_features_controller.dart';
import 'package:taiji_app/domain/domain.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;

class ReminderFailure extends TestBridge {
  bool fail = true;
  @override
  Future<BridgeReply> reminderStatus() async => fail
      ? const BridgeReply('error', '合成查询失败')
      : const BridgeReply('ok', '', {'enabled': true});
}

void main() {
  test('failed reminder query has an error terminal state and retry recovers', () async {
    final b = ReminderFailure();
    final c = DailyFeaturesController(b);
    await c.initialize();
    // A failed query must replace the success status, not silently preserve it.
    expect(c.reminder['query_error'], '合成查询失败');
    b.fail = false;
    await c.refresh();
    expect(c.reminder['enabled'], true);
    b.fail = true;
    await c.refresh();
    expect(c.reminder['enabled'], isNull);
    expect(c.reminder['query_error'], '合成查询失败');
    c.dispose();
    await b.source.close();
  });
  testWidgets('full-height chart bars fit at triple text scale', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 3;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    final p = MemoryPersistence();
    await p.save('settings', {'firstRun': false});
    await p.save('healthkit', {
      'days': [
        for (var i = 0; i < 7; i++)
          HealthDay(
            date: DateTime.utc(2026, 11, 5).subtract(Duration(days: i)),
            sleepMinutes: 720,
            exerciseMinutes: 90,
            source: 'watch',
            zone: 'UTC',
          ).toJson(),
      ],
    });
    final s = AppStore(p, clock: () => DateTime(2026, 11, 5));
    await s.initialize();
    final b = TestBridge();
    await t.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(textScaler: TextScaler.linear(3)),
        child: TaijiApp(store: s, bridge: b),
      ),
    );
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('tab-records')));
    await t.tap(find.byKey(const Key('tab-records')));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(
      find.text('运动'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await b.source.close();
  });
  testWidgets(
    'historical period selects its own source even when today is unknown',
    (tester) async {
      final p = MemoryPersistence();
      await p.save('settings', {'firstRun': false});
      await p.save('healthkit', {
        'days': [
          HealthDay(
            date: DateTime.utc(2026, 9, 30),
            sleepMinutes: 420,
            source: 'old-watch',
            zone: 'UTC',
          ).toJson(),
        ],
      });
      final s = AppStore(p, clock: () => DateTime(2026, 11, 5));
      await s.initialize();
      final b = TestBridge();
      await tester.pumpWidget(TaijiApp(store: s, bridge: b));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tab-records')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('上一期间'));
      for (var i = 0; i < 5; i++) {
        await tester.tap(find.byTooltip('上一期间'));
        await tester.pumpAndSettle();
      }
      expect(
        tester.widget<Text>(find.byKey(const Key('sleep-average'))).data,
        '7小时0分',
      );
      await tester.pumpWidget(const SizedBox());
      await b.source.close();
    },
  );
  testWidgets('sleep goal remains reachable from profile', (tester) async {
    final p = MemoryPersistence();
    await p.save('settings', {'firstRun': false});
    final s = AppStore(p);
    await s.initialize();
    final b = TestBridge();
    await tester.pumpWidget(TaijiApp(store: s, bridge: b));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('tab-profile')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const Key('goal')));
    await tester.tap(find.byKey(const Key('goal')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('save-goal')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await b.source.close();
  });
}
