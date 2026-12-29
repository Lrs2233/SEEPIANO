/// 左右手/手指自动分配（纯 Dart，确定性启发式算法）。
///
/// 用途：为虚拟双手动画生成初始手/指分配；用户可在"虚拟双手调整"模式
/// 中逐音符修正（见 AssignHandFingerCommand）。算法为确定性实现，供单元测试。
library;

import 'dart:math';

import '../document/song.dart';

/// 单音符的手/指分配结果。
class HandFinger {
  const HandFinger(this.hand, this.finger);

  final Hand hand;
  final int finger;
}

/// 自动分配结果。
class HandAssignResult {
  const HandAssignResult(this.splitKey, this.assignment);

  /// 选定的分裂点（低于此音高为左手）。
  final int splitKey;

  /// noteId → (手, 手指)。
  final Map<int, HandFinger> assignment;
}

/// 启发式自动分配器。
class HandAssigner {
  /// 右手 1–5 指"本位"音：C4 D4 E4 F4 G4。
  static const List<int> _homeRight = <int>[0, 60, 62, 64, 65, 67];

  /// 左手 1–5 指"本位"音：G3 F3 E3 D3 C3（拇指最高，小指最低）。
  static const List<int> _homeLeft = <int>[0, 55, 53, 52, 50, 48];

  /// 选择分裂点：在音符音域内枚举候选，得分 = 左右时值不平衡度 + 0.5 × 跨越和弦数。
  static int chooseSplitKey(List<Note> notes, {int fallback = 60}) {
    if (notes.isEmpty) return fallback;
    var minKey = 127;
    var maxKey = 0;
    var totalDur = 0.0;
    for (final n in notes) {
      minKey = min(minKey, n.key);
      maxKey = max(maxKey, n.key);
      totalDur += n.durationTicks;
    }
    if (maxKey - minKey < 12) return fallback;

    // 每个时刻（和弦）覆盖的音域，用于计算跨越。
    final chordMin = <int, int>{};
    final chordMax = <int, int>{};
    for (final n in notes) {
      chordMin[n.tickOn] = min(chordMin[n.tickOn] ?? 127, n.key);
      chordMax[n.tickOn] = max(chordMax[n.tickOn] ?? 0, n.key);
    }

    var best = fallback;
    var bestScore = double.infinity;
    for (var s = minKey + 1; s <= maxKey; s++) {
      var leftDur = 0.0;
      var rightDur = 0.0;
      var crossing = 0;
      for (final n in notes) {
        if (n.key < s) {
          leftDur += n.durationTicks;
        } else {
          rightDur += n.durationTicks;
        }
      }
      for (final t in chordMin.keys) {
        if (chordMin[t]! < s && chordMax[t]! >= s) crossing++;
      }
      final score = (leftDur - rightDur).abs() / totalDur + crossing * 0.5;
      if (score < bestScore) {
        bestScore = score;
        best = s;
      }
    }
    return best;
  }

  /// 自动分配手与手指，直接修改 [Note.hand] / [Note.finger]。
  static HandAssignResult assign(Song song, {int? splitKey}) {
    final left = <Note>[];
    final right = <Note>[];
    int s;
    if (splitKey == null && _tryAssignByTrack(song.notes)) {
      // 恰好 2 条轨道且音域不重叠：低音轨 = 左手，高音轨 = 右手。
      for (final n in song.notes) {
        (n.hand == Hand.left ? left : right).add(n);
      }
      s = right.isEmpty
          ? chooseSplitKey(song.notes)
          : right.map((n) => n.key).reduce(min);
    } else {
      s = splitKey ?? chooseSplitKey(song.notes);
      for (final n in song.notes) {
        n.hand = n.key < s ? Hand.left : Hand.right;
        (n.key < s ? left : right).add(n);
      }
    }
    _assignFingers(left, Hand.left);
    _assignFingers(right, Hand.right);
    final assignment = <int, HandFinger>{};
    for (final n in song.notes) {
      assignment[n.id] = HandFinger(n.hand!, n.finger!);
    }
    return HandAssignResult(s, assignment);
  }

  /// 若恰好两条轨道且音域完全不重叠 → 低音轨给左手、高音轨给右手。
  /// 返回 true 表示已设置好 [Note.hand]。
  static bool _tryAssignByTrack(List<Note> notes) {
    if (notes.isEmpty) return false;
    final byTrack = <int, List<Note>>{};
    for (final n in notes) {
      byTrack.putIfAbsent(n.track, () => <Note>[]).add(n);
    }
    if (byTrack.length != 2) return false;
    final tracks = byTrack.values.toList();
    final aMin = tracks[0].map((n) => n.key).reduce(min);
    final aMax = tracks[0].map((n) => n.key).reduce(max);
    final bMin = tracks[1].map((n) => n.key).reduce(min);
    final bMax = tracks[1].map((n) => n.key).reduce(max);
    List<Note> low;
    List<Note> high;
    if (aMax < bMin) {
      low = tracks[0];
      high = tracks[1];
    } else if (bMax < aMin) {
      low = tracks[1];
      high = tracks[0];
    } else {
      return false;
    }
    for (final n in low) {
      n.hand = Hand.left;
    }
    for (final n in high) {
      n.hand = Hand.right;
    }
    return true;
  }

  static void _assignFingers(List<Note> notes, Hand hand) {
    if (notes.isEmpty) return;
    notes.sort((a, b) {
      final byTick = a.tickOn.compareTo(b.tickOn);
      return byTick != 0 ? byTick : a.key.compareTo(b.key);
    });
    final groups = <int, List<Note>>{};
    for (final n in notes) {
      groups.putIfAbsent(n.tickOn, () => <Note>[]).add(n);
    }
    final ticks = groups.keys.toList()..sort();

    final lastKey = List<int?>.filled(6, null);
    final freeAt = List<int>.filled(6, 0);
    final home = hand == Hand.right ? _homeRight : _homeLeft;

    for (final t in ticks) {
      final group = groups[t]!;
      final sorted = [...group]..sort((a, b) => a.key.compareTo(b.key));
      if (sorted.length > 1) {
        // 和弦：左手低音→小指(5)，右手低音→拇指(1)。
        final order = hand == Hand.right
            ? const <int>[1, 2, 3, 4, 5]
            : const <int>[5, 4, 3, 2, 1];
        for (var i = 0; i < sorted.length; i++) {
          final finger = order[i % order.length];
          sorted[i].finger = finger;
          lastKey[finger] = sorted[i].key;
          freeAt[finger] = sorted[i].tickOff;
        }
      } else {
        final n = sorted.single;
        var bestFinger = 1;
        var bestCost = double.infinity;
        for (var f = 1; f <= 5; f++) {
          var cost = 0.0;
          final last = lastKey[f];
          if (last == null) {
            cost = (n.key - home[f]).abs() * 1.5;
          } else {
            cost = (n.key - last).abs().toDouble();
          }
          if (freeAt[f] > n.tickOn) cost += 100;
          // 打破平局：右手偏向低指序（拇指），左手偏向高指序（小指）。
          cost += hand == Hand.right ? f * 0.01 : (6 - f) * 0.01;
          if (cost < bestCost) {
            bestCost = cost;
            bestFinger = f;
          }
        }
        n.finger = bestFinger;
        lastKey[bestFinger] = n.key;
        freeAt[bestFinger] = n.tickOff;
      }
    }
  }
}
