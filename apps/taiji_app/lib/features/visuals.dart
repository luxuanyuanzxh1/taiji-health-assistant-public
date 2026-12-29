import 'package:flutter/foundation.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../domain/domain.dart';

const cream = Color(0xFFF8F8F6),
    green = Color(0xFF171717),
    sage = Color(0xFFE9E9E7),
    gold = Color(0xFF777777),
    muted = Color(0xFF656565);

class TaijiMark extends StatelessWidget {
  const TaijiMark({super.key, this.size = 120});
  final double size;
  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size.square(size), painter: _TaijiMarkPainter());
}

class _TaijiMarkPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final r = size.width / 2;
    canvas.drawCircle(
      center,
      r * .98,
      Paint()..color = green.withValues(alpha: .05),
    );
    canvas.drawCircle(center, r * .91, Paint()..color = sage);
    canvas.drawCircle(center, r * .84, Paint()..color = Colors.white);
    yinYang(canvas, center, r * .76);
    canvas.drawCircle(
      center,
      r * .76,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.45, -.55),
          radius: 1.1,
          colors: [
            Colors.white.withValues(alpha: .38),
            Colors.transparent,
            Colors.black.withValues(alpha: .16),
          ],
          stops: const [0, .62, 1],
        ).createShader(Rect.fromCircle(center: center, radius: r * .76)),
    );
  }

  @override
  bool shouldRepaint(covariant _TaijiMarkPainter oldDelegate) => false;
}

class Landscape extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < 3; i++) {
      final y = size.height * (.66 + i * .10);
      final h = size.height * (.12 - i * .015);
      final w = size.width;
      final path = Path()
        ..moveTo(0, size.height)
        ..lineTo(0, y);
      path.cubicTo(w * .08, y - h * .12, w * .11, y - h, w * .18, y - h * .7);
      path.cubicTo(
        w * .26,
        y - h * .15,
        w * .28,
        y + h * .18,
        w * .35,
        y - h * .35,
      );
      path.cubicTo(w * .43, y - h, w * .47, y - h * .75, w * .53, y - h * .15);
      path.cubicTo(
        w * .61,
        y + h * .22,
        w * .68,
        y - h * .30,
        w * .73,
        y - h * .8,
      );
      path.cubicTo(
        w * .79,
        y - h * 1.15,
        w * .85,
        y - h * .3,
        w * .91,
        y - h * .45,
      );
      path.cubicTo(w * .95, y - h * .55, w * .98, y - h * .18, w, y);
      path
        ..lineTo(size.width, size.height)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              green.withValues(alpha: .09 + i * .025),
              cream.withValues(alpha: .12),
            ],
          ).createShader(Rect.fromLTWH(0, y - h, w, size.height - y + h)),
      );
    }
  }

  @override
  bool shouldRepaint(covariant Landscape oldDelegate) => false;
}

class ReferenceScene extends StatelessWidget {
  const ReferenceScene({super.key, this.scene = 'hero'});
  final String scene;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final (width, height) = switch (scene) {
        'footer' => (941.0, 145.0),
        'practice' => (941.0, 284.0),
        'report' => (941.0, 244.0),
        'profile' => (520.0, 157.0),
        _ => (941.0, 305.0),
      };
      return ExcludeSemantics(
        child: ColorFiltered(
          colorFilter: const ColorFilter.matrix([
            .2126,
            .7152,
            .0722,
            0,
            0,
            .2126,
            .7152,
            .0722,
            0,
            0,
            .2126,
            .7152,
            .0722,
            0,
            0,
            0,
            0,
            0,
            1,
            0,
          ]),
          child: Image.asset(
            'assets/art/mountain_$scene.png',
            width: constraints.maxWidth,
            height: constraints.maxWidth * height / width,
            fit: BoxFit.fill,
          ),
        ),
      );
    },
  );
}

class Bagua extends StatelessWidget {
  const Bagua({super.key, this.state, this.size = 220});
  final EightState? state;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    label: state == null ? '八态未确定，无卦象' : '${state!.chineseName}卦，按上中下爻绘制',
    child: CustomPaint(size: Size.square(size), painter: BaguaPainter(state)),
  );
}

