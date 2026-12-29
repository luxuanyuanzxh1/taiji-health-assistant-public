import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/jev_state.dart';

import 'app_flow_test.dart' show MemoryPersistence, seedSyntheticRecords;

void main() {
  test('Jev result is shown only for the health data it evaluated', () async {
    final now = DateTime(2026, 11, 7, 10);
    final persistence = MemoryPersistence();
    seedSyntheticRecords(persistence, at: now);
    final store = AppStore(persistence, clock: () => now);
    await store.initialize();
    expect(store.snapshot.state, isNotNull);
    final service = JevStateService(
      (_) async => {
        'model': 'jev-1.13.0',
        'answers': {
          'sleep': {'type': 'choice', 'choice': 'met', 'confidence': 0.9},
          'activity': {'type': 'choice', 'choice': 'high', 'confidence': 0.9},
          'regularity': {
            'type': 'choice',
            'choice': 'regular',
            'confidence': 0.9,
          },
        },
      },
    );
    expect(await store.refreshJev(service), isTrue);
    expect(store.snapshot.assessmentProvider, 'jev');
    expect(store.snapshot.bitsBottomToTop, [1, 1, 1]);
    expect(await store.setGoal(420), isTrue);
    expect(store.snapshot.assessmentProvider, 'local');
    store.dispose();
  });

  test(
    'missing data or a failed request never presents a Jev result',
    () async {
      final store = AppStore(MemoryPersistence());
      await store.initialize();
      var calls = 0;
      expect(
        await store.refreshJev(
          JevStateService((_) async {
            calls++;
            return {};
          }),
        ),
        isFalse,
      );
      expect(calls, 0);
      expect(store.snapshot.assessmentProvider, 'local');
      store.dispose();
    },
  );
  test('disabling while a request is pending keeps the local result', () async {
    final now = DateTime(2026, 11, 7, 10);
    final persistence = MemoryPersistence();
    seedSyntheticRecords(persistence, at: now);
    final store = AppStore(persistence, clock: () => now);
    await store.initialize();
    final reply = Completer<Map<String, dynamic>>();
    final pending = store.refreshJev(JevStateService((_) => reply.future));
    store.clearJev();
    reply.complete({
      'model': 'jev-1',
      'answers': {
        'sleep': {'type': 'choice', 'choice': 'met', 'confidence': 0.9},
        'activity': {'type': 'choice', 'choice': 'high', 'confidence': 0.9},
        'regularity': {
          'type': 'choice',
          'choice': 'regular',
          'confidence': 0.9,
        },
      },
    });
    expect(await pending, isFalse);
    expect(store.snapshot.assessmentProvider, 'local');
    store.dispose();
  });
}
