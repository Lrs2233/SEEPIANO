/// 录制时的"逆向瀑布"：电钢琴按下的音从键盘命中线冒出来、向上飘。
///
/// 时间轴是"录制开始后的毫秒"（[elapsedMs] 也是毫秒）。
/// 按住时：块从命中线向上生长；松开后整块继续往上飘走。
/// 支持力度显示：[velocityMode] 1=亮度（力度淡→浓），2=数字（百分比）。
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';

import 'layout_strategy.dart';
import 'waterfall_config.dart';

/// 录制中的一个音符（时间都是"录制开始后的毫秒"）。
class RecordingNote {
  RecordingNote({
    required this.key,
    required this.startMs,
    required this.velocity,
    this.endMs,
  });

  final int key;
  final double startMs;
  double? endMs;
  final int velocity;
}

class RecordingPainter extends CustomPainter {
  RecordingPainter({
    required this.notes,
    required this.elapsedMs,
    required this.config,
    required this.color,
    this.velocityMode = 0,
    this.velocityPercent,
    super.repaint,
  });

  final List<RecordingNote> notes;
  final ValueListenable<double> elapsedMs;
  final WaterfallConfig config;
  final Color color;

  /// 0 = 关，1 = 亮度，2 = 数字。
  final int velocityMode;

  /// 力度 → 归一化百分比（长度 128，索引 = velocity）。录制页按本次录制统计。
  final List<int>? velocityPercent;

  @override
  void paint(Canvas canvas, Size size) {
    final nowSec = elapsedMs.value / 1000.0;
    final hit = const VerticalLayout().hitLine(size, config);
    final pps = config.pixelsPerSecond;
    final line = Paint()
      ..color = const Color(0x88FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final velPct = velocityPercent;
    for (final n in notes) {
      final startSec = n.startMs / 1000.0;
      // 越早按下的音，离命中线越远（向上）
      final top = hit - (nowSec - startSec) * pps;
      final endSec = n.endMs == null ? null : n.endMs! / 1000.0;
      // 按住时贴着命中线生长；松开后整块往上飘
      final bottom = endSec == null ? hit : hit - (nowSec - endSec) * pps;
      if (bottom <= 0 || top > hit + 40) continue; // 已经飘出屏幕了
      final span = config.keySpan(n.key, size.width);
      final rect =
          Rect.fromLTRB(span.left, top, span.left + span.width, bottom);
      if (rect.height <= 0.5 || rect.width <= 0.5) continue;
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(6));
      var pct = -1;
      if (velPct != null && n.velocity >= 0 && n.velocity < 128) {
        pct = velPct[n.velocity];
      }
      var fillColor = color;
      if (velocityMode == 1 && pct >= 0) {
        final t = (pct / 100.0).clamp(0.0, 1.0);
        fillColor = color.withValues(alpha: (color.a * (0.25 + 0.75 * t)));
      }
      canvas.drawRRect(rr, Paint()..color = fillColor);
      canvas.drawRRect(rr, line);
      if (velocityMode == 2 &&
          pct >= 0 &&
          rect.width > 22 &&
          rect.height > 16) {
        final tp = TextPainter(
          text: TextSpan(
            text: '$pct%',
            style: TextStyle(
              color: const Color(0xF2FFFFFF),
              fontSize: rect.width >= 44 ? 11 : 9,
              fontWeight: FontWeight.w600,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final bx = rect.left + (rect.width - tp.width) / 2;
        // 标签画在块自身可见部分内（块飘出屏幕时就不画了）
        final visTop = rect.top < 0 ? 0.0 : rect.top;
        final visBottom = rect.bottom > hit ? hit : rect.bottom;
        if (visBottom - visTop >= tp.height + 2) {
          final by = (visTop + visBottom - tp.height) / 2;
          tp.paint(canvas, Offset(bx, by));
        }
        tp.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(covariant RecordingPainter oldDelegate) =>
      oldDelegate.notes != notes ||
      oldDelegate.elapsedMs != elapsedMs ||
      oldDelegate.config != config ||
      oldDelegate.color != color ||
      oldDelegate.velocityMode != velocityMode ||
      oldDelegate.velocityPercent != velocityPercent;
}