class BaguaPainter extends CustomPainter {
  BaguaPainter(this.state);
  final EightState? state;
  static const bits = [
    [1, 1, 1],
    [0, 1, 1],
    [1, 0, 1],
    [0, 0, 1],
    [1, 1, 0],
    [0, 1, 0],
    [1, 0, 0],
    [0, 0, 0],
  ];
  @override
  void paint(Canvas c, Size s) {
    final center = s.center(Offset.zero), r = s.width / 2;
    c.drawCircle(
      center,
      r * .95,
      Paint()
        ..color = green.withValues(alpha: .14)
        ..style = PaintingStyle.stroke,
    );
    c.drawCircle(
      center,
      r * .57,
      Paint()
        ..color = green.withValues(alpha: .10)
        ..style = PaintingStyle.stroke,
    );
    yinYang(c, center, r * .42);
    for (var i = 0; i < 8; i++) {
      final angle = -math.pi / 2 + i * math.pi / 4;
      final pos = center + Offset(math.cos(angle), math.sin(angle)) * r * .77;
      final selected = state?.index == i;
      if (selected) {
        final direction = Offset(math.cos(angle), math.sin(angle));
        final tip = center + direction * r * .91;
        final side = Offset(-direction.dy, direction.dx) * r * .045;
        final arrow = Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(
            (tip + direction * r * .09 + side).dx,
            (tip + direction * r * .09 + side).dy,
          )
          ..lineTo(
            (tip + direction * r * .09 - side).dx,
            (tip + direction * r * .09 - side).dy,
          )
          ..close();
        c.drawPath(arrow, Paint()..color = const Color(0xFF222222));
        c.drawCircle(
          pos,
          r * .205,
          Paint()..color = gold.withValues(alpha: .27),
        );
      }
      final color = selected
          ? const Color(0xFF333333)
          : green.withValues(alpha: .47);
      for (var line = 0; line < 3; line++) {
        final y = pos.dy - 13 + line * 5;
        final p = Paint()
          ..color = color
          ..strokeWidth = 3
          ..strokeCap = StrokeCap.round;
        if (bits[i][line] == 1) {
          c.drawLine(Offset(pos.dx - 9, y), Offset(pos.dx + 9, y), p);
        } else {
          c.drawLine(Offset(pos.dx - 9, y), Offset(pos.dx - 3, y), p);
          c.drawLine(Offset(pos.dx + 3, y), Offset(pos.dx + 9, y), p);
        }
      }
      final text = TextPainter(
        text: TextSpan(
          text: EightState.values[i].chineseName,
          style: TextStyle(fontSize: r * .105, color: color),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(c, Offset(pos.dx - text.width / 2, pos.dy + 5));
    }
    if (state == null) {
      c.drawCircle(
        center,
        r * .46,
        Paint()..color = cream.withValues(alpha: .91),
      );
      final text = TextPainter(
        text: TextSpan(
          text: '待记录',
          style: TextStyle(fontSize: r * .23, color: green),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(c, center - Offset(text.width / 2, text.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant BaguaPainter old) => old.state != state;
}

void yinYang(Canvas c, Offset o, double r) {
  c.drawCircle(o, r, Paint()..color = cream);
  final path = Path()
    ..moveTo(o.dx, o.dy - r)
    ..arcTo(Rect.fromCircle(center: o, radius: r), -math.pi / 2, math.pi, false)
    ..arcTo(
      Rect.fromCircle(center: o + Offset(0, r / 2), radius: r / 2),
      math.pi / 2,
      -math.pi,
      false,
    )
    ..arcTo(
      Rect.fromCircle(center: o - Offset(0, r / 2), radius: r / 2),
      math.pi / 2,
      math.pi,
      false,
    )
    ..close();
  c.drawPath(path, Paint()..color = green);
  c.drawCircle(o - Offset(0, r / 2), r * .13, Paint()..color = cream);
  c.drawCircle(o + Offset(0, r / 2), r * .13, Paint()..color = green);
}

class Companion extends StatelessWidget {
  const Companion({super.key, this.size = 200});
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
    label: '微笑的太极软件伙伴',
    child: CustomPaint(
      size: Size(size, size * .85),
      painter: CompanionPainter(),
    ),
  );
}

class CompanionPainter extends CustomPainter {
  @override
  void paint(Canvas c, Size s) {
    c.save();
    c.scale(s.width / 200, s.height / 170);
    c.drawCircle(const Offset(100, 82), 77, Paint()..color = sage);
    c.drawOval(
      const Rect.fromLTWH(44, 148, 112, 13),
      Paint()..color = green.withValues(alpha: .10),
    );
    final body = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFFFFFFFF), Color(0xFFD2D2D2)],
      ).createShader(const Rect.fromLTWH(45, 30, 110, 125));
    c.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(60, 102, 80, 51),
        const Radius.circular(27),
      ),
      body,
    );
    c.drawOval(const Rect.fromLTWH(42, 112, 24, 32), body);
    c.drawOval(const Rect.fromLTWH(134, 112, 24, 32), body);
    c.drawCircle(const Offset(100, 25), 14, body);
    c.drawCircle(const Offset(100, 25), 6, Paint()..color = green);
    c.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(35, 35, 130, 84),
        const Radius.circular(35),
      ),
      body,
    );
    c.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(47, 47, 106, 59),
        const Radius.circular(25),
      ),
      Paint()..color = green,
    );
    final eye = Paint()
      ..color = const Color(0xFFF2F2F2)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    c.drawArc(
      const Rect.fromLTWH(66, 65, 20, 19),
      math.pi,
      math.pi,
      false,
      eye,
    );
    c.drawArc(
      const Rect.fromLTWH(114, 65, 20, 19),
      math.pi,
      math.pi,
      false,
      eye,
    );
    c.drawArc(
      const Rect.fromLTWH(91, 77, 18, 12),
      0,
      math.pi,
      false,
      eye..strokeWidth = 2,
    );
    yinYang(c, const Offset(100, 132), 14);
    c.restore();
  }

  @override
  bool shouldRepaint(covariant CompanionPainter old) => false;
}

