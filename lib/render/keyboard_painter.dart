/// 钢琴键盘绘制（被 WaterfallPainter 复用；竖向布局：横向键盘在底部）。
///
/// 正确的钢琴布局：**先画均分整宽的白键（52 个，连续平铺），再在白键交界处叠加黑键**
/// （宽 0.62 白键、上方 60% 高）。轻微圆角。支持横向缩放/平移。
/// 按下的琴键颜色 = 该音符的颜色（由调用方按 appearance 计算）。
library;

import 'dart:math' as math;
import 'dart:ui';

import 'layout_strategy.dart';
import 'waterfall_config.dart';

/// 绘制键盘：[pressedColors] 为当前按下的 MIDI 音高 → 高亮色。
/// [outlineKeys]：练习等待时「该按的正确琴键」——只画白色框选（不填色）。
void paintKeyboard(
  Canvas canvas,
  Size size,
  WaterfallConfig config,
  Map<int, Color> pressedColors, {
  Set<int>? outlineKeys,
}) {
  const strategy = VerticalLayout();
  final rect = strategy.keyboardRect(size, config);
  if (config.whiteKeyCount <= 0) return;

  final whitePaint = Paint()..color = const Color(0xFFF5F3EF);
  final whiteBorder = Paint()
    ..color = const Color(0xFF9E9E9E)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1;
  final blackPaint = Paint()..color = const Color(0xFF2B2B2B);

  final whiteW = config.whiteKeyWidth(size.width);
  final radius = Radius.circular(math.min(whiteW * 0.12, 4.0));

  canvas.save();
  canvas.clipRect(rect);

  // 1) 白键：均分整宽、连续平铺
  for (var key = config.firstKey; key <= config.lastKey; key++) {
    if (config.isBlackKey(key)) continue;
    final s = config.keySpan(key, size.width);
    if (s.left + s.width <= 0 || s.left >= size.width) continue;
    final r = Rect.fromLTWH(s.left, rect.top, s.width, rect.height);
    final rr = RRect.fromRectAndRadius(r, radius);
    final pressed = pressedColors[key];
    canvas.drawRRect(
        rr, pressed != null ? (Paint()..color = pressed) : whitePaint);
    canvas.drawRRect(rr, whiteBorder);
    if (outlineKeys != null && outlineKeys.contains(key)) {
      _paintKeyOutline(canvas, rr);
    }
  }

  // 2) 黑键：叠加在白键交界处，上方 60% 高
  final blackDepth = rect.height * 0.6;
  for (var key = config.firstKey; key <= config.lastKey; key++) {
    if (!config.isBlackKey(key)) continue;
    final s = config.keySpan(key, size.width);
    if (s.left + s.width <= 0 || s.left >= size.width) continue;
    final r = Rect.fromLTWH(s.left, rect.top, s.width, blackDepth);
    final rr = RRect.fromRectAndRadius(r, radius);
    final pressed = pressedColors[key];
    canvas.drawRRect(
        rr, pressed != null ? (Paint()..color = pressed) : blackPaint);
    if (outlineKeys != null && outlineKeys.contains(key)) {
      _paintKeyOutline(canvas, rr);
    }
  }

  canvas.restore();
}

/// 练习等待时的「正确琴键」提示：白色描边框（外面再垫一圈深色描边，白键上也看得清）。
void _paintKeyOutline(Canvas canvas, RRect rr) {
  final inset = rr.deflate(1.8);
  canvas.drawRRect(
    inset,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.2
      ..color = const Color(0xAA000000),
  );
  canvas.drawRRect(
    inset,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..color = const Color(0xFFFFFFFF),
  );
}
