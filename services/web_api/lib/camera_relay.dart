import 'dart:convert';
import 'dart:io';
import 'package:shelf/shelf.dart';

class CameraRelay {
  CameraRelay({Uri? origin})
    : origin = origin ?? Uri.parse(const String.fromEnvironment('TAIJI_CAMERA_ORIGIN', defaultValue: 'http://camera.example.invalid'));
  final Uri origin;
  final _clients = <HttpClient>{};

  void close() {
    for (final client in _clients) {
      client.close(force: true);
    }
    _clients.clear();
  }

  Future<Response> handle(Request request) async {
    final path = request.url.path;
    if (!{'api/v1/camera/stream', 'api/v1/camera/status'}.contains(path)) {
      return _error('未找到摄像头接口。', 404);
    }
    if (request.method != 'GET') return _error('摄像头仅提供画面读取。', 405);
    if (request.url.hasQuery) return _error('摄像头地址不可通过请求更改。', 400);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 3)
      ..findProxy = (_) => 'DIRECT';
    _clients.add(client);
    void release() {
      client.close(force: true);
      _clients.remove(client);
    }

    try {
      final upstream = await client.getUrl(
        origin.resolve('/${request.url.pathSegments.last}'),
      );
      upstream.followRedirects = false;
      final response = await upstream.close().timeout(
        const Duration(seconds: 5),
      );
      final contentType = response.headers.contentType;
      final stream = path.endsWith('/stream');
      if (response.statusCode != 200 ||
          (stream
              ? contentType?.mimeType != 'multipart/x-mixed-replace' ||
                    contentType?.parameters['boundary'] == null
              : contentType?.mimeType != 'application/json')) {
        release();
        return _error('摄像头未提供可用画面，请检查设备后重试。', 503);
      }
      if (!stream) {
        final bytes = await response
            .timeout(const Duration(seconds: 3))
            .fold<List<int>>([], (bytes, chunk) {
              if (bytes.length + chunk.length > 65536)
                throw const FormatException('Camera status too large');
              return bytes..addAll(chunk);
            });
        final status = jsonEncode(jsonDecode(utf8.decode(bytes)));
        release();
        return Response.ok(
          status,
          headers: _headers('application/json; charset=utf-8'),
        );
      }
      Stream<List<int>> frames() async* {
        try {
          yield* response.timeout(const Duration(seconds: 3));
        } finally {
          release();
        }
      }

      // WebKit rejects Fetch responses labelled as multipart/x-mixed-replace.
      // Send the unchanged multipart bytes as binary; our parser reads the framing header.
      return Response.ok(
        frames(),
        headers: {
          ..._headers('application/octet-stream'),
          'x-taiji-camera-content-type': contentType.toString(),
        },
      );
    } catch (error) {
      release();
      return _error('摄像头连接失败，请确认设备在线后重试。', 503, {
        'diagnostic': {
          'error_name': error.runtimeType.toString(),
          if (error is SocketException) 'os_code': error.osError?.errorCode,
        },
      });
    }
  }

  Map<String, String> _headers(String type) => {
    'content-type': type,
    'cache-control': 'no-store',
    'x-content-type-options': 'nosniff',
  };
  Response _error(
    String message,
    int status, [
    Map<String, Object?> data = const {},
  ]) => Response(
    status,
    body: jsonEncode({
      'status': 'unavailable',
      'message': message,
      'data': data,
    }),
    headers: _headers('application/json; charset=utf-8'),
  );
}
