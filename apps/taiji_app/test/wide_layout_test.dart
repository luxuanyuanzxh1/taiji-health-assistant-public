import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/app_store.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;
import 'course_media_fixture.dart';

void main() {
  testWidgets(
    'desktop navigation keeps home courses and profile reachable without overflow',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      CourseMediaFixture().install();
      final disk = MemoryPersistence();
      await disk.save('settings', {'firstRun': false});
      final store = AppStore(disk);
      await store.initialize();
      await tester.pumpWidget(TaijiApp(store: store, bridge: TestBridge()));
      await tester.pumpAndSettle();
      expect(find.byType(NavigationRail), findsOneWidget);
      await tester.tap(find.byKey(const Key('tab-profile')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('page-profile')), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
    },
  );
  testWidgets(
    'wide onboarding stays readable instead of stretching across desktop',
    (tester) async {
      tester.view.physicalSize = const Size(1440, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      await tester.pumpWidget(TaijiApp(store: store, bridge: TestBridge()));
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byKey(const ValueKey('page-onboarding'))).width,
        lessThanOrEqualTo(700),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      store.dispose();
    },
  );
}
