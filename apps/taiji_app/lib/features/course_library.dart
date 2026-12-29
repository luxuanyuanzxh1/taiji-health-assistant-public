import 'dart:async';

import 'package:flutter/material.dart';

import '../data/app_store.dart';
import '../data/apple_bridge.dart';
import 'course_cover.dart';
import 'course_detail.dart';
import 'course_media.dart';
import 'course_personal.dart';
import 'visuals.dart';

class CourseLibrary extends StatefulWidget {
  const CourseLibrary({
    super.key,
    required this.bridge,
    required this.store,
    this.media = const CourseMedia(),
    this.openPractice,
    this.openCoursePractice,
    this.trainingMode = false,
    this.requestedCourseId,
  });
  final AppleBridge bridge;
  final AppStore store;
  final CourseMedia media;
  final Future<void> Function()? openPractice;
  final Future<void> Function(String id, String title)? openCoursePractice;
  final bool trainingMode;
  final String? requestedCourseId;
  @override
  State<CourseLibrary> createState() => _CourseLibraryState();
}

class _CourseLibraryState extends State<CourseLibrary>
    with WidgetsBindingObserver {
  late final PersonalCourses personal;
  late Future<List<CourseItem>> courses;
  String query = '';
  String? group;
  bool groupsView = false, opening = false, preparing = false;
  @override
  void initState() {
    super.initState();
    personal = PersonalCourses(widget.media);
    courses = loadAvailable();
    WidgetsBinding.instance.addObserver(this);
    unawaited(personal.refresh());
  }

  Future<List<CourseItem>> loadAvailable() async {
    final catalog = await loadCourseCatalog();
    final available = await widget.media.availableBuiltIns();
    final result = catalog
        .where((course) => available.contains(course.id))
        .toList();
    if (widget.requestedCourseId != null && !requestedOpened) {
      requestedOpened = true;
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => unawaited(openRequested(result)),
      );
    }
    return result;
  }

  bool requestedOpened = false;
  Future<void> openRequested(List<CourseItem> catalog) async {
    await personal.refresh();
    if (!mounted) return;
    final course = [
      ...catalog,
      ...personal.items,
    ].where((c) => c.id == widget.requestedCourseId).firstOrNull;
    if (course == null) {
      feedback(context)('这节课暂时不可用，请选择其他课程。');
      return;
    }
    if (personal.analyzed.contains(course.id)) {
      await prepare(context, course, reference: true);
    } else {
      detail(course);
    }
  }

  void reload() {
    setState(() => courses = loadAvailable());
    unawaited(personal.refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) reload();
  }

  void Function(String) feedback(BuildContext source) {
    final page = ModalRoute.of(source);
    final messenger = ScaffoldMessenger.of(source);
    return (String text) {
      if (messenger.mounted && page?.isCurrent == true) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(text)));
      }
    };
  }

  Future<void> play(BuildContext source, CourseItem course) async {
    if (opening || preparing) return;
    opening = true;
    final report = feedback(source);
    try {
      if (course.builtin) {
        final result = await widget.bridge.playCourse(course.number!);
        if (!result.ok && result.status != 'cancelled') report(result.message);
      } else {
        await widget.media.play(course.id);
      }
    } catch (error) {
      report(courseError(error));
    } finally {
      opening = false;
    }
  }

  Future<void> prepare(
    BuildContext source,
    CourseItem course, {
    required bool reference,
  }) async {
    if (preparing) return;
    final report = feedback(source);
    final page = ModalRoute.of(source);
    preparing = true;
    try {
      if (widget.store.active != null) {
        final finished = await widget.store.finishTraining();
        if (!mounted || page?.isCurrent != true) return;
        if (!finished) {
          report(widget.store.error ?? '上次练习尚未保存，请稍后重试。');
          return;
        }
      }
      if (opening) {
        final cancel = await widget.bridge.cancelCourse();
        if (!mounted || page?.isCurrent != true) return;
        if (!cancel.ok && cancel.status != 'cancelled') {
          report(cancel.message);
          return;
        }
      }
      if (reference) {
        final selected = await widget.media.selectReference(course.id);
        if (!mounted || page?.isCurrent != true) return;
        if (!selected) {
          report('尚无可用的本课动作参考，请先分析视频。');
          return;
        }
        await widget.openCoursePractice?.call(course.id, course.title);
      } else {
        await widget.openPractice?.call();
      }
    } catch (error) {
      report(courseError(error));
    } finally {
      preparing = false;
    }
  }

  void push(WidgetBuilder builder) {
    if (opening) unawaited(widget.bridge.cancelCourse());
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => PopScope(
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) unawaited(widget.bridge.cancelCourse());
          },
          child: builder(context),
        ),
      ),
    );
  }

  void detail(CourseItem course) => push(
    (_) => CourseDetail(
      course: course,
      store: widget.store,
      personal: personal,
      play: (source) => play(source, course),
      prepare: (source, {required reference}) =>
          prepare(source, course, reference: reference),
      hasPractice: widget.openPractice != null,
      hasReference: widget.openCoursePractice != null,
      trainingMode: widget.trainingMode,
    ),
  );
  void mine(List<CourseItem> catalog) {
    unawaited(personal.refresh());
    push(
      (_) => PersonalLibraryPage(
        catalog: catalog,
        store: widget.store,
        personal: personal,
        open: detail,
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(widget.bridge.cancelCourse());
    personal.dispose();
    super.dispose();
  }

  Widget filterButton(String label, bool selected, VoidCallback onTap) =>
      ChoiceChip(
        shape: const StadiumBorder(),
        showCheckmark: false,
        selected: selected,
        label: Text(
          label,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        onSelected: (_) => onTap(),
      );
  Widget groupShortcuts() => LayoutBuilder(
    builder: (context, constraints) {
      const icons = [
        Icons.spa_outlined,
        Icons.layers_outlined,
        Icons.self_improvement,
        Icons.track_changes,
      ];
      final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
      final columns = constraints.maxWidth < 290 || largeText ? 2 : 4;
      const gap = 6.0;
      final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [
          for (final (i, label) in courseGroups.indexed)
            SizedBox(
              width: width,
              child: Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(15),
                child: InkWell(
                  key: ValueKey('course-shortcut-$label'),
                  borderRadius: BorderRadius.circular(15),
                  onTap: () => setState(() {
                    groupsView = true;
                    group = label;
                  }),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: 8,
                      horizontal: 2,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icons[i], size: 22),
                        const SizedBox(height: 2),
                        Text(
                          label,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
  @override
  Widget build(BuildContext context) => PopScope(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) unawaited(widget.bridge.cancelCourse());
    },
    child: FutureBuilder<List<CourseItem>>(
      future: courses,
      builder: (context, snapshot) {
        if (!snapshot.hasData && !snapshot.hasError) {
          return const Center(child: CircularProgressIndicator());
        }
        final catalog = snapshot.data ?? const <CourseItem>[];
        final featured =
            catalog.where((c) => c.number == 59).firstOrNull ??
            catalog.firstOrNull;
        return ListenableBuilder(
          listenable: personal,
          builder: (context, _) {
            final items = [if (query.isNotEmpty) ...personal.items, ...catalog]
                .where(
                  (c) =>
                      (!groupsView || group == null || c.group == group) &&
                      c.matches(query),
                )
                .toList();
            final header = Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        onChanged: (value) =>
                            setState(() => query = value.trim()),
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search),
                          hintText: '搜索课程 / 动作',
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(24),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton.filled(
                      key: const Key('add-course'),
                      tooltip: '添加课程',
                      icon: const Icon(Icons.add),
                      onPressed: () => mine(catalog),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 7,
                  runSpacing: 4,
                  children: [
                    filterButton(
                      '推荐课程',
                      !groupsView,
                      () => setState(() {
                        groupsView = false;
                        group = null;
                      }),
                    ),
                    filterButton('我的跟练', false, () => mine(catalog)),
                    filterButton(
                      '分类',
                      groupsView,
                      () => setState(() => groupsView = true),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (groupsView)
                  Wrap(
                    spacing: 6,
                    runSpacing: 3,
                    children: [
                      for (final value in [null, ...courseGroups])
                        filterButton(
                          value ?? '全部',
                          group == value,
                          () => setState(() => group = value),
                        ),
                    ],
                  )
                else if (query.isEmpty && featured != null) ...[
                  Semantics(
                    button: true,
                    label: '推荐课程 ${featured.title}',
                    child: InkWell(
                      onTap: () => detail(featured),
                      borderRadius: BorderRadius.circular(15),
                      child: Stack(
                        alignment: Alignment.bottomLeft,
                        children: [
                          CourseCover(
                            featured,
                            width: double.infinity,
                            height: 118,
                          ),
                          Positioned.fill(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(12),
                                gradient: const LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomLeft,
                                  colors: [Colors.transparent, Colors.black87],
                                ),
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    featured.title,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 21,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                const Icon(
                                  Icons.play_circle_fill,
                                  color: Colors.white,
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  groupShortcuts(),
                  const SizedBox(height: 10),
                  heading('精选课程'),
                ],
                const SizedBox(height: 7),
                if (catalog.isEmpty && query.isEmpty)
                  ListTile(
                    title: Text(snapshot.hasError ? '暂时无法读取本机课程' : '尚未导入内置课程'),
                    subtitle: const Text('完成本机离线导入后刷新。'),
                    trailing: IconButton(
                      tooltip: '刷新课程',
                      onPressed: reload,
                      icon: const Icon(Icons.refresh),
                    ),
                  ),
                if (items.isEmpty && (query.isNotEmpty || group != null))
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(26),
                      child: Text('没有找到课程'),
                    ),
                  ),
              ],
            );
            return ListView.builder(
              key: const Key('course-list'),
              padding: const EdgeInsets.fromLTRB(15, 7, 15, 24),
              itemCount: items.length + 1,
              itemBuilder: (context, index) {
                if (index == 0) return header;
                final item = items[index - 1];
                return CourseRow(
                  course: item,
                  open: () => detail(item),
                  analyzed: personal.analyzed.contains(item.id),
                );
              },
            );
          },
        );
      },
    ),
  );
}
