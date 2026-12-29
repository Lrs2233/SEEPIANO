import 'package:flutter/foundation.dart';

import '../document/song.dart';
import 'pianoplayer_adapter.dart';

/// 顶层函数（isolate 入口）：对 Song 副本做 pianoplayer 指法优化，返回 noteId → finger。
Map<int, int> _fingeringIsolate(Song song) {
  applyPianoplayerFingering(song);
  final out = <int, int>{};
  for (final n in song.notes) {
    final f = n.finger;
    if (f != null && f >= 1 && f <= 5) out[n.id] = f;
  }
  return out;
}

/// 在后台 isolate 计算 pianoplayer 指法（不阻塞 UI）。返回 noteId → finger。
Future<Map<int, int>> computePianoplayerFingering(Song song) {
  return compute(_fingeringIsolate, song);
}
