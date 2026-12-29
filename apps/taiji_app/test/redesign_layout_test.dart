import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/app/taiji_app.dart';
import 'package:taiji_app/data/app_store.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;

void main() {
  testWidgets('home shortcuts remain tappable on a short screen', (t) async {
    t.view.physicalSize = const Size(800, 600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    final disk = MemoryPersistence();
    await disk.save('settings', {'firstRun': false});
    final store = AppStore(disk);
    await store.initialize();
    final bridge = TestBridge();
    await t.pumpWidget(TaijiApp(store: store, bridge: bridge));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('tab-records')).hitTestable(), findsOneWidget);
    expect(
      find.byKey(const Key('tab-companion')).hitTestable(),
      findsOneWidget,
    );
    await t.pumpWidget(const SizedBox());
    await bridge.source.close();
  });
  testWidgets('practice action and all profile rows fit a standard iPhone', (
    t,
  ) async {
    t.view.physicalSize = const Size(393, 852);
    t.view.devicePixelRatio = 1;
    t.view.padding = const FakeViewPadding(top: 48, bottom: 34);
    t.view.viewPadding = const FakeViewPadding(top: 48, bottom: 34);
    addTearDown(t.view.resetPhysicalSize);
    addTearDown(t.view.resetDevicePixelRatio);
    addTearDown(t.view.resetPadding);
    addTearDown(t.view.resetViewPadding);
    final disk = MemoryPersistence();
    await disk.save('settings', {'firstRun': false});
    final store = AppStore(disk);
    await store.initialize();
    final bridge = TestBridge();
    await t.pumpWidget(TaijiApp(store: store, bridge: bridge));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('tab-practice')));
    await t.pumpAndSettle();
    expect(
      find.byKey(const Key('practice-prepare')).hitTestable(),
      findsOneWidget,
    );
    expect(
      t.getBottomLeft(find.byKey(const Key('practice-prepare'))).dy,
      lessThanOrEqualTo(t.getTopLeft(find.byType(NavigationBar)).dy - 8),
    );
    await t.tap(find.byKey(const Key('tab-profile')));
    await t.pumpAndSettle();
    expect(find.text('关于太极').hitTestable(), findsOneWidget);
    final aboutRow = find.ancestor(
      of: find.text('关于太极'),
      matching: find.byType(ListTile),
    );
    expect(
      t.getBottomLeft(aboutRow).dy,
      lessThanOrEqualTo(t.getTopLeft(find.byType(NavigationBar)).dy - 8),
    );
    await t.pumpWidget(const SizedBox());
    await bridge.source.close();
  });
  testWidgets(
    'long chat opens at newest message and does not interrupt manual reading',
    (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      final disk = MemoryPersistence();
      await disk.save('settings', {'firstRun': false});
      await disk.save('healthkit', {
        'chat': [
          for (var i = 0; i < 30; i++) {'role': 'user', 'text': '合成消息 $i'},
        ],
      });
      final store = AppStore(disk);
      await store.initialize();
      final bridge = TestBridge();
      await t.pumpWidget(TaijiApp(store: store, bridge: bridge));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('tab-companion')));
      await t.pumpAndSettle();
      expect(find.text('合成消息 29').hitTestable(), findsOneWidget);
      final scroll = t
          .widget<SingleChildScrollView>(
            find.byKey(const Key('page-companion')),
          )
          .controller!;
      await t.drag(
        find.byKey(const Key('page-companion')),
        const Offset(0, 500),
      );
      await t.pumpAndSettle();
      final before = scroll.offset;
      expect(before, lessThan(scroll.position.maxScrollExtent - 48));
      await store.sendMessage('新的合成消息');
      await t.pumpAndSettle();
      expect(scroll.offset, closeTo(before, 1));
      await t.pumpWidget(const SizedBox());
      await bridge.source.close();
    },
  );
}
