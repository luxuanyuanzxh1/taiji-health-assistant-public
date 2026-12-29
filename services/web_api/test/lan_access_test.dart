import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:taiji_web_api/server.dart';

void main() {
  late Directory root;
  late TaijiServer server;
  setUp(() {
    root = Directory.systemTemp.createTempSync('taiji-lan-access-');
    Directory('${root.path}/web').createSync();
    File('${root.path}/web/index.html').writeAsStringSync('lan-shell');
    Directory('${root.path}/media/091').createSync(recursive: true);
    File('${root.path}/media/091/video.mp4').writeAsBytesSync([1, 2, 3, 4]);
    server = TaijiServer(
      webRoot: '${root.path}/web',
      mediaRoot: '${root.path}/media',
      stateRoot: '${root.path}/state',
      owner: 'unused',
      lanHosts: {'demo-host.local', '192.0.2.43', 'localhost'},
    );
  });
  tearDown(() {
    server.close();
    root.deleteSync(recursive: true);
  });
  Future<Response> request(
    String path, {
    String method = 'GET',
    String host = 'demo-host.local',
    Map<String, String> headers = const {},
    Object? body,
  }) => server.handle(
    Request(
      method,
      Uri.parse('http://$host:18772$path'),
      headers: headers,
      body: body,
    ),
  );
  test(
    'approved LAN addresses open page, API and video without login',
    () async {
      for (final host in ['demo-host.local', '192.0.2.43', 'localhost']) {
        expect(
          await (await request('/', host: host)).readAsString(),
          'lan-shell',
        );
      }
      expect((await request('/api/v1/status')).statusCode, 200);
      final media = await request(
        '/media/091/video.mp4',
        headers: {'range': 'bytes=1-2'},
      );
      expect(media.statusCode, 206);
      expect(await media.read().expand((x) => x).toList(), [2, 3]);
    },
  );
  test('foreign hostnames and cross-origin writes remain rejected', () async {
    expect(
      (await request(
        '/',
        host: 'attacker.example',
        headers: {'tailscale-user-login': 'unused'},
      )).statusCode,
      403,
    );
    final response = await request(
      '/api/v1/bridge/save',
      method: 'POST',
      headers: {'origin': 'http://demo-host.local:18773'},
      body: '{"mode":"settings","payload":{},"revision":0}',
    );
    expect(response.statusCode, 403);
    expect(server.store.load('settings').payload, isNull);
  });
}
