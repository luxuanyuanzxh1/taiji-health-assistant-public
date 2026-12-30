import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/domain.dart';
import 'package:taiji_app/features/pages.dart';
import 'package:taiji_app/main.dart' show bootstrap;

import 'app_flow_test.dart' show MemoryPersistence;
import 'course_media_fixture.dart';
import 'daily_controller_test.dart' show TestBridge;

const _enabled = bool.fromEnvironment('TAIJI_PRESENTATION');
final _now = DateTime(2026, 11, 5);
final _preview = find.byKey(const Key('report-preview'));

class _Unreadable extends MemoryPersistence {
  @override
  Future<Map<String, dynamic>?> load(String mode) async =>
      throw StateError('offline');
}

class _StartupBridge extends TestBridge {
  int imports = 0;
  int writes = 0;
  @override
  Future<Map<String, dynamic>?> load(String mode) async =>
      mode == 'settings' ? {'firstRun': false} : null;
  @override
  Future<void> save(String mode, Map<String, dynamic> payload) async {
    writes++;
  }

  @override
  Future<void> prepareRecordImport() async {
    imports++;
  }

  @override
  Future<void> writePersonalMemory(String markdown) async {
    writes++;
  }
}

Future<AppStore> _report(WidgetTester t, MemoryPersistence persistence) async {
  final store = AppStore(persistence, clock: () => _now);
  await store.initialize();
  final bridge = TestBridge();
  addTearDown(bridge.source.close);
  addTearDown(store.dispose);
  await t.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: FeaturePage(
          route: 'records',
          store: store,
          bridge: bridge,
          open: (_) async {},
          start: () async {},
        ),
      ),
    ),
  );
  await t.pumpAndSettle();
  return store;
}

String? _sleep(WidgetTester t) =>
    t.widget<Text>(find.byKey(const Key('sleep-average'))).data;

Future<void> _tap(WidgetTester t, Finder target) async {
  await t.ensureVisible(target);
  await t.tap(target);
  await t.pumpAndSettle();
}

