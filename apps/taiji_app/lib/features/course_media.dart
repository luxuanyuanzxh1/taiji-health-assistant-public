import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../platform/platform_transport.dart';

const courseGroups = ['零基础', '陈式基础', '套路教学', '专项练习'];

class CourseItem {
  const CourseItem({
    required this.id,
    required this.title,
    required this.originalTitle,
    required this.kind,
    this.number,
    this.group,
    this.coverPath,
    this.durationSeconds,
    this.favorite = false,
  });
  final String id, title, originalTitle, kind;
  final int? number;
  final double? durationSeconds;
  String? get duration {
    if (durationSeconds == null || durationSeconds! <= 0) return null;
    final time = Duration(seconds: durationSeconds!.round());
    final minutes = (time.inMinutes % 60).toString().padLeft(
      time.inHours > 0 ? 2 : 1,
      '0',
    );
    return '${time.inHours > 0 ? "${time.inHours}:" : ""}$minutes:${(time.inSeconds % 60).toString().padLeft(2, "0")}';
  }

  final String? group, coverPath;
  final bool favorite;
  bool get builtin => number != null;

  factory CourseItem.user(Map<Object?, Object?> row) {
    final id = row['id'] as String;
    final title = row['title'] as String;
    return CourseItem(
      id: id,
      title: title,
      originalTitle: title,
      kind: row['kind'] as String? ?? 'file',
      coverPath: row['coverPath'] as String?,
      durationSeconds: (row['durationSeconds'] as num?)?.toDouble(),
      favorite: row['favorite'] == true,
    );
  }
  bool matches(String query) =>
      originalTitle.contains(query) ||
      title.contains(query) ||
      (number != null && id.contains(query));
}

Future<List<CourseItem>> loadCourseCatalog() async {
  final source = await rootBundle.loadString('assets/videos/catalog.json');
  final rows = (jsonDecode(source) as List).cast<Map<String, dynamic>>();
  return rows.map((row) {
    final n = row['number'] as int, title = row['title'] as String;
    return CourseItem(
      id: n.toString().padLeft(3, '0'),
      number: n,
      originalTitle: title,
      title: row['short_title'] as String? ?? title,
      kind: 'builtin',
      group: row['category'] as String?,
      durationSeconds: (row['duration_seconds'] as num?)?.toDouble(),
    );
  }).toList();
}

class CourseMedia {
  const CourseMedia();
  static const channel = MethodChannel('taiji/course_media');
  static Future<T?> _method<T>(
    String method, [
    Map<String, dynamic>? args,
  ]) async => await invokePlatform(channel.name, method, args) as T?;
  static Future<List<T>?> _list<T>(
    String method, [
    Map<String, dynamic>? args,
  ]) async =>
      (await invokePlatform(channel.name, method, args) as List?)?.cast<T>();
  static Future<Map<K, V>?> _map<K, V>(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    final value = await invokePlatform(channel.name, method, args);
    return value == null ? null : Map<K, V>.from(value as Map);
  }

  Future<Set<String>> availableBuiltIns() async =>
      (await _list<String>('listAvailableBuiltIns') ?? []).toSet();
  Future<List<CourseItem>> userCourses() async {
    final rows = await _list<Object?>('listUserCourses') ?? [];
    return rows.cast<Map<Object?, Object?>>().map(CourseItem.user).toList();
  }

  Future<Set<String>> analyzedIds() async =>
      (await _list<String>('listAnalyzed') ?? []).toSet();

  Future<CourseItem?> add(String method, {String? url}) async {
    final row = await _map<Object?, Object?>(
      method,
      url == null ? null : {'url': url},
    );
    return row == null ? null : CourseItem.user(row);
  }

  Future<void> favorite(String id, bool favorite) =>
      _method<void>('setUserFavorite', {'id': id, 'favorite': favorite});
  Future<void> remove(String id) =>
      _method<void>('removeUserCourse', {'id': id});
  Future<void> play(String id) => _method<void>('playUserCourse', {'id': id});
  Future<Map<Object?, Object?>> analyze(String id) async =>
      await _map<Object?, Object?>('analyzeCourse', {'id': id}) ?? {};
  Future<void> cancelAnalysis(String id) =>
      _method<void>('cancelAnalysis', {'id': id});
  Future<bool> selectReference(String id) async =>
      await _method<bool>('setReference', {'id': id}) ?? false;
}

String courseError(Object error) =>
    error is PlatformException && error.message?.isNotEmpty == true
    ? error.message!
    : '此操作暂时不可用，请稍后再试。';

class PersonalCourses extends ChangeNotifier {
  PersonalCourses(this.media);
  final CourseMedia media;
  List<CourseItem> items = [];
  Set<String> analyzed = {};
  String? loadError;
  bool closed = false;
  int revision = 0;

  Future<void> refresh() async {
    final request = ++revision;
    try {
      final result = await Future.wait<Object>([
        media.userCourses(),
        media.analyzedIds(),
      ]);
      if (closed || request != revision) return;
      items = result[0] as List<CourseItem>;
      analyzed = result[1] as Set<String>;
      loadError = null;
    } catch (error) {
      if (closed || request != revision) return;
      loadError = courseError(error);
    }
    notifyListeners();
  }

  void upsert(CourseItem item) {
    if (closed) return;
    revision++; // A picker result can arrive while the app-resume query is pending.
    items = [item, ...items.where((other) => other.id != item.id)];
    notifyListeners();
  }

  void completed(String id) {
    if (closed) return;
    revision++;
    analyzed = {...analyzed, id};
    notifyListeners();
  }

  @override
  void dispose() {
    closed = true;
    super.dispose();
  }
}
