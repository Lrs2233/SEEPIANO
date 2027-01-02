/// 瀑布流主画布（竖向布局）：背景、网格、键盘、音符块、命中线一次绘制。
///
/// 每帧由 [repaint]（播放时钟）驱动重绘，不重建 Widget 树。
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:midi_waterfall/core/document/song.dart';

import 'appearance.dart';
import 'keyboard_painter.dart';
import 'layout_strategy.dart';
import 'note_window.dart';
import 'waterfall_config.dart';

const List<Color> _trackColors = <Color>[
  Color(0xFF42A5F5),
  Color(0xFF66BB6A),
  Color(0xFFFFA726),
  Color(0xFFAB47BC),
  Color(0xFFEF5350),
  Color(0xFF26C6DA),
];

const Color _bgColor = Color(0xFF10141C);

class WaterfallPainter extends CustomPainter {
  WaterfallPainter({
    required this.song,
    required this.config,
    required Listenable repaint,
    required this.positionProvider,
    this.showFingering = false,
    this.velocityMode = 0,
    this.fingerBadgeColor = const Color(0xFF6750A4),
    this.fingerTextColor = const Color(0xFFFFFFFF),
    this.selectedNoteId,
    this.liftedNoteId,
    this.multiSelectedIds,
    this.inputPressedKeys,
    this.practiceHintKeys,
    this.fxNoteId,
    this.fxFromColor,
    this.fxProgress = 1.0,
    this.fxDelete = false,
    this.editMode = false,
    this.showResizeHandle = false,
    this.appearance = const AppearanceConfig(),
    this.fillImage,
    this.degraded = false,
    this.backgroundColor = _bgColor,
    this.defaultNoteColors = _trackColors,
    this.gridColor = const Color(0x14FFFFFF),
    this.barColor = const Color(0x33FFFFFF),
    this.hitLineColor = const Color(0x88FFFFFF),
  }) : super(repaint: repaint);

  final Song song;
  final WaterfallConfig config;
  final bool showFingering;

  /// 力度显示模式：0 = 关，1 = 亮度，2 = 数字（归一化百分比）。
  final int velocityMode;
  final Color fingerBadgeColor;
  final Color fingerTextColor;

  /// 编辑模式下当前选中的音符（描边显示）。
  final int? selectedNoteId;

  /// 长按悬浮拖动中的音符（抬升阴影 + 描边）。
  final int? liftedNoteId;

  /// 框选多选的音符 id 集合（桌面编辑模式批量编辑）。
  final Set<int>? multiSelectedIds;

  /// 电钢琴正在按下的键（外部 MIDI 输入）——键盘高亮用。
  final Set<int>? inputPressedKeys;

  /// 练习模式等待按键时，「这组和弦该按哪些键」的提示高亮（整组 expected 的键）。
  final Set<int>? practiceHintKeys;

  /// 编辑过渡效果：染色（fxFromColor → 当前色，fxProgress 0..1）/ 删除（缩小）
  final int? fxNoteId;
  final Color? fxFromColor;
  final double fxProgress;
  final bool fxDelete;

  /// 编辑模式：在音符上边缘画"改时值"拖拽把手。
  final bool editMode;

  /// 桌面端编辑模式：在音符上边缘画拖拽把手（拖它改时值）。安卓不显示。
  final bool showResizeHandle;
  final AppearanceConfig appearance;
  final ui.Image? fillImage;

  /// 性能不足触发自动降级时：跳过光晕等特效。
  final bool degraded;
  final Color backgroundColor;
  final List<Color> defaultNoteColors;
  final Color gridColor;
  final Color barColor;
  final Color hitLineColor;

  /// 读取当前播放头（秒）。由 repaint 驱动，每帧只读一次。
  final double Function() positionProvider;

