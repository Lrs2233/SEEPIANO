/// 布局策略（仅竖向布局）：将（时间秒, MIDI 音高）投影到屏幕矩形。
///
/// 竖向 = Synthesia 风格：琴键横向置底，音符自上而下落入命中线。
/// 音高轴支持横向缩放/平移（[WaterfallConfig.zoom] / [WaterfallConfig.scrollKeys]）。
library;

import 'dart:math' as math;
import 'dart:ui';

import 'package:midi_waterfall/core/document/song.dart';

import 'waterfall_config.dart';

abstract class LayoutStrategy {
  const LayoutStrategy();

  /// 键盘占用的屏幕区域。
  Rect keyboardRect(Size size, WaterfallConfig config);

  /// 命中线 y 坐标。
  double hitLine(Size size, WaterfallConfig config);

  /// 音符块矩形（已按屏幕、命中线与横向视野裁剪；不可见返回 null）。
  Rect? noteRect(
    Note note,
    double onSeconds,
    double offSeconds,
    double nowSeconds,
    Size size,
    WaterfallConfig config,
  );
}

/// 竖向布局：命中线固定在中下部，键盘在其下方。
class VerticalLayout extends LayoutStrategy {
  const VerticalLayout();

  @override
  Rect keyboardRect(Size size, WaterfallConfig config) {
    final hitY = hitLine(size, config);
    return Rect.fromLTRB(0, hitY, size.width, size.height);
  }

  @override
  double hitLine(Size size, WaterfallConfig config) =>
      size.height * (1 - config.keyboardFraction);

  @override
  Rect? noteRect(
    Note note,
    double onSeconds,
    double offSeconds,
    double nowSeconds,
    Size size,
    WaterfallConfig config,
  ) {
    // 钢琴布局：白键均分槽位，黑键叠在交界、更窄。
    final span = config.keySpan(note.key, size.width);
    final keyW = span.width;
    final x = span.left;
    final hitY = hitLine(size, config);
    final pps = config.pixelsPerSecond;
    // 时间更早 → y 更大（屏幕下方）。
    final yOn = hitY - (onSeconds - nowSeconds) * pps;
    final yOff = hitY - (offSeconds - nowSeconds) * pps;
    // yOff 在更上方（更小 y），yOn 在更下方（更大 y）。
    final top = math.min(hitY, math.max(0.0, yOff));
    final bottom = math.min(hitY, math.max(0.0, yOn));
    if (bottom <= top) return null;
    // 横向视野裁剪（zoom>1 时只显示一部分键）。
    final left = math.max(0.0, x);
    final right = math.min(size.width, x + keyW);
    if (right <= left) return null;
    return Rect.fromLTRB(left, top, right, bottom);
  }
}
