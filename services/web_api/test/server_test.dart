import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:taiji_web_api/server.dart';
import 'package:taiji_web_api/providers.dart';
import 'package:taiji_web_api/credentials.dart';

class _SpeechFixture extends Providers {
  _SpeechFixture() : super(Credentials(null));
  @override
  Future<Uint8List> speech(String text) async =>
      Uint8List.fromList([0, 127, 255]);
}

void main() {
  late Directory root;
  late TaijiServer server;
  setUp(() {
    root = Directory.systemTemp.createTempSync('taiji-server-');
    Directory('${root.path}/web').createSync();
    File('${root.path}/web/index.html').writeAsStringSync('app-shell');
    Directory('${root.path}/media/091').createSync(recursive: true);
    File(
      '${root.path}/media/091/video.mp4',
    ).writeAsBytesSync(List.generate(10, (i) => i));
    File(
      '${root.path}/media/catalog.json',
    ).writeAsStringSync('[{"id":"091","title":"练习一"}]');
    server = TaijiServer(
      webRoot: '${root.path}/web',
      mediaRoot: '${root.path}/media',
      stateRoot: '${root.path}/state',
      owner: 'owner@example.test',
      providerTransport: _SpeechFixture(),
    );
  });
  tearDown(() {
    server.close();
    root.deleteSync(recursive: true);
  });
  Future<Response> request(
    String path, {
    String method = 'GET',
    Object? body,
    Map<String, String> headers = const {},
  }) => server.handle(
    Request(
      method,
      Uri.parse('http://localhost$path'),
      headers: {'tailscale-user-login': 'owner@example.test', ...headers},
      body: body,
    ),
  );
  test('private requests reject missing or wrong identity', () async {
    expect(
      (await server.handle(
        Request('GET', Uri.parse('http://localhost/')),
      )).statusCode,
      403,
    );
    expect(
      (await request(
        '/',
        headers: {'tailscale-user-login': 'other@example.test'},
      )).statusCode,
      403,
    );
    expect(await (await request('/')).readAsString(), 'app-shell');
  });
  test('voice model diagnostics keep only bounded startup metadata in memory', () async {
    final before = server.store.snapshot();
    final posted = await request('/api/v1/diagnostics/voice', method: 'POST', body: jsonEncode({
      'stage': 'model', 'error_name': 'Error', 'detail': 'no available wasm backend https://example.test/model.wasm',
      'build': 'model-diagnostic-test', 'text': 'synthetic content must not be stored',
    }));
    expect(posted.statusCode, 200);
    final current = await request('/api/v1/diagnostics/voice');
    final value = jsonDecode(await current.readAsString()) as Map;
    final diagnostic = value['startup_error'] as Map;
    expect(diagnostic['stage'], 'model');
    expect(diagnostic['error_name'], 'Error');
    expect(diagnostic['detail'], isNot(contains('https://')));
    expect(diagnostic.containsKey('text'), isFalse);
    expect(server.store.snapshot(), before);
    expect((await request('/api/v1/diagnostics/voice', method: 'POST', body: jsonEncode({
      'stage': 'transcribing', 'error_name': 'Error', 'detail': 'synthetic', 'build': 'test',
    }))).statusCode, 400);
    expect((await request('/api/v1/diagnostics/voice', method: 'POST', body: jsonEncode({
      'stage': 'model', 'error_name': 'Error', 'detail': 'x' * 241, 'build': 'test',
    }))).statusCode, 400);
  });
  group('localhost access', () {
    setUp(() {
      server.close();
      server = TaijiServer(
        webRoot: '${root.path}/web',
        mediaRoot: '${root.path}/media',
        stateRoot: '${root.path}/state',
        owner: 'owner@example.test',
        localOnly: true,
      );
    });
    test(
      'opens the local page, state and media without a proxy identity',
      () async {
        Future<Response> local(
          String path, {
          String method = 'GET',
          Object? body,
          Map<String, String> headers = const {},
        }) => server.handle(
          Request(
            method,
            Uri.parse('http://localhost:18772$path'),
            body: body,
            headers: headers,
          ),
        );
        expect(await (await local('/')).readAsString(), 'app-shell');
        final state = await local(
          '/api/v1/bridge/load',
          method: 'POST',
          body: '{"mode":"settings"}',
          headers: {'origin': 'http://localhost:18772'},
        );
        expect(state.statusCode, 200);
        expect(jsonDecode(await state.readAsString())['payload'], isNull);
        final media = await local(
          '/media/091/video.mp4',
          headers: {'range': 'bytes=2-5'},
        );
        expect(media.statusCode, 206);
        expect(await media.read().expand((x) => x).toList(), [2, 3, 4, 5]);
      },
    );
    test('rejects other hostnames even with a forged proxy identity', () async {
      final response = await server.handle(
        Request(
          'GET',
          Uri.parse('http://attacker.example:18772/'),
          headers: {'tailscale-user-login': 'owner@example.test'},
        ),
      );
      expect(response.statusCode, 403);
    });
    test(
      'rejects cross-origin requests including a different localhost port',
      () async {
        for (final origin in [
          'https://attacker.example',
          'http://localhost:18773',
          'null',
        ]) {
          final response = await server.handle(
            Request(
              'POST',
              Uri.parse('http://localhost:18772/api/v1/bridge/load'),
              headers: {'origin': origin},
              body: '{"mode":"settings"}',
            ),
          );
          expect(response.statusCode, 403, reason: origin);
        }
      },
    );
  });
  test('bridge state revisions reject stale writes through HTTP', () async {
    Future<Response> call(String method, Map<String, dynamic> args) => request(
      '/api/v1/bridge/$method',
      method: 'POST',
      body: jsonEncode(args),
      headers: {'content-type': 'application/json'},
    );
    expect(
      (await call('save', {
        'mode': 'settings',
        'payload': {'firstRun': false},
        'revision': 0,
      })).statusCode,
      200,
    );
    expect(
      (await call('save', {
        'mode': 'settings',
        'payload': {'firstRun': true},
        'revision': 0,
      })).statusCode,
      409,
    );
    final data = jsonDecode(
      await (await call('load', {'mode': 'settings'})).readAsString(),
    );
    expect(data['payload'], {'firstRun': false});
  });
  test('repeated identical personal memory preserves the previous revision', () async {
    final current = File('${root.path}/state/我的AI档案.md');
    final previous = File('${root.path}/state/我的AI档案.previous.md');
    current.writeAsStringSync('# Current profile');
    previous.writeAsStringSync('# Earlier profile');
    Future<Response> write(String text) => request('/api/v1/bridge/writePersonalMemory',
      method: 'POST', body: jsonEncode({'markdown': text}));
    expect((await write('# Current profile')).statusCode, 200);
    expect(previous.readAsStringSync(), '# Earlier profile');
    expect((await write('# New profile')).statusCode, 200);
    expect(current.readAsStringSync(), '# New profile');
    expect(previous.readAsStringSync(), '# Current profile');
  });
  test('video supports byte range without exposing state or paths', () async {
    final response = await request(
      '/media/091/video.mp4',
      headers: {'range': 'bytes=2-5'},
    );
    expect(response.statusCode, 206);
    expect(response.headers['content-range'], 'bytes 2-5/10');
    expect(await response.read().expand((x) => x).toList(), [2, 3, 4, 5]);
    expect(
      (await request('/media/091/../../state/state.sqlite3')).statusCode,
      404,
    );
    expect((await request('/state.sqlite3')).statusCode, 404);
  });
  test('unsupported bridge method never returns fabricated success', () async {
    final r = await request(
      '/api/v1/bridge/unknown',
      method: 'POST',
      body: '{}',
    );
    expect(r.statusCode, 404);
  });
  test(
    'invalid JSON shape and reminders inside quiet time are rejected before saving',
    () async {
      expect(
        (await request(
          '/api/v1/bridge/load',
          method: 'POST',
          body: '[]',
        )).statusCode,
        400,
      );
      final r = await request(
        '/api/v1/bridge/reminders',
        method: 'POST',
        body: jsonEncode({
          'enabled': true,
          'hour': 23,
          'minute': 0,
          'quiet_enabled': true,
          'quiet_start': 1320,
          'quiet_end': 480,
        }),
      );
      expect(r.statusCode, 400);
      expect(server.store.load('reminder').payload, isNull);
    },
  );
  test(
    'legacy text form is accepted without making a configured provider call',
    () async {
      final r = await request(
        '/v1/chat',
        method: 'POST',
        headers: {'content-type': 'application/x-www-form-urlencoded'},
        body: 'text=hello',
      );
      expect(r.statusCode, 502);
      expect(
        (jsonDecode(await r.readAsString()) as Map)['message'],
        contains('请先连接'),
      );
    },
  );
  test(
    'phone reminder acknowledgement must match the pending schedule',
    () async {
      await request(
        '/api/v1/bridge/reminders',
        method: 'POST',
        body: jsonEncode({'enabled': true, 'hour': 9, 'minute': 30}),
      );
      final revision = server.store.load('reminder').revision;
      final mismatch = await request(
        '/api/v1/reminders/applied',
        method: 'POST',
        body: jsonEncode({
          'revision': revision,
          'actual': {
            'enabled': false,
            'hour': 9,
            'minute': 30,
            'authorization': 'authorized',
          },
        }),
      );
      expect(mismatch.statusCode, 409);
      expect(server.store.load('reminder').payload!['pending_sync'], true);
      final matched = await request(
        '/api/v1/reminders/applied',
        method: 'POST',
        body: jsonEncode({
          'revision': revision,
          'actual': {
            'enabled': true,
            'hour': 9,
            'minute': 30,
            'authorization': 'authorized',
          },
        }),
      );
      expect(matched.statusCode, 200);
      expect(server.store.load('reminder').payload!['pending_sync'], false);
    },
  );
  test(
    'legacy TTS returns hex JSON while browser TTS uses the new binary endpoint',
    () async {
      final legacy = await request(
        '/v1/tts',
        method: 'POST',
        body: '{"text":"test"}',
      );
      expect(legacy.headers['content-type'], startsWith('application/json'));
      expect(jsonDecode(await legacy.readAsString()), {
        'base_resp': {'status_code': 0},
        'data': {'audio': '007fff'},
      });
      final browser = await request(
        '/api/v1/tts',
        method: 'POST',
        body: '{"text":"test"}',
      );
      expect(browser.headers['content-type'], 'audio/mpeg');
      expect(await browser.read().expand((x) => x).toList(), [0, 127, 255]);
    },
  );
}
