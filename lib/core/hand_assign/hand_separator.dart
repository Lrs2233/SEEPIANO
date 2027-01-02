/// 钢琴左右手分离器：
/// 1. 优先识别显式双轨钢琴 MIDI（允许中音区合理交叉重叠，不强行一刀切）；
/// 2. 单轨或多轨混合 MIDI 使用基于声部连续性的动态双流束搜索（Beam DP），
///    保证跨中央 C 的旋律/伴奏不被劈断，且单手同时跨度不超人类生理极限。
library;

import 'dart:math' as math;

import '../document/song.dart';
import 'piano_geometry.dart';

/// 左右手分离结果。
class HandSeparationResult {
  const HandSeparationResult({
    required this.splitKey,
    required this.usedTrackSplit,
  });

  /// 参考分裂点（仅作统计/兼容展示；动态分离时并非硬切割线）。
  final int splitKey;

  /// 是否直接采用了 MIDI 原有的 2 轨分工。
  final bool usedTrackSplit;
}

class _OnsetGroup {
  _OnsetGroup(this.timeSec, this.notes);
  final double timeSec;
  final List<Note> notes; // 按音高升序
}

class _BeamState {
  _BeamState({
    required this.leftX,
    required this.rightX,
    required this.leftTime,
    required this.rightTime,
    required this.cost,
    required this.splitIndex,
    required this.parent,
  });

  final double leftX;
  final double rightX;
  final double leftTime;
  final double rightTime;
  final double cost;

  /// 当前组中前 [splitIndex] 个音符归左手，其余归右手。
  final int splitIndex;
  final _BeamState? parent;
}

class HandSeparator {
  /// 合并同一拍（25ms 内）同时按下的音符为和弦组。
  static const double _kChordWindowSec = 0.025;

  /// 单手舒适最大跨度（白键宽，约 8 度+ = 8.0 wk ≈ 10 度内可控）。
  static const double _kComfortSpanWk = 7.2;

  /// 单手硬生理极限（约 10 度 ≈ 9.2 wk）。
  static const double _kHardSpanWk = 9.2;

  /// 束搜索宽度。
  static const int _kBeamWidth = 10;

  /// 计算静态参考分裂点（保留供外部查询或指定 splitKey 兜底）。
  static int chooseSplitKey(List<Note> notes, {int fallback = 60}) {
    if (notes.isEmpty) return fallback;
    var minKey = 127;
    var maxKey = 0;
    var totalDur = 0.0;
    for (final n in notes) {
      minKey = math.min(minKey, n.key);
      maxKey = math.max(maxKey, n.key);
      totalDur += n.durationTicks;
    }
    if (totalDur <= 0 || maxKey - minKey < 12) return fallback;

    final chordMin = <int, int>{};
    final chordMax = <int, int>{};
    for (final n in notes) {
      chordMin[n.tickOn] = math.min(chordMin[n.tickOn] ?? 127, n.key);
      chordMax[n.tickOn] = math.max(chordMax[n.tickOn] ?? 0, n.key);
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
      final centerBias = ((s - 60).abs() / 24.0) * 0.25;
      final score =
          (leftDur - rightDur).abs() / totalDur + crossing * 0.4 + centerBias;
      if (score < bestScore) {
        bestScore = score;
        best = s;
      }
    }
    return best;
  }

  /// 为 [song] 的所有音符写入 [Note.hand]。
  ///
  /// - 若显式传入 [splitKey]，直接按该音高切分；
  /// - 否则若曲目恰好有 2 条非空轨道且高低音区有明显主次（允许中音区交叉重叠），
  ///   直接尊重 MIDI 的 2 轨左右手分工；
  /// - 否则运行基于声部连续性的动态双流束搜索分离左右手。
  static HandSeparationResult separate(Song song, {int? splitKey}) {
    final notes = song.notes;
    if (notes.isEmpty) {
      return const HandSeparationResult(splitKey: 60, usedTrackSplit: false);
    }

    if (splitKey != null) {
      for (final n in notes) {
        n.hand = n.key < splitKey ? Hand.left : Hand.right;
      }
      return HandSeparationResult(splitKey: splitKey, usedTrackSplit: false);
    }

    // 1) 显式双轨钢琴 MIDI：允许中音区合理交叉，只要均值/中位数存在明显高低分工
    final trackSplit = _trySeparateTwoTracks(notes);
    if (trackSplit != null) {
      return trackSplit;
    }

    // 2) 全曲纯高音区（>= C4 且跨度 < 1.5 八度）或纯低音区（< C4 且跨度 < 1.5 八度）
    var minKey = 127;
    var maxKey = 0;
    for (final n in notes) {
      if (n.key < minKey) minKey = n.key;
      if (n.key > maxKey) maxKey = n.key;
    }
    if (minKey >= 60 && maxKey - minKey <= 19) {
      for (final n in notes) {
        n.hand = Hand.right;
      }
      return const HandSeparationResult(splitKey: 60, usedTrackSplit: false);
    }
    if (maxKey < 60 && maxKey - minKey <= 19) {
      for (final n in notes) {
        n.hand = Hand.left;
      }
      return const HandSeparationResult(splitKey: 60, usedTrackSplit: false);
    }

    // 3) 动态双流束搜索（兼顾声部连贯、手部跨度与不交叉）
    return _separateDynamic(song);
  }

