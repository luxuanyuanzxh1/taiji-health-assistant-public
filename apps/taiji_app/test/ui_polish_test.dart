import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/features/camera_preview.dart';
import 'package:taiji_app/features/pages.dart';
import 'package:taiji_app/domain/domain.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'astra_round2_training_test.dart'
    show ready, openPreparation, startAfterCountdown;
import 'course_media_fixture.dart';
import 'course_training_store_test.dart' show ReferenceCamera;

void main() {
  final imageKey = GlobalKey();

  setUpAll(() async {
    if (!const bool.fromEnvironment('TAIJI_UI_CAPTURE')) return;
    final sans = FontLoader('PingFang SC')
      ..addFont(
        File(const String.fromEnvironment('TAIJI_UI_FONT'))
            .readAsBytes()
            .then((bytes) => ByteData.sublistView(bytes)),
      );
    final serif = FontLoader('Songti SC')
      ..addFont(
        File('/System/Library/Fonts/Supplemental/Songti.ttc')
            .readAsBytes()
            .then((bytes) => ByteData.sublistView(bytes)),
      );
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    final fallback = FontLoader('Ahem')
      ..addFont(
        File(const String.fromEnvironment('TAIJI_UI_FONT'))
            .readAsBytes()
            .then((bytes) => ByteData.sublistView(bytes)),
      );
    await Future.wait([
      sans.load(),
      serif.load(),
      icons.load(),
      fallback.load(),
    ]);
  });

  Future<void> capture(WidgetTester t, String name) async {
    if (!const bool.fromEnvironment('TAIJI_UI_CAPTURE')) return;
    await t.pump();
    final boundary =
        imageKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    await t.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final dir = Directory('../../reports/ui-polish-20261106');
      await dir.create(recursive: true);
      await File('${dir.path}/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  setUp(() => CourseMediaFixture().install());

  testWidgets('memory and training history have one navigation bar', (t) async {
    final store = await ready(
      MemoryPersistence(),
      () => DateTime.utc(2026, 11, 6),
    );
    final bridge = ReferenceCamera();
    await t.pumpWidget(TaijiApp(store: store, bridge: bridge));
    await t.pumpAndSettle();
    for (final route in ['memory', 'training-history']) {
      final dynamic shell = t.state(find.byType(TaijiShell));
      unawaited(shell.open(route) as Future<void>);
      await t.pumpAndSettle();
      expect(find.byType(AppBar), findsOneWidget);
      await t.tap(find.byTooltip('返回'));
      await t.pumpAndSettle();
    }
    await t.pumpWidget(const SizedBox());
    await bridge.source.close();
  });

  testWidgets('home cards push sliding pages and return to the same home', (
    t,
  ) async {
    t.view.physicalSize = const Size(393, 852);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = await ready(
      MemoryPersistence(),
      () => DateTime.utc(2026, 11, 6),
    );
    final bridge = ReferenceCamera();
    await t.pumpWidget(
      RepaintBoundary(
        key: imageKey,
        child: TaijiApp(store: store, bridge: bridge),
      ),
    );
    await t.pumpAndSettle();
    final home = t.state(find.byType(FeaturePage));
    for (final route in ['companion', 'records']) {
      final card = find.byKey(
        Key(route == 'companion' ? 'tab-companion' : 'tab-records'),
      );
      await t.ensureVisible(card);
      await t.tap(card);
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      final page = find.byWidgetPredicate(
        (w) => w is FeaturePage && w.route == route,
      );
      final modal = ModalRoute.of(t.element(page))!;
      expect(modal, isA<CupertinoPageRoute<void>>());
      expect(modal.animation!.value, inExclusiveRange(0, 1));
      expect(t.getTopLeft(page).dx, greaterThan(0));
      await t.pumpAndSettle();
      await capture(t, route);
      await t.tap(find.byTooltip('返回').last);
      await t.pumpAndSettle();
      expect(t.state(find.byType(FeaturePage)), same(home));
    }
    await t.pumpWidget(const SizedBox());
    await bridge.source.close();
  });

  testWidgets('countdown keeps the same route, camera and course preview', (
    t,
  ) async {
    t.view.physicalSize = const Size(393, 852);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = await ready(
      MemoryPersistence(),
      () => DateTime.utc(2026, 11, 6),
    );
    store.practiceCourseId = '059';
    store.practiceCourseTitle = '陈氏第十一式·云手';
    final bridge = ReferenceCamera();
    await t.pumpWidget(
      RepaintBoundary(
        key: imageKey,
        child: TaijiApp(store: store, bridge: bridge),
      ),
    );
    await t.pumpAndSettle();
    await openPreparation(t);
    final route = ModalRoute.of(t.element(find.byType(CameraPreview)));
    final camera = t.element(find.byType(CameraPreview));
    final video = t.element(find.byType(CourseVideoPreview));
    await capture(t, 'training-prepare');
    await startAfterCountdown(t);
    await t.pumpAndSettle();
    expect(store.active?.status, TrainingStatus.running);
    expect(ModalRoute.of(t.element(find.byType(CameraPreview))), same(route));
    expect(t.element(find.byType(CameraPreview)), same(camera));
    expect(t.element(find.byType(CourseVideoPreview)), same(video));
    expect(bridge.stops, 0);
    expect(find.byKey(const Key('pause-resume')), findsOneWidget);
    await capture(t, 'training-running');
    await t.tap(find.byKey(const Key('pause-resume')));
    await t.pumpAndSettle();
    expect(store.active?.status, TrainingStatus.paused);
    expect(find.text('继续'), findsOneWidget);
    await t.tap(find.byKey(const Key('pause-resume')));
    await t.pumpAndSettle();
    expect(store.active?.status, TrainingStatus.running);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(store.active?.status, TrainingStatus.paused);
    expect(bridge.stops, greaterThan(0));
    await t.pumpWidget(const SizedBox());
    await bridge.source.close();
  });

  testWidgets('course arrow opens detail with matching monochrome buttons', (
    t,
  ) async {
    t.view.physicalSize = const Size(393, 852);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final store = await ready(
      MemoryPersistence(),
      () => DateTime.utc(2026, 11, 6),
    );
    final bridge = ReferenceCamera();
    await t.pumpWidget(
      RepaintBoundary(
        key: imageKey,
        child: TaijiApp(store: store, bridge: bridge),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('开始太极'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '序言');
    await t.pumpAndSettle();
    final arrow = find.byKey(const Key('course-1'));
    await t.ensureVisible(arrow);
    await t.tap(arrow);
    await t.pumpAndSettle();
    expect(find.text('课程详情'), findsOneWidget);
    final primary = find.byKey(const Key('course-start'));
    final secondary = find.byKey(const Key('course-camera'));
    expect(t.getSize(primary), t.getSize(secondary));
    expect(t.getSize(primary).height, greaterThanOrEqualTo(56));
    if (const bool.fromEnvironment('TAIJI_UI_CAPTURE')) {
      await t.runAsync(
        () => precacheImage(
          const AssetImage('assets/course_covers/001.jpg'),
          imageKey.currentContext!,
        ),
      );
    }
    await capture(t, 'course-detail');
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpAndSettle();
    await t.ensureVisible(secondary);
    await capture(t, 'course-detail-large-text');
    expect(t.takeException(), isNull);
    await t.pumpWidget(const SizedBox());
    await bridge.source.close();
  });
}
