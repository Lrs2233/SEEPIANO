/// 音乐学院级全局最优钢琴指法引擎（O(N) Viterbi 动态规划）。
///
/// 融合 Parncutt (1997) / Hart-Bosch-Tsai (2000) / Nakamura (2014) 钢琴生物力学模型：
/// 1. 真实 10 对指间生理跨度表（minPrac / minComf / ideal / maxComf / maxPrac）；
/// 2. 音阶与琶音自动自然穿指/跨指（如 C 大调 1-2-3-1-2-3-4-5，多八度 1-2-3-1-2-3-4-1…）；
/// 3. 黑键避拇指/小指（B 大调 / Db 大调自动 2-3-4 落黑键、1 落白键）；
/// 4. 和弦与八度严格按音高指序排布、舒适跨度评分（C 三和弦 1-3-5、八度 1-5）；
/// 5. 严惩连奏同指跳跳杆与非拇指交叉，长休止自动松手重置把位；
/// 6. 多声部保留音（已按住未松开的指头不冲突复用）与手掌重心稳定惩罚；
/// 7. 支持用户手动锚点（anchorExisting = true），O(N) 线性耗时，12,000 音符 < 50ms。
library;

import 'dart:math' as math;

import '../document/song.dart';
import 'piano_geometry.dart';

/// 一对规范右手手指 `(f1 < f2)` 的物理跨度参数（单位：白键宽度 `wk`，1 八度 = 7.0 wk）。
/// `dx = x(f2) - x(f1)`（正值表示 f2 在 f1 右侧，负值表示 f1 穿到 f2 右侧，仅拇指允许）。
class _SpanSpec {
  const _SpanSpec(
    this.minPrac,
    this.minComf,
    this.ideal,
    this.maxComf,
    this.maxPrac,
  );

  final double minPrac;
  final double minComf;
  final double ideal;
  final double maxComf;
  final double maxPrac;
}

/// 标准成人钢琴手 10 对指间生理跨度矩阵（单位：白键宽）。
const Map<int, _SpanSpec> _kSpanTable = <int, _SpanSpec>{
  // 拇指与 2/3/4 指允许自然穿指（负 minPrac）
  12: _SpanSpec(-2.6, 0.5, 1.3, 4.0, 5.8),
  13: _SpanSpec(-2.2, 1.2, 2.3, 5.5, 7.2),
  14: _SpanSpec(-1.6, 2.0, 3.3, 5.5, 6.5),
  15: _SpanSpec(0.5, 3.0, 4.6, 7.6, 9.2),
  // 非拇指间不允许负向交叉
  23: _SpanSpec(0.4, 0.8, 1.0, 2.5, 3.8),
  24: _SpanSpec(1.0, 1.5, 2.0, 4.0, 5.5),
  25: _SpanSpec(1.8, 2.5, 3.0, 5.0, 6.2),
  34: _SpanSpec(0.4, 0.8, 1.0, 2.2, 3.3),
  35: _SpanSpec(1.0, 1.5, 2.0, 3.8, 5.2),
  45: _SpanSpec(0.4, 0.8, 1.0, 2.2, 3.3),
};

/// 规范右手 1..5 指相对中指(3)的自然放松偏移（单位：白键宽）。
const List<double> _kRestOffsetWk = <double>[0.0, -2.3, -1.0, 0.0, 1.0, 2.0];

/// 单个事件内（单音或同时和弦）按规范右手坐标升序排列的音符组。
class _HandEvent {
  _HandEvent({
    required this.onSec,
    required this.maxOffSec,
    required this.notes,
    required this.offSecs,
    required this.xs,
    required this.blacks,
    required this.anchors,
  });

  final double onSec;
  final double maxOffSec;
  final List<Note> notes;
  final List<double> offSecs;

  /// 规范右手 X（严格升序；左手已取反 `x -> -x`）。
  final List<double> xs;
  final List<bool> blacks;

  /// 用户锚定手指（0 = 未锚定，1..5 = 固定手指）。
  final List<int> anchors;
}

/// 某事件的一个合法指法状态（与 `_HandEvent.notes` 等长）。
class _FingerState {
  _FingerState(this.fingers, this.staticCost, this.handCenterX);

  /// 分配给本事件各音符的手指（规范升序：对于多音和弦满足 f[0] < f[1] < ...）。
  final List<int> fingers;

  /// 本事件静态自身代价（和弦形状、黑键拇指、弱指等）。
  final double staticCost;

  /// 本状态暗示的手掌中心 X（用于评估前后事件把位稳定性）。
  final double handCenterX;
}