class Surface extends StatelessWidget {
  const Surface({
    super.key,
    required this.child,
    this.color = Colors.white,
    this.padding = const EdgeInsets.all(18),
    this.landscape = false,
    this.bottomMargin = 14,
  });
  final Widget child;
  final Color color;
  final EdgeInsets padding;
  final bool landscape;
  final double bottomMargin;
  @override
  Widget build(BuildContext context) => Container(
    margin: EdgeInsets.only(bottom: bottomMargin),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(23),
      border: Border.all(color: green.withValues(alpha: .07)),
      boxShadow: [
        BoxShadow(
          color: green.withValues(alpha: .025),
          blurRadius: 14,
          offset: const Offset(0, 5),
        ),
      ],
    ),
    child: Material(
      color: Colors.transparent,
      child: CustomPaint(
        painter: landscape ? Landscape() : null,
        child: Padding(padding: padding, child: child),
      ),
    ),
  );
}

Widget heading(String text) => Padding(
  padding: const EdgeInsets.only(bottom: 10, top: 5),
  child: Text(
    text,
    style: const TextStyle(
      fontFamily: kIsWeb ? 'TaijiSans' : 'Songti SC',
      fontSize: 23,
      fontWeight: FontWeight.w700,
      color: green,
    ),
  ),
);
Widget caption(String text) =>
    Text(text, style: const TextStyle(fontSize: 14, color: muted, height: 1.5));
Widget illustratedPrimary(String text, VoidCallback onTap, {Key? key}) =>
    Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: FilledButton(
        key: key,
        onPressed: onTap,
        style: FilledButton.styleFrom(
          minimumSize: const Size(double.infinity, 70),
        ),
        child: Row(
          children: [
            ExcludeSemantics(
              child: Image.asset(
                'assets/art/practitioner.png',
                width: 72,
                height: 60,
                fit: BoxFit.contain,
              ),
            ),
            Expanded(child: Text(text, textAlign: TextAlign.center)),
            const Icon(Icons.play_circle_fill, size: 30),
          ],
        ),
      ),
    );
Widget primary(
  String text,
  VoidCallback? onTap, {
  Key? key,
  IconData icon = Icons.arrow_forward_rounded,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 14),
  child: FilledButton(
    key: key,
    onPressed: onTap,
    style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Flexible(child: Text(text)),
        const SizedBox(width: 12),
        Icon(icon, size: 20),
      ],
    ),
  ),
);
