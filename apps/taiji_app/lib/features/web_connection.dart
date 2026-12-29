import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/app_store.dart';
import '../data/apple_bridge.dart';
import '../data/private_sync.dart';

class WebConnectionPage extends StatefulWidget {
  const WebConnectionPage({
    super.key,
    required this.store,
    required this.bridge,
  });
  final AppStore store;
  final AppleBridge bridge;
  @override
  State<WebConnectionPage> createState() => _WebConnectionPageState();
}

class _WebConnectionPageState extends State<WebConnectionPage> {
  final endpoint = TextEditingController(
    text: const String.fromEnvironment('TAIJI_WEB_URL'),
  );
  String? lastSync, message;
  bool busy = false;
  PrivateSyncClient? client;
  @override
  void initState() {
    super.initState();
    _status();
  }

  Future<void> _status() async {
    final result = await widget.bridge.webSyncStatus();
    if (!mounted) return;
    setState(() {
      if (result.data['endpoint'] is String &&
          (result.data['endpoint'] as String).isNotEmpty) {
        endpoint.text = result.data['endpoint'] as String;
      }
      lastSync = result.data['last_sync'] as String?;
    });
  }

  @override
  void dispose() {
    client?.cancel();
    endpoint.dispose();
    super.dispose();
  }

  Future<void> synchronize() async {
    if (busy || widget.store.busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    widget.store.setAppActive(false);
    try {
      BridgeReply result;
      if (kIsWeb) {
        await widget.store.initialize();
        result = const BridgeReply('ok', '已重新读取服务电脑资料。');
      } else {
        client = PrivateSyncClient(widget.bridge);
        result = await client!.synchronize(endpoint.text);
        if (result.ok) await widget.store.initialize();
      }
      if (mounted) setState(() => message = result.message);
      await _status();
    } finally {
      widget.store.setAppActive(
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed,
      );
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    padding: const EdgeInsets.all(24),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '手机与网页同步',
          style: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 18),
        Text(
          kIsWeb ? '网页记录保存到你的服务电脑。手机在前台主动同步后，健康、训练、聊天和个人档案会合并显示。' : '通过本人 Tailscale 私网同步到 Mac mini，原手机资料保留。同步不会复制密钥，也不会将原有资料交给模型供应商。',
        ),
        const SizedBox(height: 20),
        if (!kIsWeb)
          TextField(
            controller: endpoint,
            enabled: !busy,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: 'Mac mini 网页地址',
              hintText: 'https://主机.私网.ts.net/',
              border: OutlineInputBorder(),
            ),
          ),
        const SizedBox(height: 18),
        Text(
          lastSync == null
              ? '手机尚未完成同步。'
              : '上次同步：${DateTime.tryParse(lastSync!)?.toLocal().toString() ?? lastSync}',
        ),
        const SizedBox(height: 18),
        FilledButton(
          onPressed: busy ? null : synchronize,
          child: Text(
            busy
                ? '正在同步…'
                : kIsWeb
                ? '刷新网页资料'
                : '保留原资料并同步',
          ),
        ),
        if (busy)
          TextButton(
            onPressed: () => client?.cancel(),
            child: const Text('取消本次同步'),
          ),
        const SizedBox(height: 12),
        if (message != null) Text(message!, semanticsLabel: message),
        const Divider(height: 36),
        const Text('Apple 健康仍由手机读取。网页上保存的提醒安排，在手机完成同步和系统回读后生效。'),
      ],
    ),
  );
}
