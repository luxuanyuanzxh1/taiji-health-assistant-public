import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';
import 'package:taiji_web_api/camera_relay.dart';

void main() {
  late HttpServer upstream;
  late CameraRelay relay;
  setUp(() async {
    upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    relay = CameraRelay(origin: Uri.parse('http://127.0.0.1:${upstream.port}'));
  });
  tearDown(() async {
    relay.close();
    await upstream.close(force: true);
  });
  Future<Response> get(String path, {String method = 'GET'}) => relay.handle(
    Request(method, Uri.parse('http://localhost/api/v1/camera/$path')),
  );

  test('relays fixed MJPEG bytes and status without storing frames', () async {
    final bytes =
        utf8.encode(
          '--frame\r\nContent-Type: image/jpeg\r\nContent-Length: 4\r\n\r\n',
        ) +
        [255, 216, 255, 217];
    upstream.listen((r) async {
      r.response.headers.contentType = ContentType.parse(
        r.uri.path == '/stream'
            ? 'multipart/x-mixed-replace; boundary=frame'
            : 'application/json',
      );
      r.response.add(
        r.uri.path == '/stream' ? bytes : utf8.encode('{"frames":12}'),
      );
      await r.response.close();
    });
    final stream = await get('stream');
    expect(stream.statusCode, 200);
    expect(stream.headers['content-type'], 'application/octet-stream');
    expect(
      stream.headers['x-taiji-camera-content-type'],
      contains('boundary=frame'),
    );
    expect(await stream.read().expand((x) => x).toList(), bytes);
    expect(jsonDecode(await (await get('status')).readAsString()), {
      'frames': 12,
    });
  });

  test(
    'rejects commands and caller supplied destinations without contacting upstream',
    () async {
      var requests = 0;
      upstream.listen((r) async {
        requests++;
        await r.response.close();
      });
      expect((await get('stream', method: 'POST')).statusCode, 405);
      expect((await get('control')).statusCode, 404);
      expect((await get('stream?url=http://example.test')).statusCode, 400);
      expect(requests, 0);
    },
  );

  test('does not follow redirects or relay unexpected content', () async {
    var requests = 0;
    upstream.listen((r) async {
      requests++;
      if (r.uri.path == '/stream') {
        r.response.statusCode = 302;
        r.response.headers.set('location', '/unapproved');
      } else {
        r.response.headers.contentType = ContentType.html;
        r.response.write('<html>unavailable</html>');
      }
      await r.response.close();
    });
    expect((await get('stream')).statusCode, 503);
    expect((await get('status')).statusCode, 503);
    expect(requests, 2);
  });

  test(
    'cancelling the viewer closes the continuous upstream connection',
    () async {
      final disconnected = Completer<void>();
      upstream.listen((r) async {
        r.response.headers.contentType = ContentType.parse(
          'multipart/x-mixed-replace; boundary=frame',
        );
        r.response.bufferOutput = false;
        final timer = Timer.periodic(const Duration(milliseconds: 10), (_) {
          r.response.add([1, 2, 3]);
        });
        r.response.done.then(
          (_) {
            timer.cancel();
            if (!disconnected.isCompleted) disconnected.complete();
          },
          onError: (Object e) {
            timer.cancel();
            if (!disconnected.isCompleted) disconnected.complete();
          },
        );
      });
      final response = await get('stream');
      await response.read().first;
      await disconnected.future.timeout(const Duration(seconds: 3));
    },
  );
}
