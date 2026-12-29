import 'package:flutter/foundation.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../data/app_store.dart';
import 'course_cover.dart';
import 'course_media.dart';

class CourseDetail extends StatefulWidget {
  const CourseDetail({
    super.key,
    required this.course,
    required this.store,
    required this.personal,
    required this.play,
    required this.prepare,
    required this.hasPractice,
    required this.hasReference,
    this.trainingMode = false,
  });
  final CourseItem course;
  final AppStore store;
  final PersonalCourses personal;
  final bool hasPractice, hasReference;
  final bool trainingMode;
  final Future<void> Function(BuildContext) play;
  final Future<void> Function(BuildContext, {required bool reference}) prepare;
  @override
  State<CourseDetail> createState() => _CourseDetailState();
}

class _CourseDetailState extends State<CourseDetail>
    with WidgetsBindingObserver {
  bool analyzing = false, cancelling = false, saving = false;
  String? analysisMessage;
  CourseItem get course => widget.course;
  CourseMedia get media => widget.personal.media;

  Future<void> startPractice() async {
    if (!await startAnalysis()) return;
    if (!mounted) return;
    if (widget.personal.analyzed.contains(course.id)) {
      await widget.prepare(context, reference: true);
    }
  }

  void message(String value) {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(value)));
  }

  Future<void> save({required bool favorite, required bool next}) async {
    if (saving) return;
    setState(() => saving = true);
    try {
      if (course.builtin) {
        final ok = await widget.store.setCourseSaved(
          course.number!,
          favorites: favorite,
          saved: next,
        );
        if (!ok) message(widget.store.error ?? '无法保存，请重试。');
      } else {
        await media.favorite(course.id, next);
        await widget.personal.refresh();
        if (widget.personal.loadError != null) {
          message(widget.personal.loadError!);
        }
      }
    } catch (error) {
      message(courseError(error));
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(cancel());
    }
  }

  Future<bool> startAnalysis() async {
    if (analyzing) return false;
    setState(() {
      analyzing = true;
      analysisMessage = null;
    });
    try {
      final result = await media.analyze(course.id);
      if (!mounted) return false;
      if (cancelling) {
        setState(() => analysisMessage = '已取消分析，可以重新开始。');
        return false;
      }
      // Successful analyses are persisted by the native service. Use its index
      // to avoid marking an empty or interrupted result as available.
      final available = await media.analyzedIds();
      if (!mounted) return false;
      if (!available.contains(course.id)) {
        setState(() => analysisMessage = '没有可用的动作参考，请检查视频后重试。');
        return false;
      }
      widget.personal.completed(course.id);
      final frameCount = result['frames'] as int?;
      setState(
        () => analysisMessage = frameCount == null
            ? '动作参考已就绪，可以开始本课跟练。'
            : '已提取 $frameCount 帧动作参考，可以开始本课跟练。',
      );
      return true;
    } catch (error) {
      if (mounted) {
        setState(
          () => analysisMessage = cancelling
              ? '已取消分析，可以重新开始。'
              : courseError(error),
        );
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          analyzing = false;
          cancelling = false;
        });
      }
    }
  }

  Future<void> cancel() async {
    if (!analyzing || cancelling) return;
    setState(() => cancelling = true);
    try {
      await media.cancelAnalysis(course.id);
    } catch (error) {
      if (mounted) {
        setState(() => cancelling = false);
        message(courseError(error));
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (analyzing && !cancelling) {
      unawaited(media.cancelAnalysis(course.id).catchError((Object _) {}));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.store, widget.personal]),
    builder: (context, _) {
      final selected =
          widget.personal.items.where((e) => e.id == course.id).firstOrNull ??
          course;
      final favorite = course.builtin
          ? widget.store.courseNumbers(favorites: true).contains(course.number)
          : selected.favorite;
      final added =
          course.builtin &&
          widget.store.courseNumbers(favorites: false).contains(course.number);
      return Scaffold(
        appBar: AppBar(
          title: const Text('课程详情'),
          actions: [
            IconButton(
              key: const Key('detail-favorite'),
              tooltip: favorite ? '已收藏' : '收藏课程',
              onPressed: saving
                  ? null
                  : () => save(favorite: true, next: !favorite),
              icon: Icon(favorite ? Icons.favorite : Icons.favorite_border),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            InkWell(
              key: const Key('detail-play'),
              onTap: () => widget.play(context),
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CourseCover(
                    course,
                    width: double.infinity,
                    height: MediaQuery.sizeOf(context).height < 690 ? 117 : 165,
                  ),
                  const CircleAvatar(
                    backgroundColor: Colors.black54,
                    foregroundColor: Colors.white,
                    radius: 24,
                    child: Icon(Icons.play_arrow, size: 34),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Text(
              course.title,
              style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w700),
            ),
            Wrap(
              spacing: 9,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  course.builtin
                      ? course.number! > 90
                            ? '连贯跟练 · ${course.group}'
                            : '第 ${course.number} 课 · ${course.group}'
                      : course.kind == 'link'
                      ? '已保存链接'
                      : '本机视频',
                ),
                if (course.duration != null) Text(course.duration!),
                if (favorite) const Text('已收藏'),
                if (course.builtin)
                  TextButton.icon(
                    key: const Key('detail-practice'),
                    onPressed: saving
                        ? null
                        : () => save(favorite: false, next: !added),
                    icon: Icon(
                      added ? Icons.playlist_add_check : Icons.playlist_add,
                    ),
                    label: Text(added ? '从我的跟练移除' : '加入我的跟练'),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('course-start'),
              onPressed: analyzing
                  ? null
                  : () async {
                      if (!widget.trainingMode) {
                        await widget.play(context);
                      } else {
                        await startPractice();
                      }
                    },
              style: FilledButton.styleFrom(
                minimumSize: const Size.fromHeight(56),
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 16,
                ),
                backgroundColor: Colors.black,
                foregroundColor: Colors.white,
                textStyle: const TextStyle(
                  fontFamily: kIsWeb ? 'TaijiSans' : 'PingFang SC',
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(28),
                ),
              ),
              icon: Icon(
                widget.trainingMode
                    ? Icons.videocam_outlined
                    : Icons.play_arrow,
              ),
              label: Text(analyzing ? '正在准备课程…' : '开始'),
            ),
            if (!widget.trainingMode && widget.hasReference) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('course-camera'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(56),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 16,
                  ),
                  backgroundColor: Colors.white,
                  foregroundColor: Colors.black,
                  side: const BorderSide(color: Colors.black),
                  textStyle: const TextStyle(
                    fontFamily: kIsWeb ? 'TaijiSans' : 'PingFang SC',
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
                onPressed: analyzing ? null : startPractice,
                icon: const Icon(Icons.camera_alt_outlined),
                label: const Text('相机跟练'),
              ),
            ],
            if (analysisMessage != null) Text(analysisMessage!),
          ],
        ),
      );
    },
  );
}
