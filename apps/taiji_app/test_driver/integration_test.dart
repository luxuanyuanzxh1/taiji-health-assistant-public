import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

String get device {
  final id = Platform.environment['TAIJI_DRIVER_SIMULATOR_ID'];
  if (id == null || id.isEmpty) {
    throw StateError('Set TAIJI_DRIVER_SIMULATOR_ID for the test simulator.');
  }
  return id;
}
Future<void> main() async {
  final result = await Process.run('xcrun', [
    'simctl',
    'get_app_container',
    device,
    'com.taiji.taijiApp',
    'data',
  ]);
  if (result.exitCode != 0) {
    throw StateError('Cannot find simulator test container');
  }
  final root = (result.stdout as String).trim();
  unawaited(captureRequests(root));
  await integrationDriver();
}

// iOS integration_test defers onScreenshot until the test finishes. This handshake
// captures the actual native screen while each tested page is still visible.
Future<void> captureRequests(String root) async {
  final request = File('$root/tmp/taiji-capture-request.json');
  final ack = File('$root/tmp/taiji-capture-ack.txt');
  String? previous;
  while (true) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    if (!await request.exists()) continue;
    Map<String, dynamic> data;
    try {
      data = jsonDecode(await request.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      continue;
    }
    final token = data['token'] as String;
    if (token == previous) continue;
    previous = token;
    final file = File('../../reports/screenshots/${data['name']}.png');
    await file.parent.create(recursive: true);
    final result = await Process.run('xcrun', [
      'simctl',
      'io',
      device,
      'screenshot',
      file.absolute.path,
    ]);
    if (result.exitCode != 0) throw StateError('Native screenshot failed');
    await ack.writeAsString(token);
  }
}
