import 'dart:ui';

import '../core/document/song.dart';
import 'layout_strategy.dart';
import 'note_window.dart';
import 'waterfall_config.dart';

/// 在瀑布流上做点击命中检测：返回包含该点的最上层音符（没有则 null）。
Note? hitTestNote(
  Song song,
  WaterfallConfig config,
  Size size,
  double nowSeconds,
  Offset point,
) {
  const LayoutStrategy strategy = VerticalLayout();
  final tempo = song.tempoMap;
  final nowTick = tempo.secondsToTick(nowSeconds);
  final windowSeconds =
      size.height * (1 - config.keyboardFraction) / config.pixelsPerSecond;
  final futureTicks = tempo.secondsToTick(nowSeconds + windowSeconds) - nowTick;
  final visible = visibleNotes(song, nowTick, futureTicks);
  for (final n in visible.reversed) {
    final rect = strategy.noteRect(
      n,
      tempo.tickToSeconds(n.tickOn),
      tempo.tickToSeconds(n.tickOff),
      nowSeconds,
      size,
      config,
    );
    if (rect != null && rect.inflate(2).contains(point)) return n;
  }
  return null;
}
