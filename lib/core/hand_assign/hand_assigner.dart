/// 左右手分离 + 全局最优钢琴指法分配总入口（纯 Dart，O(N) 确定性）。
///
/// 底层由两套专门模块协同完成：
/// - [HandSeparator]：显式双轨优先（允许中音区交叉）+ 动态双流束搜索分离左右手；
/// - [ViterbiFingeringSolver]：基于真实人体工学跨度矩阵的全局 Viterbi 动态规划指法引擎。
library;

import '../document/song.dart';
import 'hand_separator.dart';
import 'viterbi_fingering.dart';

/// 单音符的手/指分配结果。
class HandFinger {
  const HandFinger(this.hand, this.finger);

  final Hand hand;
  final int finger;
}

/// 自动分配结果。
class HandAssignResult {
  const HandAssignResult(this.splitKey, this.assignment);

  /// 参考分裂点（动态分离或双轨分离时作为中音区参考值）。
  final int splitKey;

  /// noteId → (手, 手指)。
  final Map<int, HandFinger> assignment;
}

/// 钢琴左右手与指法自动分配器。
class HandAssigner {
  /// 计算静态参考分裂点。
  static int chooseSplitKey(List<Note> notes, {int fallback = 60}) =>
      HandSeparator.chooseSplitKey(notes, fallback: fallback);

  /// 自动分配手与全局最优手指，直接写回 [Note.hand] / [Note.finger]。
  ///
  /// - [splitKey] 不为空时强制按该音高切分左右手；
  /// - [anchorExisting] 为 true 时保留已有有效手指作为锚点，其余音符围绕锚点重新全局优化。
  static HandAssignResult assign(
    Song song, {
    int? splitKey,
    bool anchorExisting = false,
  }) {
    if (song.notes.isEmpty) {
      return HandAssignResult(splitKey ?? 60, const <int, HandFinger>{});
    }

    final sep = HandSeparator.separate(song, splitKey: splitKey);
    optimizeFingering(song, anchorExisting: anchorExisting);

    final assignment = <int, HandFinger>{};
    for (final n in song.notes) {
      assignment[n.id] = HandFinger(n.hand!, n.finger!);
    }
    return HandAssignResult(sep.splitKey, assignment);
  }

  /// 在左右手已分配的前提下，仅重新计算左右手的全局最优指法。
  /// 若有音符尚未分配手，先自动执行 [HandSeparator.separate]。
  static void optimizeFingering(
    Song song, {
    bool anchorExisting = false,
    bool left = true,
    bool right = true,
  }) {
    if (song.notes.isEmpty) return;
    if (song.notes.any((n) => n.hand == null)) {
      HandSeparator.separate(song);
    }

    if (left) {
      final leftNotes = <Note>[
        for (final n in song.notes)
          if (n.hand == Hand.left) n,
      ];
      ViterbiFingeringSolver.solveHand(
        song,
        leftNotes,
        Hand.left,
        anchorExisting: anchorExisting,
      );
    }
    if (right) {
      final rightNotes = <Note>[
        for (final n in song.notes)
          if (n.hand == Hand.right) n,
      ];
      ViterbiFingeringSolver.solveHand(
        song,
        rightNotes,
        Hand.right,
        anchorExisting: anchorExisting,
      );
    }
  }
}
