import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 首页背景：Google 风扁平几何图形（圆环、实心圆、半圆、四分之一圆、胶囊条、
/// 三角、十字、点阵、波浪线…），低透明度 Google 四色。
class GoogleShapesBackground extends StatelessWidget {
  const GoogleShapesBackground({super.key});

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IgnorePointer(
      child: CustomPaint(
        painter: GoogleShapesPainter(dark: dark),
        child: const SizedBox.expand(),
      ),
    );
  }
}

class GoogleShapesPainter extends CustomPainter {
  GoogleShapesPainter({this.dark = false});

  final bool dark;

  static const Color blue = Color(0xFF4285F4);
  static const Color red = Color(0xFFEA4335);
  static const Color yellow = Color(0xFFFBBC05);
  static const Color green = Color(0xFF34A853);

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final m = math.min(w, h);
    final a = dark ? 0.17 : 0.15;

    Paint fill(Color c, [double k = 1]) =>
        Paint()..color = c.withValues(alpha: (a * k).clamp(0.0, 1.0));
    Paint stroke(Color c, double width, [double k = 1]) => Paint()
      ..color = c.withValues(alpha: (a * k).clamp(0.0, 1.0))
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..strokeCap = StrokeCap.round;

    // 左上：蓝色圆环
    canvas.drawCircle(
        Offset(w * 0.10, h * 0.14), m * 0.11, stroke(blue, m * 0.045));
    // 右上：红色实心圆
    canvas.drawCircle(Offset(w * 0.88, h * 0.10), m * 0.085, fill(red));
    // 右侧中部：黄色半圆（朝左）
    final r = m * 0.13;
    canvas.drawArc(
        Rect.fromCircle(center: Offset(w * 0.97, h * 0.40), radius: r),
        math.pi * 0.5,
        math.pi,
        true,
        fill(yellow));
    // 左侧中部：绿色四分之一圆
    final r2 = m * 0.15;
    canvas.drawArc(
        Rect.fromCircle(center: Offset(w * 0.03, h * 0.47), radius: r2),
        0,
        math.pi / 2,
        true,
        fill(green));
    // 右下：蓝色胶囊条
    final bar = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.78, h * 0.80, m * 0.22, m * 0.055),
      Radius.circular(m * 0.03),
    );
    canvas.drawRRect(bar, fill(blue));
    // 左下：红色三角形
    final tri = Path()
      ..moveTo(w * 0.08, h * 0.75)
      ..lineTo(w * 0.15, h * 0.63)
      ..lineTo(w * 0.22, h * 0.75)
      ..close();
    canvas.drawPath(tri, fill(red, 0.9));
    // 中上：绿色十字
    final cx = w * 0.55;
    final cy = h * 0.10;
    final arm = m * 0.045;
    final thick = m * 0.028;
    canvas.drawRect(
        Rect.fromCenter(center: Offset(cx, cy), width: arm * 2, height: thick),
        fill(green));
    canvas.drawRect(
        Rect.fromCenter(center: Offset(cx, cy), width: thick, height: arm * 2),
        fill(green));
    // 中下：黄色圆环
    canvas.drawCircle(
        Offset(w * 0.50, h * 0.90), m * 0.05, stroke(yellow, m * 0.03));
    // 右侧：蓝色小圆点阵 3x3
    for (var i = 0; i < 3; i++) {
      for (var j = 0; j < 3; j++) {
        canvas.drawCircle(
          Offset(w * 0.70 + i * m * 0.035, h * 0.28 + j * m * 0.035),
          m * 0.012,
          fill(blue, 0.9),
        );
      }
    }
    // 左侧：红色波浪线
    final wave = Path()..moveTo(w * 0.02, h * 0.60);
    for (var i = 0; i < 6; i++) {
      final x0 = w * 0.02 + i * m * 0.06;
      wave.quadraticBezierTo(
          x0 + m * 0.03, h * 0.60 - m * 0.035, x0 + m * 0.06, h * 0.60);
    }
    canvas.drawPath(wave, stroke(red, m * 0.02, 0.9));
  }

  @override
  bool shouldRepaint(covariant GoogleShapesPainter oldDelegate) =>
      oldDelegate.dark != dark;
}
