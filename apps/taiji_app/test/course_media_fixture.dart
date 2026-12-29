import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:taiji_app/features/course_media.dart';

class CourseMediaFixture {
  List<String> available = List.generate(
    90,
    (i) => (i + 1).toString().padLeft(3, '0'),
  );
  final user = <Map<String, Object?>>[];
  final analyzed = <String>{};
  final calls = <String>[];
  Map<String, Object?>? picked;
  String? reference;
  Completer<void>? analysisGate;
  String? analysisError;

  void install() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(CourseMedia.channel, (call) async {
      calls.add(call.method);
      final args = (call.arguments as Map?) ?? {};
      final id = args['id'] as String?;
      switch (call.method) {
        case 'listAvailableBuiltIns':
          return available;
        case 'listUserCourses':
          return user;
        case 'listAnalyzed':
          return analyzed.toList();
        case 'clearReference':
          reference = null;
          return null;
        case 'setReference':
          reference = analyzed.contains(id) ? id : null;
          return reference != null;
        case 'importVideo':
        case 'captureVideo':
        case 'addLink':
          final row = call.method == 'addLink'
              ? <String, Object?>{
                  'id': 'url-lesson',
                  'title': '链接课程',
                  'kind': 'link',
                  'favorite': false,
                }
              : picked;
          if (row != null && !user.any((old) => row['id'] == old['id'])) {
            user.add(row);
          }
          return row;
        case 'analyzeCourse':
          if (analysisError != null) {
            throw PlatformException(
              code: 'unavailable',
              message: analysisError,
            );
          }
          if (analysisGate != null) await analysisGate!.future;
          analyzed.add(id!);
          return {'id': id, 'frames': 5, 'durationSeconds': 1.0};
        case 'cancelAnalysis':
          if (analysisGate != null && !analysisGate!.isCompleted) {
            analysisGate!.completeError(
              PlatformException(code: 'cancelled', message: '已取消分析'),
            );
          }
          return null;
        case 'playUserCourse':
          return null;
        case 'setUserFavorite':
          user.firstWhere((r) => r['id'] == id)['favorite'] = args['favorite'];
          return null;
        case 'removeUserCourse':
          user.removeWhere((r) => r['id'] == id);
          return null;
      }
      throw MissingPluginException();
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(CourseMedia.channel, null),
    );
  }
}
