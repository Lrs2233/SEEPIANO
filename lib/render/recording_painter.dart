/// 录制时的"逆向瀑布"：电钢琴按下的音从键盘命中线冒出来、向上飘。
///
/// 时间轴是"录制开始后的毫秒"（[elapsedMs] 也是毫秒）。
/// 按住时：块从命中线向上生长；松开后整块继续向上飘走。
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
    super.repaint,
  });

  final List<RecordingNote> notes;
  final ValueListenable<double> elapsedMs;
  final WaterfallConfig config;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final nowSec = elapsedMs.value / 1000.0;
    final hit = const VerticalLayout().hitLine(size, config);
    final pps = config.pixelsPerSecond;
    final fill = Paint()..color = color;
    final line = Paint()
      ..color = const Color(0x88FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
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
      canvas.drawRRect(rr, fill);
      canvas.drawRRect(rr, line);
    }
  }

  @override
  bool shouldRepaint(covariant RecordingPainter oldDelegate) =>
      oldDelegate.notes != notes ||
      oldDelegate.elapsedMs != elapsedMs ||
      oldDelegate.config != config ||
      oldDelegate.color != color;
}