void main() {
  testWidgets('presentation values appear only in report and are not saved', (
    t,
  ) async {
    final persistence = MemoryPersistence();
    final store = await _report(t, persistence);
    expect(find.byKey(const Key('sleep-average')), findsOneWidget);
    if (_enabled) {
      expect(_preview, findsOneWidget);
      expect(find.textContaining('演示数据'), findsOneWidget);
      expect(_sleep(t), isNot('—'));
      expect(_sleep(t), '7小时30分');
      expect(find.text('日均主睡眠 · 7/7 天'), findsOneWidget);
      expect(find.byKey(const Key('state-detail')), findsOneWidget);
      expect(find.text('坤'), findsWidgets);
      expect(store.snapshot.state, isNull);
      expect(find.text('AI 健康评估与建议'), findsNothing);
    } else {
      expect(_preview, findsNothing);
      expect(_sleep(t), '—');
      expect(find.text('日均主睡眠 · 0/7 天'), findsOneWidget);
    }
    await _tap(t, find.text('日'));
    expect(_sleep(t), _enabled ? '7小时0分' : '—');
    await _tap(t, find.text('周'));
    await _tap(t, find.byTooltip('上一期间'));
    expect(_sleep(t), '—');
    await _tap(t, find.byTooltip('下一期间'));
    expect(_sleep(t), _enabled ? '7小时30分' : '—');
    expect(store.mode, DataMode.healthkit);
    expect(store.days, isEmpty);
    expect(store.reportDays, isEmpty);
    expect(store.sessions, isEmpty);
    expect(store.snapshots, isEmpty);
    expect(store.snapshot.state, isNull);
    expect(persistence.values, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  for (final fitness in [true, false]) {
    testWidgets('saved data wins and a gap stays empty (fitness=$fitness)', (
      t,
    ) async {
      final p = MemoryPersistence();
      final day = HealthDay(
        date: _now.subtract(const Duration(days: 7)),
        sleepMinutes: 365,
        source: 'fixture.watch',
        zone: 'UTC',
      );
      p.values['healthkit'] = {
        'days': [day.toJson()],
        'fitnessEnabled': fitness,
      };
      final original = await p.load('healthkit');
      final store = await _report(t, p);
      expect(_preview, findsNothing);
      expect(_sleep(t), '—');
      await _tap(t, find.byTooltip('上一期间'));
      expect(_preview, findsNothing);
      expect(_sleep(t), '6小时5分');
      expect(store.days.single.sleepMinutes, 365);
      expect(p.values['healthkit'], original);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('fitness alone does not control report preview', (t) async {
    final p = MemoryPersistence();
    p.values['healthkit'] = {'fitnessEnabled': true};
    await _report(t, p);
    expect(_preview, _enabled ? findsOneWidget : findsNothing);
    expect(_sleep(t), _enabled ? '7小时30分' : '—');
    expect(p.values['healthkit'], {'fitnessEnabled': true});
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('failed storage reads never look like empty demo accounts', (
    t,
  ) async {
    final p = _Unreadable();
    final store = await _report(t, p);
    expect(store.loadFailed, isTrue);
    expect(_preview, findsNothing);
    expect(_sleep(t), '—');
    expect(p.values, isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  testWidgets(
    'an empty sync receipt cannot be replaced by preview measurements',
    (t) async {
      final p = MemoryPersistence();
      p.values['healthkit'] = {
        'healthReceipt': {'summary_days': 0},
      };
      final store = await _report(t, p);
      expect(_preview, findsNothing);
      expect(_sleep(t), '—');
      expect(store.days, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );

  testWidgets('a training log prevents preview even without health samples', (
    t,
  ) async {
    final p = MemoryPersistence();
    p.values['healthkit'] = {
      'sessions': [
        {
          'id': 'local-training',
          'started_at': _now.toIso8601String(),
          'status': 'finished',
          'active_milliseconds': 150000,
        },
      ],
    };
    final saved = await p.load('healthkit');
    final store = await _report(t, p);
    expect(_preview, findsNothing);
    expect(_sleep(t), '—');
    expect(store.sessions, hasLength(1));
    expect(p.values['healthkit'], saved);
    await t.pumpWidget(const SizedBox());
  });

  for (final measured in [true, false]) {
    testWidgets('v1 samples are excluded from report UI (measured=$measured)', (
      t,
    ) async {
      final p = MemoryPersistence();
      const id = 'training-2026-11-04-1';
      final old = HealthDay(
        date: _now.subtract(const Duration(days: 1)),
        sleepMinutes: 505,
        source: 'App记录',
        zone: 'Asia/Shanghai',
      );
      p.values['healthkit'] = {
        'fitnessImportVersion': 1,
        'fitnessEnabled': true,
        'days': [
          old.toJson(),
          if (measured)
            {
              ...HealthDay(
                date: _now,
                source: 'watch',
                zone: 'UTC',
                sleepMinutes: 390,
              ).toJson(),
              'exercise_minutes': 60,
              'field_sources': {'exercise_minutes': 'App记录'},
            },
        ],
        'aiDayIds': [old.id],
        'sessions': [
          {
            'id': id,
            'started_at': _now.toIso8601String(),
            'active_milliseconds': 120000,
            'status': 'finished',
          },
        ],
        'aiRecordIds': [id],
      };
      final before = await p.load('healthkit');
      final store = await _report(t, p);
      final preview = !measured && _enabled;
      expect(_preview, preview ? findsOneWidget : findsNothing);
      expect(
        _sleep(t),
        measured
            ? '6小时30分'
            : preview
            ? '7小时30分'
            : '—',
      );
      expect(find.text('尚无已完成训练'), findsOneWidget);
      expect(find.text('60 分钟'), findsNothing);
      if (!preview) {
        expect(find.text('坤'), findsNothing);
        expect(find.text('累计 · 0/7 天'), findsOneWidget);
      }
      expect(store.sessions, isEmpty);
      expect(store.snapshot.state, isNull);
      expect(p.values['healthkit'], before);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('available courses never seed history in either build', (
    t,
  ) async {
    final media = CourseMediaFixture()
      ..available = ['001']
      ..user.addAll([
        {'id': 'local', 'title': '练习文件', 'kind': 'file'},
        {'id': 'link-only', 'title': '外部课程', 'kind': 'link'},
      ]);
    media.install();
    final bridge = _StartupBridge();
    addTearDown(bridge.source.close);
    final store = (await t.runAsync(() => bootstrap(bridge: bridge)))!;
    addTearDown(store.dispose);
    await t.pumpAndSettle();
    expect(_preview, findsNothing);
    await _tap(t, find.byKey(const Key('tab-records')));
    expect(_preview, _enabled ? findsOneWidget : findsNothing);
    expect(_sleep(t), _enabled ? '7小时30分' : '—');
    expect(
      store.fitnessCourses.map((c) => c['id']),
      _enabled ? isEmpty : orderedEquals(['001', 'local']),
    );
    expect(store.personalizationEnabled, isFalse);
    expect(bridge.imports, 0);
    expect(bridge.writes, 0);
    expect(store.days, isEmpty);
    expect(store.sessions, isEmpty);
    expect(store.snapshot.state, isNull);
    if (_enabled) {
      expect(media.calls, isNot(contains('listAvailableBuiltIns')));
    } else {
      expect(media.calls, contains('listAvailableBuiltIns'));
    }
    await t.pumpWidget(const SizedBox());
  });
}
