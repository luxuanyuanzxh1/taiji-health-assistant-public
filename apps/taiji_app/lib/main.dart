import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';

import 'app/taiji_app.dart';
import 'data/app_store.dart';
import 'data/apple_bridge.dart';
import 'domain/assistant_service.dart';
import 'features/course_media.dart';
import 'features/report_preview.dart';

Future<AppStore> bootstrap({AppleBridge? bridge}) async {
  WidgetsFlutterBinding.ensureInitialized();
  final native = bridge ?? AppleBridge();
  Future<Map<String, Object?>> transport(
    Map<String, String> payload,
    AssistantCancellation cancellation, [
    void Function(String fragment)? onPartial,
  ]) async {
    cancellation.whenCancelled.then((_) => native.cancelCloudChat());
    final history = payload['history'];
    final reply = await native.cloudChat(
      payload['text']!,
      voice: payload['mode'] == 'voice',
      context: payload['context'] ?? '',
      purpose: payload['purpose'] ?? 'chat',
      onPartial: onPartial,
      history: history == null
          ? const []
          : (jsonDecode(history) as List)
                .map((item) => Map<String, String>.from(item as Map))
                .toList(),
    );
    return reply.ok ? reply.data : <String, Object?>{'error': reply.message};
  }

  final store = AppStore(
    native,
    assistantService: RemoteAssistantAdapter(
      timeout: const Duration(seconds: 30),
      transport: transport,
      progressTransport: transport,
    ),
  );
  await store.initialize();
  // A presentation needs no local course access. A missing catalog must not block reports.
  if (!reportPreviewEnabled) {
    try {
      final (catalog, available, user) = await (
        loadCourseCatalog(),
        const CourseMedia().availableBuiltIns(),
        const CourseMedia().userCourses(),
      ).wait.timeout(const Duration(seconds: 8));
      await store.configureFitness([
        for (final course in [
          ...catalog.where((c) => available.contains(c.id)),
          ...user.where((c) => c.kind != 'link'),
        ])
          {
            'id': course.id,
            'title': course.title,
            'group': course.group,
            'seconds': course.durationSeconds,
          },
      ]);
    } catch (_) {
      store.fitnessError = '课程资料暂未就绪，原有记录保留。可重新打开后重试。';
    }
  }
  runApp(TaijiApp(store: store, bridge: native));
  unawaited(store.refreshJevIfEnabled(native));
  return store;
}

Future<void> main() async {
  await bootstrap();
}