/// 全局 Viterbi 钢琴指法求解器。
class ViterbiFingeringSolver {
  /// 同一只手 20ms 内起音归为同一个和弦事件。
  static const double _kChordWindowSec = 0.020;

  /// 为单手音符列表 [handNotes] 求解全局最优指法并直接写回 [Note.finger]。
  static void solveHand(
    Song song,
    List<Note> handNotes,
    Hand hand, {
    bool anchorExisting = false,
  }) {
    if (handNotes.isEmpty) return;

    final events = _buildEvents(song, handNotes, hand, anchorExisting);
    if (events.isEmpty) return;

    final n = events.length;
    final stateLists = List<List<_FingerState>>.generate(
      n,
      (i) => _enumerateStates(events[i]),
    );

    // Viterbi 前向递推
    final dp = List<List<double>>.generate(
      n,
      (i) => List<double>.filled(stateLists[i].length, double.infinity),
    );
    final back = List<List<int>>.generate(
      n,
      (i) => List<int>.filled(stateLists[i].length, 0),
    );

    for (var s = 0; s < stateLists[0].length; s++) {
      dp[0][s] = stateLists[0][s].staticCost;
    }

    for (var i = 1; i < n; i++) {
      final prevEv = events[i - 1];
      final currEv = events[i];
      final prevStates = stateLists[i - 1];
      final currStates = stateLists[i];
      final dt = (currEv.onSec - prevEv.onSec).clamp(0.01, 10.0);
      final restGap = currEv.onSec - prevEv.maxOffSec;

      for (var c = 0; c < currStates.length; c++) {
        final cs = currStates[c];
        var bestCost = double.infinity;
        var bestPrev = 0;

        for (var p = 0; p < prevStates.length; p++) {
          final base = dp[i - 1][p];
          if (base >= 1e12) continue;
          final tc = _transitionCost(
            prevEv,
            prevStates[p],
            currEv,
            cs,
            dt,
            restGap,
          );
          final total = base + tc + cs.staticCost;
          if (total < bestCost) {
            bestCost = total;
            bestPrev = p;
          }
        }
        dp[i][c] = bestCost;
        back[i][c] = bestPrev;
      }
    }

    // 回溯全局最优路径
    var bestLast = 0;
    var bestVal = double.infinity;
    for (var s = 0; s < dp[n - 1].length; s++) {
      if (dp[n - 1][s] < bestVal) {
        bestVal = dp[n - 1][s];
        bestLast = s;
      }
    }

    final chosen = List<int>.filled(n, 0);
    chosen[n - 1] = bestLast;
    for (var i = n - 1; i > 0; i--) {
      chosen[i - 1] = back[i][chosen[i]];
    }

    // 写回 Note.finger
    for (var i = 0; i < n; i++) {
      final ev = events[i];
      final st = stateLists[i][chosen[i]];
      for (var k = 0; k < ev.notes.length; k++) {
        ev.notes[k].finger = st.fingers[k];
      }
    }
  }

  /// 将单手音符按时间分组，并在规范右手坐标系下排序：
  /// - 右手：按音高升序（x 递增），大拇指在最低音；
  /// - 左手：按音高降序（-x 递增），大拇指在最高音。
  static List<_HandEvent> _buildEvents(
    Song song,
    List<Note> handNotes,
    Hand hand,
    bool anchorExisting,
  ) {
    final tempo = song.tempoMap;
    final isLeft = hand == Hand.left;
    final sorted = List<Note>.of(handNotes)
      ..sort((a, b) {
        final c = a.tickOn.compareTo(b.tickOn);
        if (c != 0) return c;
        return isLeft ? b.key.compareTo(a.key) : a.key.compareTo(b.key);
      });

    final events = <_HandEvent>[];
    var i = 0;
    while (i < sorted.length) {
      final t0 = tempo.tickToSeconds(sorted[i].tickOn);
      var j = i + 1;
      while (j < sorted.length &&
          tempo.tickToSeconds(sorted[j].tickOn) - t0 <= _kChordWindowSec) {
        j++;
      }
      final group = sorted.sublist(i, j)
        ..sort(
            (a, b) => isLeft ? b.key.compareTo(a.key) : a.key.compareTo(b.key));

      var maxOff = t0;
      final offSecs = <double>[];
      final xs = <double>[];
      final blacks = <bool>[];
      final anchors = <int>[];
      for (final n in group) {
        final off = tempo.tickToSeconds(n.tickOff);
        if (off > maxOff) maxOff = off;
        offSecs.add(off);
        final x = pianoKeyX(n.key);
        xs.add(isLeft ? -x : x);
        blacks.add(isBlackPianoKey(n.key));
        final f = anchorExisting ? (n.finger ?? 0) : 0;
        anchors.add((f >= 1 && f <= 5) ? f : 0);
      }

      events.add(_HandEvent(
        onSec: t0,
        maxOffSec: maxOff,
        notes: group,
        offSecs: offSecs,
        xs: xs,
        blacks: blacks,
        anchors: anchors,
      ));
      i = j;
    }
    return events;
  }

