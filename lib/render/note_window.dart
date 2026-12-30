/// 可见/发声音符窗口查询（纯 Dart，供渲染与键盘高亮使用）。
library;

import 'package:midi_waterfall/core/document/song.dart';

/// 当前发声（tickOn <= nowTick < tickOff）的音符。
List<Note> activeNotesAt(Song song, int nowTick) {
  final result = <Note>[];
  for (final n in song.notes) {
    if (n.tickOn <= nowTick && song.soundingEndTick(n) > nowTick) result.add(n);
  }
  return result;
}

/// 当前发声的琴键集合。
Set<int> activeKeysAt(Song song, int nowTick) {
  final keys = <int>{};
  for (final n in song.notes) {
    if (n.tickOn <= nowTick && song.soundingEndTick(n) > nowTick) {
      keys.add(n.key);
    }
  }
  return keys;
}

/// 可见窗口内的音符：起音不超过 [nowTick + futureTicks]，且尚未结束。
/// 返回按 tickOn 升序（song.notes 已有序）。O(n)，M8 视性能需要优化为二分+前缀最值。
List<Note> visibleNotes(Song song, int nowTick, int futureTicks) {
  final notes = song.notes;
  final order = song.tickOffOrder;
  // 二分：跳过所有 tickOff <= nowTick 的音符（按 tickOff 升序索引表）
  var lo = 0;
  var hi = order.length;
  while (lo < hi) {
    final mid = (lo + hi) >> 1;
    if (notes[order[mid]].tickOff <= nowTick) {
      lo = mid + 1;
    } else {
      hi = mid;
    }
  }
  final limit = nowTick + futureTicks;
  final result = <Note>[];
  for (var k = lo; k < order.length; k++) {
    final n = notes[order[k]];
    if (n.tickOn > limit) continue;
    result.add(n);
  }
  result.sort((a, b) {
    final c = a.tickOn.compareTo(b.tickOn);
    return c != 0 ? c : a.id.compareTo(b.id);
  });
  return result;
}
