import 'dart:io';
import 'dart:convert';
import 'package:taiji_web_api/server.dart';
import 'package:taiji_web_api/transport.dart';

Future<void> main(List<String> args) async {
  final config = Map<String, dynamic>.from(
    jsonDecode(File(args.single).readAsStringSync()) as Map,
  );
  final addresses = <InternetAddress>[InternetAddress.loopbackIPv4];
  final lanAccess = config['lan_access'] == true;
  if (lanAccess) {
    final interfaces = List<String>.from(config['lan_interfaces'] as List);
    for (final network in await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    )) {
      if (!interfaces.contains(network.name)) continue;
      for (final address in network.addresses) {
        final bytes = address.rawAddress;
        if (bytes[0] == 10 ||
            (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
            (bytes[0] == 192 && bytes[1] == 168))
          addresses.add(address);
      }
    }
  }
  final app = TaijiServer(
    webRoot: config['web_root'] as String,
    mediaRoot: config['media_root'] as String,
    stateRoot: config['state_root'] as String,
    owner: config['owner'] as String,
    secretsHelper: config['secrets_helper'] as String?,
    development: config['development'] == true,
    localOnly: config['local_only'] == true,
    lanHosts: lanAccess
        ? {
            'localhost',
            '::1',
            (config['lan_hostname'] as String).toLowerCase(),
            ...addresses.map((address) => address.address),
          }
        : null,
  );
  final tls = config['tls'] as Map?;
  HttpsSettings? https;
  if (tls != null) {
    final context = SecurityContext()
      ..minimumTlsProtocolVersion = TlsProtocolVersion.tls1_2
      ..useCertificateChain(tls['certificate_chain'] as String)
      ..usePrivateKey(tls['private_key'] as String);
    https = HttpsSettings(
      context: context,
      port: tls['port'] as int,
      setupRoot: tls['setup_root'] as String,
      hostname: config['lan_hostname'] as String?,
    );
  }
  final servers = await startServers(
    app,
    addresses,
    config['port'] as int? ?? 18772,
    https: https,
  );
  stdout.writeln('太极网页服务已启动，端口 ${servers.first.port}。');
  ProcessSignal.sigterm.watch().listen((_) async {
    for (final server in servers) {
      await server.close(force: true);
    }
    app.close();
    exit(0);
  });
}
