import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:taiji_app/data/apple_bridge.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/domain.dart';

// Default: synthetic audio/status only, no storage writes/clear, HealthKit or camera.
// Destructive App-owned synthetic fixture cleanup exists only behind the explicit
// CLEAR_SYNTHETIC_APP_DATA and SYNTHETIC_CLEAR_TARGET compile-time gates.
// tools/run_synthetic_clear.py verifies the actual simulator identity on host.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('native foreground audio and system status use real receipts', (
    t,
  ) async {
    runApp(
      const MaterialApp(
        home: Scaffold(body: Center(child: Text('系统功能 · 合成测试'))),
      ),
    );
    await t.pumpAndSettle();
    final bridge = AppleBridge();
    final events = <Map<String, dynamic>>[];
    final subscription = bridge.audioEvents.listen(events.add);
    addTearDown(() async {
      await bridge.stopSpeech();
      await bridge.music('stop', 'tea', 0.4);
      await subscription.cancel();
    });
    expect((await bridge.audioStatus()).ok, true);
    expect((await bridge.music('play', 'tea', 0.4)).ok, true);
    final start = (await bridge.audioStatus()).data;
    expect(start['music_status'], 'playing');
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final moving = (await bridge.audioStatus()).data;
    expect(
      (moving['position_seconds'] as num).toDouble(),
      greaterThan((start['position_seconds'] as num).toDouble()),
    );
    expect(
      (await bridge.music('pause', 'tea', 0.4)).data['music_status'],
      'paused',
    );
    expect((await bridge.music('play', 'rest', 0.4)).data['track_id'], 'rest');
    expect(
      (await bridge.music('play', 'sleep', 0.4)).data['track_id'],
      'sleep',
    );
    final speech = await bridge.speak('这是一段合成测试。请等待系统朗读状态。', 0.4);
    expect(speech.ok, true);
    // Acknowledgement alone is insufficient: wait for the native synthesizer state.
    var speaking = false;
    for (var n = 0; n < 20; n++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if ((await bridge.audioStatus()).data['speech_status'] == 'speaking') {
        speaking = true;
        break;
      }
    }
    expect(
      speaking,
      true,
      reason: 'System voice must actually start, not merely accept dispatch',
    );
    await bridge.speak('替换后的合成测试。', 0.4);
    final stopped = await bridge.stopSpeech();
    expect(stopped.ok, true);
    expect(
      stopped.data['speech_status'],
      'idle',
      reason: 'Stop success must wait for actual native termination',
    );
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect((await bridge.audioStatus()).data['speech_status'], 'idle');
    expect(
      (await bridge.music('stop', 'tea', 0.4)).data['music_status'],
      'stopped',
    );
    expect(
      events.any(
        (e) => e['type'] == 'music_status' && e['status'] == 'playing',
      ),
      true,
    );
    for (final event in events) {
      expect(
        event.keys.toSet().difference({
          'type',
          'status',
          'track_id',
          'sequence',
          'timestamp_us',
        }),
        isEmpty,
      );
    }
    expect(
      events.any(
        (e) => e['type'] == 'speech_status' && e['status'] == 'speaking',
      ),
      true,
      reason: 'A native speech delegate must actually start',
    );
    for (var attempt = 0; attempt < 3; attempt++) {
      expect((await bridge.speak('立即取消的合成测试。', 0.4)).ok, true);
      final receipt = await bridge.stopSpeech();
      expect(receipt.ok, true);
      expect(receipt.data['speech_status'], 'idle');
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect((await bridge.audioStatus()).data['speech_status'], 'idle');
    }
    expect(
      events.where((e) => e['type'] == 'speech_status').last['status'],
      'idle',
    );
    // Replacement must also really start when it is not cancelled by the user.
    var startsBefore = events
        .where((e) => e['type'] == 'speech_status' && e['status'] == 'speaking')
        .length;
    expect((await bridge.speak('第一段较长的合成测试，用于验证替换时的取消顺序。', 0.4)).ok, true);
    for (var n = 0; n < 20; n++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (events
              .where(
                (e) =>
                    e['type'] == 'speech_status' && e['status'] == 'speaking',
              )
              .length >
          startsBefore) {
        break;
      }
    }
    expect(
      events
          .where(
            (e) => e['type'] == 'speech_status' && e['status'] == 'speaking',
          )
          .length,
      greaterThan(startsBefore),
    );
    startsBefore = events
        .where((e) => e['type'] == 'speech_status' && e['status'] == 'speaking')
        .length;
    expect((await bridge.speak('替换段已经开始，这是新的较长合成测试，请等待主动停止。', 0.4)).ok, true);
    for (var n = 0; n < 20; n++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (events
              .where(
                (e) =>
                    e['type'] == 'speech_status' && e['status'] == 'speaking',
              )
              .length >
          startsBefore) {
        break;
      }
    }
    expect(
      events
          .where(
            (e) => e['type'] == 'speech_status' && e['status'] == 'speaking',
          )
          .length,
      greaterThan(startsBefore),
      reason: 'Replacement must start after the old native cancellation',
    );
    expect((await bridge.audioStatus()).data['speech_status'], 'speaking');
    expect((await bridge.stopSpeech()).data['speech_status'], 'idle');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect((await bridge.audioStatus()).data['speech_status'], 'idle');
    final reminder = await bridge.reminderStatus();
    expect(reminder.ok, true);
    expect(reminder.data['enabled'], isA<bool>());
    expect(
      (await bridge.reminders(enabled: true, hour: 23, minute: 0)).status,
      'error',
    );
    expect(
      (await bridge.reminders(
        enabled: true,
        hour: 9,
        minute: 0,
        quietStart: 480,
        quietEnd: 480,
      )).status,
      'error',
    );
    expect((await bridge.music('play', 'invalid', 0.4)).status, 'error');
    expect((await bridge.speak('', 0.4)).status, 'error');
  });
  if (const bool.fromEnvironment('CLEAR_SYNTHETIC_APP_DATA')) {
    testWidgets(
      'explicit dedicated-simulator clear waits for active native speech',
      (t) async {
        // Fail closed before reading or writing any App state, scheduling or playing.
        expect(
          Platform.isIOS,
          true,
          reason: 'The checked host launcher must select the dedicated iOS simulator',
        );
        expect(const bool.fromEnvironment('CLEAR_SYNTHETIC_APP_DATA'), true);
        expect(
          const String.fromEnvironment('SYNTHETIC_CLEAR_TARGET'),
          '00000000-0000-4000-8000-000000000000',
          reason: 'Run via the host launcher: this compile-time value records its checked target, not a Dart runtime device identity',
        );
        runApp(
          const MaterialApp(
            home: Scaffold(body: Center(child: Text('专用模拟器 · 合成数据清理验证'))),
          ),
        );
        await t.pumpAndSettle();
        final bridge = AppleBridge();
        final events = <Map<String, dynamic>>[];
        final subscription = bridge.audioEvents.listen(events.add);
        var cleared = false;
        addTearDown(() async {
          await bridge.stopSpeech();
          await bridge.music('stop', 'tea', 0.3);
          if (!cleared) {
            await bridge.reminders(enabled: false, hour: 9, minute: 0);
          }
          await subscription.cancel();
        });
        final store = AppStore(bridge);
        await store.initialize();
        expect(store.loadFailed, false);
        // Populate only current real-mode/settings keys with synthetic preferences;
        // no HealthKit read or authorization method is invoked.
        expect(await store.chooseMode(DataMode.healthkit), true);
        expect(await store.setGoal(480), true);
        expect(await store.sendMessage('为什么是这个状态'), true);
        for (final mode in ['settings', 'healthkit']) {
          expect(await bridge.load(mode), isNotNull);
        }
        final scheduled = await bridge.reminders(
          enabled: true,
          hour: 9,
          minute: 0,
        );
        expect(
          scheduled.ok,
          true,
          reason:
              'Root must operate Allow if notification authorization appears',
        );
        expect(scheduled.data['enabled'], true);
        expect(scheduled.data['next_fire'], isNotNull);
        expect((await bridge.music('play', 'tea', 0.3)).ok, true);
        expect(
          (await bridge.speak(
            List.filled(24, '这是一段用于验证本机清理等待的合成朗读。').join(),
            0.3,
          )).ok,
          true,
        );
        var speechActive = false;
        for (var n = 0; n < 40; n++) {
          final actual = (await bridge.audioStatus()).data;
          if (actual['speech_status'] == 'speaking' &&
              actual['music_status'] == 'playing' &&
              events.any(
                (e) =>
                    e['type'] == 'speech_status' && e['status'] == 'speaking',
              )) {
            speechActive = true;
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(
          speechActive,
          true,
          reason: 'Requires actual native speaking delegate plus simultaneous playing status',
        );
        // No human navigation or fixed sleep between the active-state receipt and
        // clearAll: its reply must itself await actual speech termination.
        await bridge.clearAll();
        cleared = true;
        final clearedAudio = await bridge.audioStatus();
        expect(clearedAudio.ok, true);
        expect(clearedAudio.data['speech_status'], 'idle');
        expect(clearedAudio.data['music_status'], 'stopped');
        expect(clearedAudio.data['track_id'], isNull);
        final clearedReminder = await bridge.reminderStatus();
        expect(clearedReminder.ok, true);
        expect(clearedReminder.data['enabled'], false);
        expect(clearedReminder.data['next_fire'], isNull);
        for (final mode in ['settings', 'healthkit']) {
          expect(await bridge.load(mode), isNull);
        }
        // Files saved by the user outside App cache are deliberately never opened
        // or deleted; root verifies the prior Files export independently on host.
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }
  if (const bool.fromEnvironment('INTERACTIVE_SYSTEM_FEATURES')) {
    testWidgets(
      'interactive notification and share completion (root operates OS UI)',
      (t) async {
        runApp(
          const MaterialApp(
            home: Scaffold(body: Center(child: Text('等待系统权限与分享操作'))),
          ),
        );
        await t.pumpAndSettle();
        final bridge = AppleBridge();
        final enabled = await bridge.reminders(
          enabled: true,
          hour: 9,
          minute: 15,
        );
        const expectedPermission = String.fromEnvironment(
          'REMINDER_EXPECT',
          defaultValue: 'ok',
        );
        expect(enabled.status, expectedPermission);
        if (enabled.ok) {
          expect(enabled.data['enabled'], true);
          expect(enabled.data['next_fire'], isNotNull);
          final replaced = await bridge.reminders(
            enabled: true,
            hour: 10,
            minute: 20,
          );
          expect(replaced.data['hour'], 10);
          expect(replaced.data['minute'], 20);
          final rejected = await bridge.reminders(
            enabled: true,
            hour: 23,
            minute: 0,
          );
          expect(rejected.status, 'error');
          expect((await bridge.reminderStatus()).data['hour'], 10);
        }
        expect(
          (await bridge.reminders(
            enabled: false,
            hour: 9,
            minute: 15,
          )).data['enabled'],
          false,
        );
        const expectedShare = String.fromEnvironment(
          'SHARE_EXPECT',
          defaultValue: 'cancelled',
        );
        for (final format in ['json', 'csv']) {
          final exported = await bridge.export(format, {
            'schema_version': 1,
            'data_mode': 'demo',
            'rule_version': 'synthetic-integration',
            'source': 'synthetic',
            'zone': null,
            'state': {
              'days': [],
              'goal': null,
              'chat': [
                {'role': 'user', 'text': '=1+1,\n茶'},
              ],
            },
          });
          expect(exported.status, expectedShare);
        }
      },
      timeout: const Timeout(Duration(minutes: 5)),
    );
  }
}
