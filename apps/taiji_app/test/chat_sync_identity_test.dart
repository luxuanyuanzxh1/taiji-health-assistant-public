import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/data/app_store.dart';
import 'package:taiji_app/domain/assistant_service.dart';

import 'app_flow_test.dart' show MemoryPersistence;

void main() {
  test('chat messages save with distinct identities and survive reload on native and web', () async {
    final disk = MemoryPersistence();
    final store = AppStore(
      disk,
      assistantService: RemoteAssistantAdapter(
        transport: (_, _) async => {'text': '你好'},
      ),
    );
    await store.initialize();
    await store.chooseMode(store.mode);
    expect(await store.sendMessage('你好'), isTrue);
    expect(await store.sendMessage('你好'), isTrue);
    expect(await store.saveActionConversation('暂停', '已暂停'), isTrue);
    expect(await store.saveActionConversation('暂停', '已暂停'), isTrue);
    expect(store.error, isNull);
    expect(store.chat.length, 8);
    final ids = store.chat.map((x) => x['id']).toList();
    expect(ids.every((x) => x is String && x.isNotEmpty), isTrue);
    expect(ids.toSet().length, 8);
    final saved = store.chat;
    store.dispose();

    final reopened = AppStore(disk);
    await reopened.initialize();
    expect(reopened.chat, saved);
    reopened.dispose();
  });
}