  /// 枚举某事件的所有合法指法状态，并计算静态代价。
  static List<_FingerState> _enumerateStates(_HandEvent ev) {
    final m = ev.notes.length;
    if (m == 1) {
      final a = ev.anchors[0];
      final candidates = a > 0 ? <int>[a] : const <int>[1, 2, 3, 4, 5];
      return <_FingerState>[
        for (final f in candidates)
          _FingerState(
            <int>[f],
            _singleNoteStaticCost(f, ev.blacks[0]),
            ev.xs[0] - _kRestOffsetWk[f],
          ),
      ];
    }

    // 超过 5 音同时落在单手（极罕见密集 MIDI）：按位置映射 1..5 兜底
    if (m > 5) {
      final fingers = <int>[
        for (var k = 0; k < m; k++)
          ev.anchors[k] > 0
              ? ev.anchors[k]
              : (1 + (k * 4) ~/ (m - 1)).clamp(1, 5),
      ];
      return <_FingerState>[
        _FingerState(fingers, 0.0, 0.5 * (ev.xs.first + ev.xs.last)),
      ];
    }

    // 八度及以上宽跨度和弦（≥12 半音，含白键/黑键八度及八度包音和弦）：
    // 硬性要求最外侧两音必须用 1 指和 5 指，严禁出现 1-4 或 2-5 弹八度（用户手动锚点除外）。
    final isOctaveOrWider =
        (ev.notes.last.key - ev.notes.first.key).abs() >= 12;
    final forceOuter15 = isOctaveOrWider &&
        (ev.anchors[0] == 0 || ev.anchors[0] == 1) &&
        (ev.anchors[m - 1] == 0 || ev.anchors[m - 1] == 5);

    // 2..5 音和弦：枚举所有严格递增组合 f_0 < f_1 < ... < f_{m-1}
    final combos = <List<int>>[];
    final buf = List<int>.filled(m, 0);
    void gen(int idx, int startF) {
      if (idx == m) {
        combos.add(List<int>.of(buf));
        return;
      }
      final rem = m - idx - 1;
      for (var f = startF; f <= 5 - rem; f++) {
        if (ev.anchors[idx] > 0 && ev.anchors[idx] != f) continue;
        if (forceOuter15 && idx == 0 && f != 1) continue;
        if (forceOuter15 && idx == m - 1 && f != 5) continue;
        buf[idx] = f;
        gen(idx + 1, f + 1);
      }
    }

    gen(0, 1);

    // 若用户锚点本身有乱序导致无递增解，则严格遵守锚点构造兜底解
    if (combos.isEmpty) {
      final fallback = <int>[
        for (var k = 0; k < m; k++)
          ev.anchors[k] > 0 ? ev.anchors[k] : (k + 1).clamp(1, 5),
      ];
      combos.add(fallback);
    }

    return <_FingerState>[
      for (final fings in combos) _buildChordState(ev, fings),
    ];
  }

  static double _singleNoteStaticCost(int f, bool isBlack) {
    var cost = 0.0;
    // 轻微偏好强指 (1,2,3)，弱指 (4,5) 略加权重避免无故用小指单弹
    if (f == 4) cost += 0.35;
    if (f == 5) cost += 0.55;
    // 黑键避拇指（最经典的钢琴基本功）与小指
    if (isBlack) {
      if (f == 1) cost += 4.2;
      if (f == 5) cost += 2.2;
      if (f == 2 || f == 3) cost -= 0.3;
    }
    return cost;
  }

