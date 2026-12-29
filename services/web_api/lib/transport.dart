import 'dart:io';
import 'package:shelf/shelf.dart';
import 'package:shelf/shelf_io.dart' as io;
import 'server.dart';

class HttpsSettings {
  const HttpsSettings({
    required this.context,
    required this.port,
    required this.setupRoot,
    this.hostname,
  });
  final SecurityContext context;
  final int port;
  final String setupRoot;
  final String? hostname;
}

Future<List<HttpServer>> startServers(
  TaijiServer app,
  List<InternetAddress> addresses,
  int port, {
  HttpsSettings? https,
}) async {
  final servers = <HttpServer>[];
  try {
    if (https != null) {
      for (final address in addresses) {
        final server = await io.serve(
          app.handle,
          address,
          https.port,
          securityContext: https.context,
        );
        server.autoCompress = true;
        servers.add(server);
      }
    }
    final securePort = https == null ? 0 : servers.first.port;
    for (final address in addresses) {
      final server = await io.serve(
        https == null
            ? app.handle
            : (request) => _httpAccess(app, request, https, securePort),
        address,
        port,
      );
      server.autoCompress = true;
      servers.add(server);
    }
    return servers;
  } catch (_) {
    for (final server in servers) {
      await server.close(force: true);
    }
    rethrow;
  }
}

Future<Response> _httpAccess(
  TaijiServer app,
  Request request,
  HttpsSettings https,
  int port,
) async {
  final connection = request.context['shelf.io.connection_info'];
  if (connection is HttpConnectionInfo &&
      connection.remoteAddress.isLoopback &&
      const {
        'localhost',
        '127.0.0.1',
        '::1',
      }.contains(request.requestedUri.host)) {
    return app.handle(request);
  }
  if (!(app.lanHosts ?? const <String>{}).contains(request.requestedUri.host)) {
    return Response.forbidden('访问地址不匹配。');
  }
  if (request.method != 'GET' && request.method != 'HEAD') {
    return jsonResponse(reply('denied', '请使用 HTTPS 地址后重试。'), 426);
  }
  final secure = request.requestedUri.replace(
    scheme: 'https',
    host: https.hostname ?? request.requestedUri.host,
    port: port,
  );
  final path = request.url.path;
  final String filename, type;
  switch (path) {
    case 'setup':
    case 'setup/':
      filename = 'index.html';
      type = 'text/html; charset=utf-8';
    case 'setup/taiji.mobileconfig':
      filename = 'taiji.mobileconfig';
      type = 'application/x-apple-aspen-config';
    case 'setup/taiji-root.cer':
      filename = 'taiji-root.cer';
      type = 'application/x-x509-ca-cert';
    default:
      return Response(
        308,
        headers: {'location': secure.toString(), 'cache-control': 'no-store'},
      );
  }
  final file = File('${https.setupRoot}/$filename');
  if (!await file.exists()) return Response.notFound('安装文件尚未就绪。');
  final Object body = request.method == 'HEAD'
      ? ''
      : filename == 'index.html'
      ? (await file.readAsString()).replaceAll(
          '__HTTPS_URL__',
          Uri(
            scheme: 'https',
            host: secure.host,
            port: secure.port,
            path: '/',
          ).toString(),
        )
      : file.openRead();
  return Response.ok(
    body,
    headers: {
      'content-type': type,
      'cache-control': 'no-store',
      'x-content-type-options': 'nosniff',
      if (filename != 'index.html')
        'content-disposition': 'attachment; filename="$filename"',
    },
  );
}
