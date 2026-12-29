import 'dart:io';
import 'package:test/test.dart';
import 'package:taiji_web_api/store.dart';

void main() {
  late Directory directory;
  late StateStore store;
  setUp(() {
    directory = Directory.systemTemp.createTempSync('taiji-test-');
    store = StateStore(directory.path);
  });
  tearDown(() {
    store.close();
    directory.deleteSync(recursive: true);
  });
  test('stale browser revision cannot overwrite another browser save', () {
    expect(store.load('healthkit').revision, 0);
    store.save('healthkit', {
      'sessions': [
        {'id': 'web-1'},
      ],
    }, 0);
    expect(
      () => store.save('healthkit', {'sessions': []}, 0),
      throwsA(isA<StateConflict>()),
    );
    expect(store.load('healthkit').payload!['sessions'], [
      {'id': 'web-1'},
    ]);
  });
  test('phone merge retains both devices and repeat batch is idempotent', () {
    store.save('healthkit', {
      'sessions': [
        {'id': 'web-1', 'count': 2},
      ],
    }, 0);
    final modes = {
      'healthkit': {
        'sessions': [
          {'id': 'phone-1', 'count': 3},
        ],
      },
    };
    store.mergePhoneSnapshot('first', modes);
    final rev = store.load('healthkit').revision;
    store.mergePhoneSnapshot('first', modes);
    expect(store.load('healthkit').revision, rev);
    expect(store.load('healthkit').payload!['sessions'], [
      {'id': 'web-1', 'count': 2},
      {'id': 'phone-1', 'count': 3},
    ]);
  });
  test(
    'phone deletes only its earlier unchanged record, never new web data',
    () {
      store.mergePhoneSnapshot('one', {
        'healthkit': {
          'sessions': [
            {'id': 'p-1'},
          ],
        },
      });
      final loaded = store.load('healthkit');
      store.save('healthkit', {
        'sessions': [
          {'id': 'p-1'},
          {'id': 'w-2'},
        ],
      }, loaded.revision);
      store.mergePhoneSnapshot('two', {
        'healthkit': {'sessions': []},
      });
      expect(store.load('healthkit').payload!['sessions'], [
        {'id': 'w-2'},
      ]);
    },
  );
  test('conflicting plan changes preserve committed server plan', () {
    store.mergePhoneSnapshot('one', {
      'healthkit': {
        'weekPlan': {'minutes': 10},
      },
    });
    var row = store.load('healthkit');
    store.save('healthkit', {
      'weekPlan': {'minutes': 20},
    }, row.revision);
    expect(
      () => store.mergePhoneSnapshot('two', {
        'healthkit': {
          'weekPlan': {'minutes': 30},
        },
      }),
      throwsA(isA<StateConflict>()),
    );
    expect(store.load('healthkit').payload!['weekPlan'], {'minutes': 20});
  });
  test(
    'persisted database survives close and reload without losing fields',
    () {
      store.save('settings', {'firstRun': false, 'volume': 0.7}, 0);
      store.close();
      store = StateStore(directory.path);
      expect(store.load('settings').payload, {
        'firstRun': false,
        'volume': 0.7,
      });
    },
  );
  test(
    'explicit client base protects web additions when an earlier sync response was lost',
    () {
      store.mergePhoneSnapshot('first', {
        'healthkit': {
          'sessions': [
            {'id': 'phone'},
          ],
        },
      }, baseModes: {});
      final row = store.load('healthkit');
      store.save('healthkit', {
        'sessions': [
          {'id': 'phone'},
          {'id': 'web'},
        ],
      }, row.revision);
      store.mergePhoneSnapshot('retry-new-id', {
        'healthkit': {
          'sessions': [
            {'id': 'phone'},
          ],
        },
      }, baseModes: {});
      expect(store.load('healthkit').payload!['sessions'], [
        {'id': 'phone'},
        {'id': 'web'},
      ]);
    },
  );
  test(
    'first phone sync reuses initial import baseline after web-only setting edit',
    () {
      store.mergePhoneSnapshot('import', {
        'settings': {'volume': 0.7},
      }, baseModes: {});
      store.save('settings', {'volume': 0.5}, store.load('settings').revision);
      store.mergePhoneSnapshot('first-phone', {
        'settings': {'volume': 0.7},
      }, baseModes: {});
      expect(store.load('settings').payload, {'volume': 0.5});
    },
  );
  test(
    'explicit clear removes app backup and memory copies as well as live records',
    () {
      store.save('healthkit', {
        'chat': [
          {'text': 'private fixture'},
        ],
      }, 0);
      final backup = store.backup();
      final memory = File('${directory.path}/我的AI档案.md')
        ..writeAsStringSync('private fixture');
      store.clear();
      expect(store.load('healthkit').payload, isNull);
      expect(File(backup).existsSync(), isFalse);
      expect(memory.existsSync(), isFalse);
      expect(
        directory
            .listSync()
            .where((f) => f.path.contains('before-import'))
            .isEmpty,
        isTrue,
      );
    },
  );
}