  static HandSeparationResult? _trySeparateTwoTracks(List<Note> notes) {
    final byTrack = <int, List<Note>>{};
    for (final n in notes) {
      byTrack.putIfAbsent(n.track, () => <Note>[]).add(n);
    }
    if (byTrack.length != 2) return null;

    final entries = byTrack.entries.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final a = entries[0].value;
    final b = entries[1].value;

    double medianKey(List<Note> list) {
      final ks = list.map((n) => n.key).toList()..sort();
      final m = ks.length >> 1;
      return ks.length.isOdd ? ks[m].toDouble() : (ks[m - 1] + ks[m]) * 0.5;
    }

    double meanKey(List<Note> list) {
      var s = 0;
      for (final n in list) {
        s += n.key;
      }
      return s / list.length;
    }

    final medA = medianKey(a);
    final medB = medianKey(b);
    final diff = (medA - medB).abs();
    final meanDiff = (meanKey(a) - meanKey(b)).abs();

    // 两条轨若完全混在同一音区（中位数差 < 3 且均值差 < 3），可能不是左右手分轨
    if (diff < 3.0 && meanDiff < 3.0) return null;

    final aIsLow = diff >= 1.0 ? medA < medB : meanKey(a) < meanKey(b);
    final low = aIsLow ? a : b;
    final high = aIsLow ? b : a;
    for (final n in low) {
      n.hand = Hand.left;
    }
    for (final n in high) {
      n.hand = Hand.right;
    }
    final split = ((medianKey(low) + medianKey(high)) * 0.5).round();
    return HandSeparationResult(splitKey: split, usedTrackSplit: true);
  }

