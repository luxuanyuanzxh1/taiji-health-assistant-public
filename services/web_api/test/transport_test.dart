import 'dart:io';
import 'package:test/test.dart';
import 'package:taiji_web_api/server.dart';
import 'package:taiji_web_api/transport.dart';

void main() {
  late Directory root;
  late TaijiServer app;
  late List<HttpServer> servers;
  late HttpClient trusted;
  setUp(() async {
    root = Directory.systemTemp.createTempSync('taiji-https-');
    for (final name in ['web', 'setup', 'media/091']) {
      Directory('${root.path}/$name').createSync(recursive: true);
    }
    File('${root.path}/web/index.html').writeAsStringSync('private-app');
    File('${root.path}/media/091/video.mp4').writeAsBytesSync([0, 1, 2, 3]);
    File(
      '${root.path}/setup/index.html',
    ).writeAsStringSync('install __HTTPS_URL__');
    File(
      '${root.path}/setup/taiji.mobileconfig',
    ).writeAsStringSync('public-profile');
    File('${root.path}/setup/taiji-root.cer').writeAsStringSync('public-root');
    File('${root.path}/fixture.cnf').writeAsStringSync('''[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=localhost
[ext]
subjectAltName=DNS:localhost,IP:127.0.0.1
basicConstraints=critical,CA:TRUE
keyUsage=critical,digitalSignature,keyEncipherment,keyCertSign
extendedKeyUsage=serverAuth
''');
    final generated = await Process.run('/usr/bin/openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-days',
      '2',
      '-keyout',
      '${root.path}/key.pem',
      '-out',
      '${root.path}/cert.pem',
      '-config',
      '${root.path}/fixture.cnf',
    ]);
    expect(generated.exitCode, 0);
    app = TaijiServer(
      webRoot: '${root.path}/web',
      mediaRoot: '${root.path}/media',
      stateRoot: '${root.path}/state',
      owner: '',
      lanHosts: {'localhost', '127.0.0.1', 'demo-host.local', '192.0.2.43'},
    );
    final context = SecurityContext()
      ..useCertificateChain('${root.path}/cert.pem')
      ..usePrivateKey('${root.path}/key.pem');
    servers = await startServers(
      app,
      [InternetAddress.loopbackIPv4],
      0,
      https: HttpsSettings(
        context: context,
        port: 0,
        setupRoot: '${root.path}/setup',
        hostname: 'demo-host.local',
      ),
    );
    trusted = HttpClient(
      context: SecurityContext()
        ..setTrustedCertificates('${root.path}/cert.pem'),
    )..findProxy = (_) => 'DIRECT';
  });
  tearDown(() async {
    trusted.close(force: true);
    for (final server in servers) {
      await server.close(force: true);
    }
    app.close();
    root.deleteSync(recursive: true);
  });
  Future<HttpClientResponse> request(
    String path, {
    bool secure = false,
    String method = 'GET',
    Map<String, String> headers = const {},
  }) async {
    final server = servers[secure ? 0 : 1];
    final req = await trusted.openUrl(
      method,
      Uri.parse('${secure ? 'https' : 'http'}://127.0.0.1:${server.port}$path'),
    );
    req.followRedirects = false;
    headers.forEach(req.headers.set);
    return req.close();
  }

  test(
    'TLS verifies the certificate and serves the real app and video ranges',
    () async {
      final page = await request('/', secure: true);
      expect(page.statusCode, 200);
      expect(
        await page.transform(SystemEncoding().decoder).join(),
        'private-app',
      );
      final video = await request(
        '/media/091/video.mp4',
        secure: true,
        headers: {'range': 'bytes=1-2'},
      );
      expect(video.statusCode, 206);
      expect(await video.expand((x) => x).toList(), [1, 2]);
      final untrusted = HttpClient(context: SecurityContext())
        ..findProxy = (_) => 'DIRECT';
      try {
        await expectLater(
          () async => (await untrusted.getUrl(
            Uri.parse('https://127.0.0.1:${servers.first.port}/'),
          )).close(),
          throwsA(isA<HandshakeException>()),
        );
      } finally {
        untrusted.close(force: true);
      }
    },
  );
  test(
    'LAN HTTP exposes only setup files and redirects reads to HTTPS',
    () async {
      final page = await request('/', headers: {'host': '192.0.2.43'});
      expect(page.statusCode, 308);
      expect(
        page.headers.value('location'),
        'https://demo-host.local:${servers.first.port}/',
      );
      await page.drain<void>();
      final setup = await request('/setup', headers: {'host': 'demo-host.local'});
      expect(
        await setup.transform(SystemEncoding().decoder).join(),
        'install https://demo-host.local:${servers.first.port}/',
      );
      final profile = await request(
        '/setup/taiji.mobileconfig',
        headers: {'host': 'demo-host.local'},
      );
      expect(
        profile.headers.contentType!.mimeType,
        'application/x-apple-aspen-config',
      );
      expect(
        await profile.transform(SystemEncoding().decoder).join(),
        'public-profile',
      );
      final denied = await request(
        '/api/v1/bridge/clearAll',
        method: 'POST',
        headers: {'host': 'demo-host.local'},
      );
      expect(denied.statusCode, 426);
      await denied.drain<void>();
      final wrong = await request(
        '/setup',
        headers: {'host': 'attacker.example'},
      );
      expect(wrong.statusCode, 403);
      await wrong.drain<void>();
    },
  );
  test('Mini loopback HTTP retains the existing local entry', () async {
    final page = await request('/');
    expect(page.statusCode, 200);
    expect(
      await page.transform(SystemEncoding().decoder).join(),
      'private-app',
    );
  });
}