  static _FingerState _buildChordState(_HandEvent ev, List<int> fings) {
    final m = fings.length;
    var cost = 0.0;
    var centerSum = 0.0;

    for (var i = 0; i < m; i++) {
      final f = fings[i];
      centerSum += ev.xs[i] - _kRestOffsetWk[f];
      if (ev.blacks[i]) {
        // 和弦中黑键允许拇指/小指（如黑键八度 1-5 / 1-4），惩罚比单音温和
        if (f == 1) cost += 1.4;
        if (f == 5) cost += 1.0;
      }
      if (f == 4) cost += 0.15;
    }

    // 评估和弦内所有指对的生理跨度
    for (var i = 0; i < m; i++) {
      for (var j = i + 1; j < m; j++) {
        final fa = fings[i];
        final fb = fings[j];
        final dx = ev.xs[j] - ev.xs[i];
        if (fa >= fb) {
          cost += 80.0;
          continue;
        }
        cost += _chordPairCost(fa, fb, dx);
      }
    }

    // 八度及以上跨度（无论黑白键）一律用 1-5，彻底禁用 1-4 / 2-5
    if (m >= 2 && (ev.notes.last.key - ev.notes.first.key).abs() >= 12) {
      if (fings.first == 1 && fings.last == 5) {
        cost -= 4.0;
      } else {
        cost += 120.0;
      }
    }

    return _FingerState(fings, cost, centerSum / m);
  }

  static double _chordPairCost(int fa, int fb, double dx) {
    final spec = _kSpanTable[fa * 10 + fb]!;
    if (dx < spec.minComf) {
      final d = spec.minComf - dx;
      if (dx < 0.2) return 50.0 + d * 20.0;
      return 1.5 * d * d;
    }
    if (dx > spec.maxComf) {
      final d = dx - spec.maxComf;
      if (dx > spec.maxPrac) {
        final over = dx - spec.maxPrac;
        return 12.0 + 3.0 * d * d + 35.0 * over * over;
      }
      return 2.6 * d * d;
    }
    // 舒适区间内越接近自然放松间距越好（让 C-E-G 三和弦自然落到 1-3-5）
    final dev = (dx - spec.ideal).abs();
    return 0.45 * dev * dev;
  }

  /// 计算从 [prevEv]/[prevSt] 过渡到 [currEv]/[currSt] 的生物力学转移代价。
  static double _transitionCost(
    _HandEvent prevEv,
    _FingerState prevSt,
    _HandEvent currEv,
    _FingerState currSt,
    double dt,
    double restGap,
  ) {
    // 长休止（> 0.65s）：手完全可以自然抬起换把位，只保留微弱重心惯性
    if (restGap > 0.65) {
      final shift = (currSt.handCenterX - prevSt.handCenterX).abs();
      return math.min(shift * 0.15, 2.0);
    }

    // 速度紧迫因子：越快越讲究人体工学；略有断奏空隙时允许更大跨度/换手
    final speedFactor = dt < 0.14 ? 1.35 : (dt < 0.30 ? 1.0 : 0.72);
    final isStaccatoBreak = restGap > 0.18;

    var cost = 0.0;

    // 1) 手掌重心平稳度（避免在五指把位内无故左右乱晃）
    final centerShift = (currSt.handCenterX - prevSt.handCenterX).abs();
    cost += centerShift * (isStaccatoBreak ? 0.35 : 0.75);

    // 2) 多声部保留音冲突：前一个事件仍有音符按住未松开，复用其手指会强行打断连音
    if (restGap < -0.02) {
      for (var pi = 0; pi < prevEv.notes.length; pi++) {
        if (prevEv.offSecs[pi] <= currEv.onSec + 0.015) continue;
        final pf = prevSt.fingers[pi];
        final px = prevEv.xs[pi];
        for (var ci = 0; ci < currEv.notes.length; ci++) {
          if (currSt.fingers[ci] == pf && (currEv.xs[ci] - px).abs() > 0.05) {
            cost += 22.0;
          }
        }
      }
    }

    // 3) 逐指对转移评估（单音→单音最精确；和弦相关取代表边界指对）
    if (prevEv.notes.length == 1 && currEv.notes.length == 1) {
      cost += _singleToSingleCost(
        fa: prevSt.fingers[0],
        fb: currSt.fingers[0],
        xa: prevEv.xs[0],
        xb: currEv.xs[0],
        blackA: prevEv.blacks[0],
        blackB: currEv.blacks[0],
        dt: dt,
        restGap: restGap,
        speedFactor: speedFactor,
      );
    } else {
      // 含和弦转移：检查低边界与高边界的生理过渡，以及相邻交叉
      final pairs = <(int, int)>[
        (0, 0),
        (prevEv.notes.length - 1, currEv.notes.length - 1),
      ];
      for (final (pi, ci) in pairs) {
        cost += 0.65 *
            _singleToSingleCost(
              fa: prevSt.fingers[pi],
              fb: currSt.fingers[ci],
              xa: prevEv.xs[pi],
              xb: currEv.xs[ci],
              blackA: prevEv.blacks[pi],
              blackB: currEv.blacks[ci],
              dt: dt,
              restGap: restGap,
              speedFactor: speedFactor,
            );
      }
    }

    return cost;
  }

