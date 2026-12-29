import 'dart:convert';
import 'dart:io';

class Credentials {
  Credentials(this.helper);
  final String? helper;
  Future<bool> configured(String provider) async {
    if (helper == null) return false;
    final r = await Process.run(helper!, ['has', provider]);
    return r.exitCode == 0;
  }

  Future<String?> read(String provider) async {
    if (helper == null) return null;
    final r = await Process.run(helper!, [
      'get',
      provider,
    ], stdoutEncoding: utf8);
    return r.exitCode == 0 ? r.stdout.toString() : null;
  }

  Future<bool> save(String provider, String key) async {
    if (helper == null) return false;
    final p = await Process.start(helper!, ['set', provider]);
    p.stdin.write(key);
    await p.stdin.close();
    await p.stdout.drain<void>();
    await p.stderr.drain<void>();
    return await p.exitCode == 0;
  }

  Future<bool> remove(String provider) async {
    if (helper == null) return false;
    return (await Process.run(helper!, ['remove', provider])).exitCode == 0;
  }
}
