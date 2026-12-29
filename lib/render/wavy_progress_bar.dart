import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Material 3 Expressive 风格波浪进度条：已播放部分为流动的正弦波浪线，
/// 未播放部分为平直轨道；可点击 / 拖动 seek。
///
/// [progress] 0..1；[phase] 为波形相位（弧度），由播放时钟驱动（暂停时静止）。
class WavyProgressBar extends StatefulWidget {
  const WavyProgressBar({
    super.key,
    required this.progress,
    required this.phase,
    required this.onSeek,
    this.onSeekStart,
    this.onSeekEnd,
    this.height = 40,
    this.bubbleText,
  });

  final double progress;
  final double phase;
  final ValueChanged<double> onSeek;

  /// 开始拖动 / 结束拖动（用于拖动时静音、结束后恢复）。
  final VoidCallback? onSeekStart;
  final VoidCallback? onSeekEnd;

  final double height;

  /// 拖动时气泡里显示的文字（例如 "1:05"）。
  final String? bubbleText;

  @override
  State<WavyProgressBar> createState() => _WavyProgressBarState();
}

class _WavyProgressBarState extends State<WavyProgressBar> {
  bool _dragging = false;
  double _dragValue = 0;

  static const double _padX = 14;

  double _toFraction(double localX, double width) {
    final usable = width - _padX * 2;
    if (usable <= 0) return 0;
    return ((localX - _padX) / usable).clamp(0.0, 1.0);
  }

  void _seekTo(double localX, double width) {
    final f = _toFraction(localX, width);
    setState(() => _dragValue = f);
    widget.onSeek(f);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final value = _dragging ? _dragValue : widget.progress.clamp(0.0, 1.0);
        return Semantics(
          slider: true,
          label: '播放进度',
          value: '${(value * 100).round()}%',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => _seekTo(d.localPosition.dx, width),
            onHorizontalDragStart: (d) {
              widget.onSeekStart?.call();
              setState(() => _dragging = true);
              _seekTo(d.localPosition.dx, width);
            },
            onHorizontalDragUpdate: (d) => _seekTo(d.localPosition.dx, width),
            onHorizontalDragEnd: (_) {
              setState(() => _dragging = false);
              widget.onSeekEnd?.call();
            },
            onHorizontalDragCancel: () {
              setState(() => _dragging = false);
              widget.onSeekEnd?.call();
            },
            child: SizedBox(
              height: widget.height,
              child: CustomPaint(
                painter: WavyProgressPainter(
                  progress: value,
                  phase: widget.phase,
                  activeColor: scheme.primary,
                  trackColor: scheme.surfaceContainerHighest,
                  thumbColor: scheme.primary,
                  surfaceColor: scheme.surface,
                  bubbleColor: scheme.inverseSurface,
                  onBubbleColor: scheme.onInverseSurface,
                  dragging: _dragging,
                  bubbleText: _dragging ? widget.bubbleText : null,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class WavyProgressPainter extends CustomPainter {
  WavyProgressPainter({
    required this.progress,
    required this.phase,
    required this.activeColor,
    required this.trackColor,
    required this.thumbColor,
    required this.surfaceColor,
    required this.bubbleColor,
    required this.onBubbleColor,
    required this.dragging,
    this.bubbleText,
  });

  final double progress;
  final double phase;
  final Color activeColor;
  final Color trackColor;
  final Color thumbColor;
  final Color surfaceColor;
  final Color bubbleColor;
  final Color onBubbleColor;
  final bool dragging;
  final String? bubbleText;

  static const double padX = 14;
  static const double amplitude = 4.5;
  static const double wavelength = 28;

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2 + (dragging ? 4 : 0);
    const startX = padX;
    final endX = size.width - padX;
    final usable = endX - startX;
    final activeW = usable * progress.clamp(0.0, 1.0);
    final endActiveX = startX + activeW;

    // 未播放：平直细轨道
    canvas.drawLine(
      Offset(startX, cy),
      Offset(endX, cy),
      Paint()
        ..color = trackColor
        ..strokeWidth = 4
        ..strokeCap = StrokeCap.round,
    );

    // 已播放：流动的正弦波浪线
    if (activeW > 1) {
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(0, 0, endActiveX + 1, size.height));
      final path = Path();
      const k = 2 * math.pi / wavelength;
      var first = true;
      for (double x = startX; x <= endActiveX + 0.5; x += 1.5) {
        final y = cy + amplitude * math.sin(k * (x - startX) + phase);
        if (first) {
          path.moveTo(x, y);
          first = false;
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..color = activeColor
          ..strokeWidth = 5
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..style = PaintingStyle.stroke,
      );
      canvas.restore();
    }

    // 拖动时的数值气泡
    final text = bubbleText;
    if (dragging && text != null && text.isNotEmpty) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            color: onBubbleColor,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final bw = tp.width + 20;
      final bh = tp.height + 8;
      var bx = endActiveX - bw / 2;
      bx = bx.clamp(0.0, math.max(0.0, size.width - bw));
      final rr = RRect.fromRectAndRadius(
        Rect.fromLTWH(bx, 0, bw, bh),
        const Radius.circular(9),
      );
      canvas.drawRRect(rr, Paint()..color = bubbleColor);
      tp.paint(canvas, Offset(bx + 10, 4));
    }

    // 拇指（M3 小圆点）
    final r = dragging ? 8.0 : 6.0;
    canvas.drawCircle(
      Offset(endActiveX, cy),
      r + 2.5,
      Paint()..color = surfaceColor,
    );
    canvas.drawCircle(
      Offset(endActiveX, cy),
      r,
      Paint()..color = thumbColor,
    );
  }

  @override
  bool shouldRepaint(covariant WavyProgressPainter old) =>
      old.progress != progress ||
      old.phase != phase ||
      old.dragging != dragging ||
      old.bubbleText != bubbleText ||
      old.activeColor != activeColor ||
      old.trackColor != trackColor;
}
