import 'package:flutter/material.dart';

import '../platform/course_image.dart';

import 'course_media.dart';
import 'visuals.dart';

class CourseCover extends StatelessWidget {
  const CourseCover(
    this.course, {
    super.key,
    required this.width,
    required this.height,
  });
  final CourseItem course;
  final double width, height;
  @override
  Widget build(BuildContext context) {
    final placeholder = ColoredBox(
      color: sage,
      child: Center(
        child: Icon(course.kind == 'link' ? Icons.link : Icons.movie_outlined),
      ),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: width,
        height: height,
        child: course.builtin
            ? Image.asset(
                'assets/course_covers/${course.id}.jpg',
                fit: BoxFit.cover,
                excludeFromSemantics: true,
                errorBuilder: (_, _, _) => placeholder,
              )
            : course.coverPath != null && course.coverPath!.isNotEmpty
            ? courseFileImage(course.coverPath!, placeholder)
            : placeholder,
      ),
    );
  }
}