  static HandSeparationResult _separateDynamic(Song song) {
    final tempo = song.tempoMap;
    final sorted = List<Note>.of(song.notes)
      ..sort((a, b) {
        final c = a.tickOn.compareTo(b.tickOn);
        return c != 0 ? c : a.key.compareTo(b.key);
      });

    // 合并 25ms 内同时起音的音符为组
    final groups = <_OnsetGroup>[];
    var i = 0;
    while (i < sorted.length) {
      final t0 = tempo.tickToSeconds(sorted[i].tickOn);
      var j = i + 1;
      while (j < sorted.length &&
          tempo.tickToSeconds(sorted[j].tickOn) - t0 <= _kChordWindowSec) {
        j++;
      }
      final g = sorted.sublist(i, j)..sort((a, b) => a.key.compareTo(b.key));
      groups.add(_OnsetGroup(t0, g));
      i = j;
    }

    final c4X = pianoKeyX(60);
    final initLeftX = pianoKeyX(50); // D3
    final initRightX = pianoKeyX(67); // G4

    var beam = <_BeamState>[
      _BeamState(
        leftX: initLeftX,
        rightX: initRightX,
        leftTime: -10.0,
        rightTime: -10.0,
        cost: 0.0,
        splitIndex: 0,
        parent: null,
      ),
    ];

    for (final g in groups) {
      final m = g.notes.length;
      final xs = <double>[for (final n in g.notes) pianoKeyX(n.key)];
      final nextBeam = <_BeamState>[];

      // 枚举切分点 s ∈ [0..m]：前 s 个归左手，后 m-s 个归右手
      for (var s = 0; s <= m; s++) {
        final hasLeft = s > 0;
        final hasRight = s < m;

        // 单手跨度代价
        var spanPenalty = 0.0;
        var leftCenter = 0.0;
        var rightCenter = 0.0;
        if (hasLeft) {
          final span = xs[s - 1] - xs[0];
          leftCenter = 0.5 * (xs[0] + xs[s - 1]);
          if (span > _kHardSpanWk) {
            spanPenalty += 60.0 + (span - _kHardSpanWk) * 25.0;
          } else if (span > _kComfortSpanWk) {
            spanPenalty += (span - _kComfortSpanWk) * 6.0;
          }
          // 超过 5 个音在一只手里（物理不可能）
          if (s > 5) spanPenalty += (s - 5) * 40.0;
        }
        if (hasRight) {
          final span = xs[m - 1] - xs[s];
          rightCenter = 0.5 * (xs[s] + xs[m - 1]);
          if (span > _kHardSpanWk) {
            spanPenalty += 60.0 + (span - _kHardSpanWk) * 25.0;
          } else if (span > _kComfortSpanWk) {
            spanPenalty += (span - _kComfortSpanWk) * 6.0;
          }
          if (m - s > 5) spanPenalty += (m - s - 5) * 40.0;
        }

        // 柔和音区先验（偏向左手在中央 C 以下、右手在中央 C 以上，但不硬切）
        var registerCost = 0.0;
        if (hasLeft && xs[s - 1] > c4X + 2.0) {
          registerCost += (xs[s - 1] - (c4X + 2.0)) * 0.9;
        }
        if (hasRight && xs[s] < c4X - 2.0) {
          registerCost += ((c4X - 2.0) - xs[s]) * 0.9;
        }
        // 单音符在中央 C 上下的轻微引导（防止首音歧义）
        if (m == 1) {
          if (hasLeft && xs[0] >= c4X) {
            registerCost += 0.45 + (xs[0] - c4X) * 0.25;
          }
          if (hasRight && xs[0] < c4X) {
            registerCost += 0.45 + (c4X - xs[0]) * 0.25;
          }
        }

        for (final prev in beam) {
          final newLeftX = hasLeft ? leftCenter : prev.leftX;
          final newRightX = hasRight ? rightCenter : prev.rightX;
          final newLeftT = hasLeft ? g.timeSec : prev.leftTime;
          final newRightT = hasRight ? g.timeSec : prev.rightTime;

          var moveCost = 0.0;
          if (hasLeft) {
            final dt = (g.timeSec - prev.leftTime).clamp(0.06, 2.0);
            final dist = (leftCenter - prev.leftX).abs();
            // 休止很久时大跳代价自动衰减
            final decay = dt > 0.8 ? 0.25 : 1.0 / math.sqrt(dt + 0.15);
            moveCost += dist * 0.85 * decay;
          }
          if (hasRight) {
            final dt = (g.timeSec - prev.rightTime).clamp(0.06, 2.0);
            final dist = (rightCenter - prev.rightX).abs();
            final decay = dt > 0.8 ? 0.25 : 1.0 / math.sqrt(dt + 0.15);
            moveCost += dist * 0.85 * decay;
          }

          // 双手交叉惩罚（左手中心跑到右手右侧）
          var crossCost = 0.0;
          if (newLeftX > newRightX - 1.0) {
            crossCost = 18.0 + (newLeftX - (newRightX - 1.0)) * 6.0;
          }

          nextBeam.add(_BeamState(
            leftX: newLeftX,
            rightX: newRightX,
            leftTime: newLeftT,
            rightTime: newRightT,
            cost: prev.cost + spanPenalty + registerCost + moveCost + crossCost,
            splitIndex: s,
            parent: prev,
          ));
        }
      }

      // 按 (量化左手位置, 量化右手位置) 去重剪枝，保留最优 _kBeamWidth 个状态
      nextBeam.sort((a, b) => a.cost.compareTo(b.cost));
      final pruned = <_BeamState>[];
      final seenBuckets = <int>{};
      for (final st in nextBeam) {
        final key = ((st.leftX * 0.5).round() + 200) * 1000 +
            ((st.rightX * 0.5).round() + 200);
        if (seenBuckets.add(key)) {
          pruned.add(st);
          if (pruned.length >= _kBeamWidth) break;
        }
      }
      beam = pruned;
    }

    // 回溯全局最优路径并写回 Note.hand
    final splits = List<int>.filled(groups.length, 0);
    _BeamState? cur = beam.first;
    for (var gi = groups.length - 1; gi >= 0; gi--) {
      splits[gi] = cur!.splitIndex;
      cur = cur.parent;
    }

    var leftMax = 0;
    var rightMin = 127;
    for (var gi = 0; gi < groups.length; gi++) {
      final g = groups[gi].notes;
      final s = splits[gi];
      for (var k = 0; k < g.length; k++) {
        final isLeft = k < s;
        g[k].hand = isLeft ? Hand.left : Hand.right;
        if (isLeft && g[k].key > leftMax) leftMax = g[k].key;
        if (!isLeft && g[k].key < rightMin) rightMin = g[k].key;
      }
    }

    final estSplit = (leftMax > 0 && rightMin < 127)
        ? ((leftMax + rightMin + 1) ~/ 2)
        : chooseSplitKey(song.notes);
    return HandSeparationResult(splitKey: estSplit, usedTrackSplit: false);
  }
}
