import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/features/pages.dart';
import 'package:taiji_app/domain/health.dart';

import 'app_flow_test.dart' show MemoryPersistence;
import 'daily_controller_test.dart' show TestBridge;

void main() {
  for (final scale in [1.0, 3.0]) {
    for (final route in ['records', 'health']) {
      testWidgets('long same-name source on $route at $scale', (t) async {
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(375, 812);
        addTearDown(t.view.resetDevicePixelRatio);
        addTearDown(t.view.resetPhysicalSize);
        const prefix =
            'com.example.healthkit.source|WatchSynthetic,1|2C000000-0000-0000-0000-00000000000';
        final ids = ['${prefix}A', '${prefix}B'];
        final db = MemoryPersistence();
        final b = TestBridge();
        final types = {
          'exercise': [
            for (final id in ids) {'id': id, 'name': '合成手表', 'watch': true},
          ],
        };
        db.values['healthkit'] = {
          'currentHealthSources': types,
          'healthSources': types,
          'exerciseSource': ids.first,
          'days': [
            for (var i = 0; i < 2; i++)
              HealthDay(
                date: DateTime.utc(2026, 11, 4 + i),
                source: 'healthkit:sleep=unknown;exercise=${ids[i]}',
                zone: 'Asia/Shanghai',
                exerciseMinutes: 5.0,
              ).toJson(),
          ],
        };
        final s = AppStore(db, clock: () => DateTime(2026, 11, 5));
        await s.initialize();
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: FeaturePage(
                route: route,
                store: s,
                bridge: b,
                open: (_) async {},
                start: () async {},
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        final dd = find.byType(DropdownButtonFormField<String>).first;
        await t.ensureVisible(dd);
        await t.tap(dd);
        await t.pumpAndSettle();
        final painted = <String, String>{};
        for (final id in ids) {
          final items = find.byWidgetPredicate(
            (w) =>
                w is DropdownMenuItem<String> && (w.value ?? '').contains(id),
          );
          final fields = find.descendant(
            of: items,
            matching: find.byType(RichText),
          );
          final pieces = <String>[];
          for (final el in fields.evaluate()) {
            if (ModalRoute.of(el)?.isCurrent != true) continue;
            final r = el.renderObject! as RenderParagraph;
            final text = r.text.toPlainText(), visible = StringBuffer();
            for (var offset = 0; offset < text.length; offset++) {
              if (r
                  .getBoxesForSelection(
                    TextSelection(baseOffset: offset, extentOffset: offset + 1),
                  )
                  .isNotEmpty) {
                visible.write(text[offset]);
              }
            }
            pieces.add(visible.toString());
            debugPrint(
              'route=$route tail=${id[id.length - 1]} width=${r.size.width} painted=$visible',
            );
          }
          expect(
            pieces,
            isNotEmpty,
            reason: 'A real expanded menu option is required.',
          );
          painted[id] = pieces.join(' ');
        }
        expect(
          painted.values.toSet().length,
          2,
          reason: 'Both choices must look different inside the open menu.',
        );
      });
    }
  }
}