  @override
  void paint(Canvas canvas, Size size) {
    final now = positionProvider();
    const LayoutStrategy strategy = VerticalLayout();
    final tempo = song.tempoMap;
    final nowTick = tempo.secondsToTick(now);

    canvas.drawRect(Offset.zero & size, Paint()..color = backgroundColor);

    _paintGrid(canvas, size, strategy, now);

    // 可见窗口（按 tickOff 二分，不再每帧扫全表）——高亮/涟漪/指法都复用它
    final futureTicks =
        tempo.secondsToTick(now + _futureWindowSeconds(size)) - nowTick;
    final visible = visibleNotes(song, nowTick, futureTicks);

    // 键盘 + 当前按键高亮（高亮色 = 该音符的颜色）
    final pressedColors = <int, Color>{};
    final hint = practiceHintKeys;
    if (hint != null) {
      // 练习等待按键：正确琴键只画白色框选（不填色，不再用音符色）。
      // 用户在电钢上按下的键：按对（属于 hint）→ 音符色高亮；按错 → 灰色高亮。
      final ext = inputPressedKeys;
      if (ext != null) {
        for (final k in ext) {
          pressedColors[k] = hint.contains(k)
              ? (defaultNoteColors.isNotEmpty
                  ? defaultNoteColors[0]
                  : const Color(0xFF6750A4))
              : const Color(0xFF8D8D8D);
        }
      }
      paintKeyboard(canvas, size, config, pressedColors, outlineKeys: hint);
    } else {
      for (final n in visible) {
        if (n.tickOn <= nowTick && nowTick < song.soundingEndTick(n)) {
          pressedColors[n.key] = _noteColor(n);
        }
      }
      final ext = inputPressedKeys;
      if (ext != null) {
        for (final k in ext) {
          pressedColors[k] = defaultNoteColors.isNotEmpty
              ? defaultNoteColors[0]
              : const Color(0xFF6750A4);
        }
      }
      paintKeyboard(canvas, size, config, pressedColors);
    }

    // 指法：开启后在琴键位置实时显示正在弹奏音符的手指序号（取代虚拟双手渲染）
    if (showFingering) {
      _paintFingerNumbers(canvas, size, strategy, nowTick, visible);
    }

    // 音符块
    final fill = Paint();
    for (final n in visible) {
      var rect = strategy.noteRect(
        n,
        tempo.tickToSeconds(n.tickOn),
        tempo.tickToSeconds(n.tickOff),
        now,
        size,
        config,
      );
      if (rect == null) continue;
      if (fxDelete && fxNoteId == n.id) {
        final t = fxProgress.clamp(0.0, 1.0);
        final sc = (1 - t * 0.92).clamp(0.05, 1.0);
        final w = rect.width * sc;
        final h = rect.height * sc < 2.0 ? 2.0 : rect.height * sc;
        rect = Rect.fromCenter(center: rect.center, width: w, height: h);
      }
      var color = _noteColor(n);
      if (fxNoteId == n.id && fxFromColor != null && !fxDelete) {
        color = Color.lerp(fxFromColor, color, fxProgress.clamp(0.0, 1.0))!;
      }
      if (velocityMode == 1) {
        color =
            _velocityBrightnessColor(color, song.velocityPercent(n) / 100.0);
      }
      // 一丢丢圆角（比原来的 3 更圆润些，但不至于变成胶囊）
      final rr = RRect.fromRectAndRadius(rect, const Radius.circular(6));

      if (liftedNoteId == n.id) {
        // 悬浮拖动：阴影 + 放大描边
        canvas.drawRRect(
          rr.shift(const Offset(0, 5)),
          Paint()
            ..color = const Color(0x70000000)
            ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 9),
        );
        canvas.drawRRect(
          rr.inflate(2.5),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = const Color(0xFFFFFFFF),
        );
      }
      if (appearance.glow && !degraded) {
        final g = appearance.glowStrength.clamp(0.5, 3.0);
        canvas.drawRRect(
          rr,
          Paint()
            ..color = color.withValues(alpha: (0.5 * g).clamp(0.0, 1.0))
            ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, 7 * g),
        );
      }
      final img = fillImage;
      if (appearance.imagePath.isNotEmpty && img != null) {
        canvas.save();
        canvas.clipRRect(rr);
        canvas.drawImageRect(
          img,
          Offset.zero & Size(img.width.toDouble(), img.height.toDouble()),
          rect,
          Paint()
            ..filterQuality = ui.FilterQuality.low
            ..color = Color.fromRGBO(255, 255, 255, appearance.imageOpacity),
        );
        canvas.restore();
      } else {
        fill.color = color;
        canvas.drawRRect(rr, fill);
      }
      final boxSelected = multiSelectedIds?.contains(n.id) ?? false;
      if (selectedNoteId == n.id || boxSelected) {
        canvas.drawRRect(
          rr,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = const Color(0xFFFFFFFF),
        );
      }
      if (showResizeHandle) {
        // 桌面端：上边缘拖拽把手（拖动它调整音符时值）
        final hh = math.min(3.0, rect.height * 0.3);
        final hw = math.min(rect.width * 0.6, 18.0);
        final hrect =
            Rect.fromLTWH(rect.center.dx - hw / 2, rect.top + 1.5, hw, hh);
        canvas.drawRRect(
          RRect.fromRectAndRadius(hrect, const Radius.circular(2)),
          Paint()..color = const Color(0xCCFFFFFF),
        );
      }
      if (velocityMode == 2 && !(fxDelete && fxNoteId == n.id)) {
        _paintVelocityLabel(canvas, rect, color, n);
      }
    }

    // 命中线
    // 击键涟漪：半透明、快速消失的圆（颜色随音符配色）
    _paintKeyHitRipples(canvas, size, strategy, nowTick, now, visible);

    // 命中线
    final hit = strategy.hitLine(size, config);
    canvas.drawLine(
      Offset(0, hit),
      Offset(size.width, hit),
      Paint()
        ..color = hitLineColor
        ..strokeWidth = 1.5,
    );
  }

  double _futureWindowSeconds(Size size) =>
      size.height * (1 - config.keyboardFraction) / config.pixelsPerSecond;

  /// 力度显示·亮度模式：力度越大颜色越浓/越实，越小越淡。
  /// 有纯色背景时向背景色 lerp；背景是图片/透明时用透明度表达。
  Color _velocityBrightnessColor(Color c, double t) {
    final bg = backgroundColor;
    if (bg.a > 0.01) {
      return Color.lerp(bg, c, 0.30 + 0.70 * t)!;
    }
    return c.withValues(alpha: c.a * (0.30 + 0.70 * t));
  }

  /// 力度标签的 TextPainter 缓存（按 "标签|文字深浅" 复用，避免每帧重新 layout）。
  static final Map<String, TextPainter> _velocityLabelCache =
      <String, TextPainter>{};

  /// 力度显示模式：在音符块里（靠近前缘/底部）画归一化力度百分比，
  /// 宽度不够时整体缩放裁进音符块内；实在太小就跳过。
  void _paintVelocityLabel(Canvas canvas, Rect rect, Color noteColor, Note n) {
    final label = '${song.velocityPercent(n)}%';
    final darkText = noteColor.computeLuminance() > 0.45;
    final tp = _velocityLabelCache.putIfAbsent(
      '$label|$darkText',
      () => TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            color: darkText ? const Color(0xDD000000) : const Color(0xF2FFFFFF),
            fontSize: 13,
            fontWeight: FontWeight.w800,
            height: 1.0,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
        maxLines: 1,
      )..layout(),
    );
    final maxW = rect.width - 4;
    final maxH = rect.height - 8;
    if (maxW <= 2 || maxH <= 2) return;
    var scale = 1.0;
    if (tp.width > maxW) scale = maxW / tp.width;
    if (tp.height * scale > maxH) scale = maxH / tp.height;
    if (scale < 0.30) return; // 太小看不清，宁可不画
    final cx = rect.center.dx;
    final cy = rect.bottom - 5 - (tp.height * scale) / 2; // 靠近音符前缘
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(rect, const Radius.circular(6)));
    canvas.translate(cx, cy);
    canvas.scale(scale);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  Color _noteColor(Note n) {
    final colorInt = appearance.colorFor(n);
    return colorInt != null
        ? Color(colorInt)
        : defaultNoteColors[n.track % defaultNoteColors.length];
  }

  /// 击键涟漪：音符起音瞬间在琴键上画一个半透明、快速淡出的圆；
  /// 大小随配色键宽、颜色随该音符的外观色（主题配色）。
  void _paintKeyHitRipples(Canvas canvas, Size size, LayoutStrategy strategy,
      int nowTick, double now, List<Note> visible) {
    final tempo = song.tempoMap;
    final hit = strategy.hitLine(size, config);
    final avgKeyW = config.keyWidth(size.width);
    const duration = 0.32; // 秒
    for (final n in visible) {
      if (n.tickOn > nowTick) continue;
      final elapsed = now - tempo.tickToSeconds(n.tickOn);
      if (elapsed < 0 || elapsed > duration) continue;
      final p = (elapsed / duration).clamp(0.0, 1.0);
      final cx = config.keyCenterX(n.key, size.width);
      if (cx < -avgKeyW || cx > size.width + avgKeyW) continue;
      final col = _noteColor(n);
      final radius = avgKeyW * (0.75 + 1.6 * p);
      final alpha = (1 - p) * (1 - p) * 0.55;
      canvas.drawCircle(
        Offset(cx, hit + avgKeyW * 0.45),
        radius,
        Paint()..color = col.withValues(alpha: alpha),
      );
    }
  }

  /// 指法：在当前发声音符的琴键位置绘制手指序号徽章（1=拇指 … 5=小指）。
  void _paintFingerNumbers(Canvas canvas, Size size, LayoutStrategy strategy,
      int nowTick, List<Note> visible) {
    final kb = strategy.keyboardRect(size, config);
    final keyW = config.keyWidth(size.width);
    final radius = (keyW * 0.8).clamp(8.0, 15.0);
    final fontSize = (keyW * 1.05).clamp(10.0, 18.0);
    final cy = kb.top + kb.height * 0.46;
    final bg = Paint()..color = fingerBadgeColor;
    final ring = Paint()
      ..color = fingerTextColor.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final n in visible) {
      final f = n.finger;
      if (f == null || f < 1 || f > 5) continue;
      if (n.tickOn > nowTick || nowTick >= n.tickOff) continue;
      final cx = config.keyCenterX(n.key, size.width);
      if (cx < -keyW || cx > size.width + keyW) continue;
      final c = Offset(cx, cy);
      canvas.drawCircle(c, radius, bg);
      canvas.drawCircle(c, radius, ring);
      final tp = TextPainter(
        text: TextSpan(
          text: '$f',
          style: TextStyle(
            color: fingerTextColor,
            fontSize: fontSize,
            fontWeight: FontWeight.w800,
            height: 1.0,
          ),
        ),
        textDirection: ui.TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(cx - tp.width / 2, cy - tp.height / 2));
    }
  }

  void _paintGrid(
      Canvas canvas, Size size, LayoutStrategy strategy, double now) {
    final tempo = song.tempoMap;
    final nowTick = tempo.secondsToTick(now);
    final endTick = tempo.secondsToTick(now + _futureWindowSeconds(size));
    final firstBar = tempo.barAtTick(nowTick);
    final lastBar = tempo.barAtTick(endTick);
    if (lastBar - firstBar > 500) return; // 极端防抖：可见窗口过大时跳过网格

    final beatPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;
    final barPaint = Paint()
      ..color = barColor
      ..strokeWidth = 1;
    final hit = strategy.hitLine(size, config);
    final pps = config.pixelsPerSecond;

    for (var bar = firstBar; bar <= lastBar; bar++) {
      final barTick = tempo.barStartTick(bar);
      final ts = tempo.timeSigAt(barTick);
      final beatTicks = (ts.beatLengthInQuarters * tempo.ppq).round();
      for (var b = 0; b < ts.numerator; b++) {
        final tick = barTick + b * beatTicks;
        if (tick < nowTick || tick > endTick) continue;
        final offset = (tempo.tickToSeconds(tick) - now) * pps;
        canvas.drawLine(
          Offset(offset, 0),
          Offset(offset, hit),
          b == 0 ? barPaint : beatPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant WaterfallPainter oldDelegate) =>
      oldDelegate.song != song ||
      oldDelegate.config != config ||
      oldDelegate.showFingering != showFingering ||
      oldDelegate.velocityMode != velocityMode ||
      oldDelegate.fingerBadgeColor != fingerBadgeColor ||
      oldDelegate.fingerTextColor != fingerTextColor ||
      oldDelegate.selectedNoteId != selectedNoteId ||
      oldDelegate.liftedNoteId != liftedNoteId ||
      oldDelegate.fxNoteId != fxNoteId ||
      oldDelegate.fxProgress != fxProgress ||
      oldDelegate.fxDelete != fxDelete ||
      oldDelegate.fxFromColor != fxFromColor ||
      oldDelegate.editMode != editMode ||
      !setEquals(oldDelegate.multiSelectedIds, multiSelectedIds) ||
      !setEquals(oldDelegate.inputPressedKeys, inputPressedKeys) ||
      !setEquals(oldDelegate.practiceHintKeys, practiceHintKeys) ||
      oldDelegate.showResizeHandle != showResizeHandle ||
      oldDelegate.appearance != appearance ||
      oldDelegate.fillImage != fillImage ||
      oldDelegate.degraded != degraded ||
      oldDelegate.backgroundColor != backgroundColor ||
      oldDelegate.hitLineColor != hitLineColor ||
      oldDelegate.gridColor != gridColor ||
      oldDelegate.barColor != barColor;
}
