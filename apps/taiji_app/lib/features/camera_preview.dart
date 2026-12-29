import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../platform/browser_video.dart';

class TrainingScoreSummary extends StatelessWidget {
  const TrainingScoreSummary({super.key, required this.summary});
  final Map<String, dynamic> summary;
  @override
  Widget build(BuildContext context) {
    final count = summary['count'] as int;
    final average = summary['average'] as num?;
    if (count == 0 || average == null) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text(
          '本次平均 ${average.round()} 分',
          key: const Key('training-score-average'),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          '$count 次有效评分',
          key: const Key('training-score-count'),
          style: const TextStyle(color: Colors.white70),
        ),
      ],
    );
  }
}

class _VideoTexture extends StatefulWidget {
  const _VideoTexture(this.source, {this.mirrored = false, this.aspect = .75});
  final String source;
  final bool mirrored;
  final double aspect;
  @override
  State<_VideoTexture> createState() => _VideoTextureState();
}

class _VideoTextureState extends State<_VideoTexture> {
  late final Future<int?> texture = load();
  Future<int?> load() async {
    try {
      final response = await const MethodChannel('app.taiji/apple.v1')
          .invokeMapMethod<String, dynamic>('videoTextures');
      return (response?['data'] as Map?)?[widget.source] as int?;
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<int?>(
    future: texture,
    builder: (context, snapshot) => snapshot.data == null
        ? const ColoredBox(color: Colors.black)
        : ClipRect(
            child: FittedBox(
              fit: BoxFit.cover,
              child: SizedBox(
                width: widget.aspect,
                height: 1,
                child: Transform.flip(
                  flipX: widget.mirrored,
                  child: Texture(textureId: snapshot.data!),
                ),
              ),
            ),
          ),
  );
}

class CourseVideoPreview extends StatelessWidget {
  const CourseVideoPreview({super.key});
  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: 4 / 3,
    child: kIsWeb
        ? browserVideo('course')
        : defaultTargetPlatform == TargetPlatform.iOS
        ? const _VideoTexture('course', aspect: 4 / 3)
        : const ColoredBox(
            color: Colors.black,
            child: Center(child: Icon(Icons.videocam, color: Colors.white)),
          ),
  );
}

class CameraPreview extends StatelessWidget {
  const CameraPreview({
    super.key,
    required this.points,
    this.fullScreen = false,
    this.frameAspect = .75,
  });
  final Map<String, dynamic> points;
  final bool fullScreen;
  final double frameAspect;
  @override
  Widget build(BuildContext context) {
    final preview = Stack(
      fit: StackFit.expand,
      children: [
        if (kIsWeb)
          browserVideo('camera')
        else if (defaultTargetPlatform == TargetPlatform.iOS)
          _VideoTexture('camera', mirrored: true, aspect: frameAspect)
        else
          const ColoredBox(
            color: Color(0xFF282828),
            child: Center(
              child: Text(
                '相机预览需在 iPhone 验证',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ),
        IgnorePointer(
          child: CustomPaint(
            painter: _Points(points, fullScreen ? frameAspect : 3 / 4),
          ),
        ),
      ],
    );
    return fullScreen
        ? preview
        : AspectRatio(aspectRatio: 3 / 4, child: preview);
  }
}

class _Points extends CustomPainter {
  const _Points(this.points, this.frameAspect);
  final Map<String, dynamic> points;
  final double frameAspect;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.white;
    const connections = [
      ['left_shoulder_1_joint', 'right_shoulder_1_joint'],
      ['left_shoulder_1_joint', 'left_forearm_joint'],
      ['left_forearm_joint', 'left_hand_joint'],
      ['right_shoulder_1_joint', 'right_forearm_joint'],
      ['right_forearm_joint', 'right_hand_joint'],
      ['left_shoulder_1_joint', 'left_upLeg_joint'],
      ['right_shoulder_1_joint', 'right_upLeg_joint'],
      ['left_upLeg_joint', 'right_upLeg_joint'],
    ];
    Offset position(dynamic value) {
      final p = Map<String, dynamic>.from(value as Map);
      final aspect = frameAspect > 0 && frameAspect.isFinite
          ? frameAspect
          : .75;
      final width = math.max(size.width, size.height * aspect);
      final height = width / aspect;
      return Offset(
        (size.width - width) / 2 + (1 - (p['x'] as num)) * width,
        (size.height - height) / 2 + (1 - (p['y'] as num)) * height,
      );
    }

    final line = Paint()
      ..color = Colors.white.withValues(alpha: .8)
      ..strokeWidth = 2;
    for (final pair in connections) {
      if (points[pair[0]] != null && points[pair[1]] != null) {
        canvas.drawLine(
          position(points[pair[0]]),
          position(points[pair[1]]),
          line,
        );
      }
    }
    for (final value in points.values) {
      canvas.drawCircle(position(value), 4, paint);
    }
  }

  @override
  bool shouldRepaint(_Points old) =>
      old.points != points || old.frameAspect != frameAspect;
}
