import 'package:flutter/material.dart';

import '../data/app_store.dart';
import 'course_media.dart';
import 'course_cover.dart';
import 'visuals.dart';

class CourseRow extends StatelessWidget {
  const CourseRow({
    super.key,
    required this.course,
    required this.open,
    this.menu,
    this.analyzed = false,
  });
  final CourseItem course;
  final VoidCallback open;
  final Widget? menu;
  final bool analyzed;
  @override
  Widget build(BuildContext context) {
    final key = course.number ?? course.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
        child: ListTile(
          key: ValueKey('course-detail-$key'),
          onTap: open,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 4,
          ),
          leading: CourseCover(course, width: 76, height: 52),
          title: Text(
            course.title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            [
              if (course.duration != null) course.duration!,
              course.group ?? (course.kind == 'link' ? '链接' : '本机视频'),
              if (analyzed) '已分析',
            ].join(' · '),
          ),
          trailing:
              menu ??
              IconButton(
                key: ValueKey('course-$key'),
                tooltip: '查看${course.title}详情',
                icon: const Icon(Icons.play_circle_fill),
                onPressed: open,
              ),
        ),
      ),
    );
  }
}

class PersonalLibraryPage extends StatefulWidget {
  const PersonalLibraryPage({
    super.key,
    required this.catalog,
    required this.store,
    required this.personal,
    required this.open,
  });
  final List<CourseItem> catalog;
  final AppStore store;
  final PersonalCourses personal;
  final void Function(CourseItem) open;
  @override
  State<PersonalLibraryPage> createState() => _PersonalLibraryPageState();
}

class _PersonalLibraryPageState extends State<PersonalLibraryPage> {
  String view = '全部';
  bool managing = false, working = false;
  void message(String text) {
    if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<String?> linkDialog() async {
    String url = '';
    return showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, refresh) {
          final parsed = Uri.tryParse(url);
          final valid =
              parsed != null &&
              {'http', 'https'}.contains(parsed.scheme) &&
              parsed.host.isNotEmpty;
          return AlertDialog(
            title: const Text('粘贴课程链接'),
            content: TextField(
              autofocus: true,
              keyboardType: TextInputType.url,
              decoration: const InputDecoration(hintText: 'https://…'),
              onChanged: (input) => refresh(() => url = input.trim()),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: valid ? () => Navigator.pop(context, url) : null,
                child: const Text('保存链接'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> add(String method) async {
    if (working) return;
    setState(() => working = true);
    try {
      String? url;
      if (method == 'addLink') {
        url = await linkDialog();
        if (url == null || !mounted) return;
      }
      final item = await widget.personal.media.add(method, url: url);
      if (item == null || !mounted) return;
      final duplicate = widget.personal.items.any((old) => old.id == item.id);
      widget.personal.upsert(item);
      setState(() {
        view = '我添加的';
        managing = false;
      });
      message(duplicate ? '已在我的跟练中' : '已加入我的跟练');
    } catch (error) {
      message(courseError(error));
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> change(CourseItem course, String action) async {
    if (working) return;
    setState(() => working = true);
    try {
      if (action == '移出我的跟练' && !course.builtin) {
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('移出我的跟练？'),
            content: Text('从清单移除“${course.title}”，保留原文件。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('移出'),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
        await widget.personal.media.remove(course.id);
      } else if (course.builtin) {
        final ok = await widget.store.setCourseSaved(
          course.number!,
          favorites: action == '取消收藏',
          saved: false,
        );
        if (!ok) message(widget.store.error ?? '保存失败，请重试。');
        return;
      } else {
        await widget.personal.media.favorite(course.id, false);
      }
      await widget.personal.refresh();
    } catch (error) {
      message(courseError(error));
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.store, widget.personal]),
    builder: (context, _) {
      final local = widget.personal;
      final saved = widget.store.courseNumbers(favorites: false),
          stars = widget.store.courseNumbers(favorites: true);
      bool added(CourseItem c) => !c.builtin || saved.contains(c.number);
      bool favorite(CourseItem c) =>
          c.builtin ? stars.contains(c.number) : c.favorite;
      final courses = [...local.items, ...widget.catalog]
          .where(
            (c) => switch (view) {
              '我添加的' => added(c),
              '收藏' => favorite(c),
              '已分析' => local.analyzed.contains(c.id),
              _ => added(c) || favorite(c) || local.analyzed.contains(c.id),
            },
          )
          .toList();
      return Scaffold(
        bottomNavigationBar: SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 6),
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(top: BorderSide(color: sage)),
            ),
            child: Row(
              children: [
                for (final (method, label, icon) in const [
                  ('addLink', '粘贴链接', Icons.link),
                  ('importVideo', '导入视频', Icons.file_open_outlined),
                  ('captureVideo', '拍摄视频', Icons.videocam_outlined),
                ])
                  Expanded(
                    child: TextButton(
                      onPressed: working ? null : () => add(method),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon),
                          const SizedBox(height: 3),
                          Text(label, textAlign: TextAlign.center),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        appBar: AppBar(
          title: const Text('我的跟练'),
          actions: [
            TextButton(
              onPressed: () => setState(() => managing = !managing),
              child: Text(
                managing ? '完成' : '管理',
                style: const TextStyle(fontSize: 17),
              ),
            ),
          ],
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 9),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 5,
                runSpacing: 1,
                children: [
                  for (final label in const ['全部', '我添加的', '收藏', '已分析'])
                    ChoiceChip(
                      shape: const StadiumBorder(),
                      showCheckmark: false,
                      label: Text(
                        label,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      selected: view == label,
                      onSelected: (_) => setState(() => view = label),
                    ),
                ],
              ),
            ),
            if (local.loadError != null)
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Flexible(child: Text('个人课程暂未读取')),
                  TextButton(onPressed: local.refresh, child: const Text('重试')),
                ],
              ),
            Expanded(
              child: courses.isEmpty
                  ? Center(
                      child: Text(switch (view) {
                        '我添加的' => '还没有添加课程',
                        '收藏' => '还没有收藏的课程',
                        '已分析' => '还没有完成动作分析的课程',
                        _ => '在课程详情中添加或收藏，或从下方导入自己的课程。',
                      }, textAlign: TextAlign.center),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      itemCount: courses.length,
                      itemBuilder: (context, i) {
                        final c = courses[i];
                        final acts = [
                          if (added(c)) '移出我的跟练',
                          if (favorite(c)) '取消收藏',
                        ];
                        return CourseRow(
                          course: c,
                          open: () => widget.open(c),
                          analyzed: local.analyzed.contains(c.id),
                          menu: !managing
                              ? null
                              : acts.isEmpty
                              ? const SizedBox(width: 32)
                              : PopupMenuButton<String>(
                                  tooltip: '管理${c.title}',
                                  onSelected: (action) => change(c, action),
                                  itemBuilder: (_) => [
                                    for (final action in acts)
                                      PopupMenuItem(
                                        value: action,
                                        child: Text(action),
                                      ),
                                  ],
                                ),
                        );
                      },
                    ),
            ),
          ],
        ),
      );
    },
  );
}