  static double _singleToSingleCost({
    required int fa,
    required int fb,
    required double xa,
    required double xb,
    required bool blackA,
    required bool blackB,
    required double dt,
    required double restGap,
    required double speedFactor,
  }) {
    final dx = xb - xa;
    final adx = dx.abs();

    // 同指处理
    if (fa == fb) {
      if (adx < 0.05) {
        // 同音反复：慢速用同指最自然；极快连击 (<0.12s) 略鼓励换指轮指
        return dt < 0.12 ? 3.2 : 0.25;
      }
      // 不同音却用同一根指头跳（跳跳杆）：连奏时严惩！仅在明显休止/大跳抬手时放宽
      if (restGap > 0.25) {
        return 3.5 + adx * 0.7;
      }
      return (16.0 + adx * 4.5) * speedFactor;
    }

    // 统一成小指号在前的物理差值 signedDist = x(hiF) - x(loF)
    final loF = fa < fb ? fa : fb;
    final hiF = fa < fb ? fb : fa;
    final signedDist = fa < fb ? dx : -dx;
    final spec = _kSpanTable[loF * 10 + hiF]!;

    var cost = 0.0;

    // 情形 A：拇指穿指 / 跨过拇指（loF == 1 且 signedDist <= 0.15）
    if (loF == 1 && signedDist <= 0.15) {
      // 小指(5)与拇指(1)穿指极不自然
      if (hiF == 5) {
        cost += (restGap > 0.22 ? 6.0 : 22.0) * speedFactor;
      } else {
        // 合法钢琴穿指：1↔3 最顺手，1↔4 次之，1↔2 略紧
        final basePivot = hiF == 3 ? 1.8 : (hiF == 4 ? 2.2 : 2.9);
        cost += basePivot;
        // 穿指跨越过远惩罚（超过 minPrac）
        if (signedDist < spec.minPrac) {
          final over = spec.minPrac - signedDist;
          cost += (8.0 + 4.0 * over * over) * speedFactor;
        }
        // 铁律：穿指时大拇指尽量不要从黑键起穿或穿到黑键上！
        final thumbIsBlack = fa == 1 ? blackA : blackB;
        if (thumbIsBlack) {
          cost += 7.5;
        }
        // 白键跨到黑键（如 3 在黑键上，1 穿到白键）反而极其顺手！
        final otherIsBlack = fa == 1 ? blackB : blackA;
        if (!thumbIsBlack && otherIsBlack) {
          cost -= 0.7;
        }
      }
      return cost;
    }

    // 情形 B：非拇指互相交叉（signedDist <= 0，如 3 指跑去弹比 2 指更低的音）
    if (loF > 1 && signedDist <= 0.05) {
      if (restGap > 0.28) {
        // 有休止抬手换把位，温和惩罚
        return 4.5 + adx * 0.6;
      }
      return (28.0 + adx * 6.0) * speedFactor;
    }

    // 情形 C：正常顺向跨度（loF < hiF 且 signedDist > 0）
    if (signedDist < spec.minComf) {
      final d = spec.minComf - signedDist;
      cost += 2.2 * d * d;
    } else if (signedDist > spec.maxComf) {
      final d = signedDist - spec.maxComf;
      if (signedDist > spec.maxPrac) {
        final over = signedDist - spec.maxPrac;
        // 超出生理极限（必须抬手跳跃）：有间隔时衰减，连奏时严惩
        final jumpScale = restGap > 0.22 ? 0.35 : speedFactor;
        cost += (10.0 + 2.5 * d * d + 12.0 * over * over) * jumpScale;
      } else {
        cost += 2.2 * d * d * speedFactor;
      }
    } else {
      // 舒适区间内：轻微偏好贴近自然间距（音阶相邻键自动走 1-2-3-4-5！）
      final dev = (signedDist - spec.ideal).abs();
      cost += 0.35 * dev * dev;
    }

    // 弱指连续交替 (4-5 / 5-4) 在快速段落中略加惩罚
    if (dt < 0.20 && ((fa == 4 && fb == 5) || (fa == 5 && fb == 4))) {
      cost += 1.4;
    }

    // 跨过黑/白键落差时：拇指或小指急促上下黑键略加惩罚
    if (blackA != blackB) {
      if ((fb == 1 && blackB) || (fa == 1 && blackA)) cost += 1.5;
      if ((fb == 5 && blackB) || (fa == 5 && blackA)) cost += 0.8;
    }

    return cost;
  }
}
