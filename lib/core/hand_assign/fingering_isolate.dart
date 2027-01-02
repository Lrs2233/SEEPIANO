import 'package:flutter/foundation.dart';

import '../document/song.dart';
import 'hand_assigner.dart';

/// 顶层函数（isolate 入口）：对 Song 副本做全局最优左右手与 Viterbi 指法计算。
/// 返回 `noteId → (handIndex, finger)`，其中 handIndex: 0 = left, 1 = right。
Map<int, (int, int)> _fingeringIsolate(Song song) {
  HandAssigner.assign(song);
  final out = <int, (int, int)>{};
  for (final n in song.notes) {
    final h = n.hand;
    final f = n.finger;
    if (h != null && f != null && f >= 1 && f <= 5) {
      out[n.id] = (h == Hand.left ? 0 : 1, f);
    }
  }
  return out;
}

/// 在后台 isolate 计算全局最优左右手与指法（不阻塞 UI，无音符数量上限）。
Future<Map<int, HandFinger>> computeOptimalFingering(Song song) async {
  final raw = await compute(_fingeringIsolate, song);
  return <int, HandFinger>{
    for (final e in raw.entries)
      e.key: HandFinger(e.value.$1 == 0 ? Hand.left : Hand.right, e.value.$2),
  };
}
