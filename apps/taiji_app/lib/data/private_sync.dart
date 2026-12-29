import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'apple_bridge.dart';

Uri privateSyncUri(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      !uri.host.endsWith('.ts.net') ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      !['', '/'].contains(uri.path) ||
      uri.hasPort) {
    throw const FormatException('请使用本人 Tailscale 服务的完整 HTTPS 地址。');
  }
  return uri.replace(path: '/');
}

class PrivateSyncClient {
  PrivateSyncClient(this.bridge) : _client = http.Client();
  final AppleBridge bridge;
  final http.Client _client;
  bool _cancelled = false;
  void cancel() {
    _cancelled = true;
    _client.close();
  }

  Future<BridgeReply> synchronize(String endpoint) async {
    try {
      final uri = privateSyncUri(endpoint),
          snapshot = await bridge.webSyncSnapshot();
      if (!snapshot.ok) return snapshot;
      final modes = Map<String, dynamic>.from(snapshot.data['modes'] as Map);
      final sync = Map<String, dynamic>.from(
        snapshot.data['sync'] as Map? ?? {},
      );
      final sameTarget = sync['endpoint'] == uri.toString();
      final request = http.Request('POST', uri.resolve('api/v1/sync'))
        ..followRedirects = false
        ..headers['content-type'] = 'application/json'
        ..body = jsonEncode({
          'batch_id':
              'phone-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 30)}',
          'modes': modes,
          'base': sameTarget ? sync['base'] ?? {} : {},
        });
      final response = await http.Response.fromStream(
        await _client.send(request).timeout(const Duration(seconds: 45)),
      );
      if (_cancelled) return const BridgeReply('cancelled', '同步已取消，手机原资料保留。');
      if (response.statusCode == 409) {
        return const BridgeReply('conflict', '两端有不同修改，已保留双方资料，请先检查网页记录再重试。');
      }
      if (response.statusCode != 200) {
        return const BridgeReply(
          'error',
          '服务未接收同步，请检查 Tailscale 和网页地址。手机资料保留。',
        );
      }
      final result = jsonDecode(utf8.decode(response.bodyBytes)) as Map,
          rows = result['modes'] as Map;
      final merged = <String, dynamic>{
        for (final entry in rows.entries)
          if (['settings', 'healthkit', 'health_sync'].contains(entry.key))
            entry.key as String: (entry.value as Map)['payload'] ?? {},
      };
      final committed = await bridge.commitWebSync({
        'expected': {
          for (final key in ['settings', 'healthkit']) key: modes[key] ?? {},
        },
        'modes': {
          for (final key in ['settings', 'healthkit'])
            if (merged[key] != null) key: merged[key],
        },
        'sync': {
          'endpoint': uri.toString(),
          'last_sync': result['last_sync'],
          'base': merged,
        },
      });
      if (!committed.ok) return committed;
      final reminder = result['reminder'] as Map?,
          config = reminder?['payload'] as Map?;
      if (config?['pending_sync'] == true) {
        final applied = await bridge.reminders(
          enabled: config!['enabled'] == true,
          hour: config['hour'] as int,
          minute: config['minute'] as int,
          quietEnabled: config['quiet_enabled'] as bool? ?? true,
          quietStart: config['quiet_start'] as int? ?? 1320,
          quietEnd: config['quiet_end'] as int? ?? 480,
        );
        final actual = await bridge.reminderStatus();
        if (applied.ok && actual.ok) {
          await _client.post(
            uri.resolve('api/v1/reminders/applied'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode({
              'revision': reminder!['revision'],
              'actual': actual.data,
            }),
          );
        } else {
          return const BridgeReply('ok', '资料已同步；系统提醒尚未启用，请检查手机通知权限。');
        }
      }
      return const BridgeReply('ok', '资料已同步到本人服务电脑，手机原资料保留。');
    } on FormatException {
      return const BridgeReply('error', '同步地址或服务资料格式不符，手机原资料保留。');
    } catch (_) {
      return BridgeReply(
        _cancelled ? 'cancelled' : 'error',
        _cancelled ? '同步已取消。' : '同步未完成，请检查 Tailscale 后重试，手机原资料保留。',
      );
    }
  }
}
