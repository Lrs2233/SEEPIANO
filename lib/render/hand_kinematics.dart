/// 钢琴 3D 虚拟双手运动学（O(log N) 连续关键帧轨迹 + 姿态记忆 + 协同预备 + 腕部动力学 + 16 骨解析 IK）。
///
/// 坐标体系（单位 = 1 个白键宽度，与 `assets/models/hand_default.glb` 和 `mw_hand3d.c` 一致）：
/// - `+X`：向右（高音方向，0..52 对应 A0..C8）
/// - `+Y`：向前朝命中线方向（0 = 键盘底边，kbHeightWk = 命中线）
/// - `+Z`：向上离开琴键（0 = 白键表面）
///
/// 拟人化与精度保证：
/// 1. **姿态记忆（Posture Memory / Hysteresis）**：弹完后手指不会瞬间弹回僵硬标准姿，
///    而是在刚弹过的位置自然停留并缓慢放松，直到下一音进入协同预备窗；八度/宽和弦段保持微张手型不反复握拳；
/// 2. **协同预备（Co-articulation）**：每根手指独立前瞻自身下一音，提前滑向目标键并在击键前微抬起指；
/// 3. **肌腱联动（Tendon Coupling）**：相邻手指（尤其 3-4-5 指）随主弹指微幅联动，打破机械活塞感；
/// 4. **前臂旋前/旋后与腕部吸震（Pronation/Supination & Weight Follow-Through）**：
///    根据 MIDI 力度（velocity）产生击键下沉吸震与乐句尾“提腕呼吸”，交替音型驱动流畅前臂滚转；
/// 5. **双轴闭环精度 & 大跳零瞬移**：手腕走 C¹ 连续轨迹 + 大跳抛物弧，经 `evalFingertipWorldXY` 校准确保黑白键与八度精准命中。
library;

import 'dart:math' as math;
import 'dart:typed_data';

import '../core/document/song.dart';
import 'waterfall_config.dart';

/// 单个手指的姿态：目标琴键（连续音高坐标，可为小数）+ 是否按下 + 按压程度。
class FingerPose {
  const FingerPose(this.key, this.pressed, [this.press = 0]);

  final double? key;
  final bool pressed;

  /// 按下程度 0..1（带缓动），用于指尖下压动画。
  final double press;
}

/// 一只手在 [nowTick] 时刻的姿态（纯函数，由音频/模拟时钟驱动）。
class HandPose {
  const HandPose(this.fingers, this.anchorKey);

  /// 下标 1..5 对应手指（0 占位）。
  final List<FingerPose> fingers;

  /// 手掌锚点音高（连续值，随预备动作平滑移动）。
  final double anchorKey;
}

/// 3D 双手渲染材质风格（与 `mw_hand3d.c` 的 style 枚举一一对应）。
enum Hand3dStyle {
  skin(0, '写实皮肤'),
  hologram(1, '全息线框');

  const Hand3dStyle(this.code, this.label);

  final int code;
  final String label;

  static Hand3dStyle fromCode(int code) {
    for (final s in values) {
      if (s.code == code) return s;
    }
    return Hand3dStyle.hologram;
  }
}

/// 单个手部传给 C 引擎的 56-float 姿态包大小：
/// `[0..2]` wrist (x,y,z), `[3..5]` wrist (pitch,yaw,roll),
/// `[6]` scale, `[7]` mirrorX, `[8..55]` 16 根规范骨骼的 (flex, splay, twist)。
const int kHand3dPoseFloats = 56;

/// 右手模型规范骨骼坐标（单位：白键宽度，与 Blender Studio CC0 男性手模 `assets/models/hand_default.glb` 严格一致）。
const List<double> _kRestTipX = <double>[
  0.000,
  -2.390,
  -1.118,
  0.058,
  1.155,
  2.280
];
const List<double> _kRestTipY = <double>[
  0.000,
  3.986,
  6.268,
  6.773,
  6.367,
  5.468
];
const List<double> _kMcpX = <double>[
  0.000,
  -0.599,
  -0.942,
  -0.041,
  0.687,
  1.563
];
const List<double> _kMcpY = <double>[0.000, 0.903, 3.503, 3.305, 3.206, 3.234];
const List<double> _kMcpZ = <double>[0.000, 0.269, 0.705, 0.920, 0.918, 0.705];
const List<List<double>> _kSegDx = <List<double>>[
  <double>[0, 0, 0],
  <double>[-0.944, -0.408, -0.439], // Thumb
  <double>[-0.171, -0.027, 0.022], // Index
  <double>[-0.005, 0.046, 0.058], // Middle
  <double>[0.228, 0.148, 0.092], // Ring
  <double>[0.351, 0.202, 0.165], // Pinky
];
const List<List<double>> _kSegDy = <List<double>>[
  <double>[0, 0, 0],
  <double>[1.326, 0.909, 0.848], // Thumb
  <double>[1.316, 0.785, 0.663], // Index
  <double>[1.643, 0.984, 0.841], // Middle
  <double>[1.538, 0.874, 0.748], // Ring
  <double>[1.035, 0.639, 0.559], // Pinky
];
const List<List<double>> _kSegDz = <List<double>>[
  <double>[0, 0, 0],
  <double>[-0.700, -0.112, -0.219], // Thumb
  <double>[-0.010, -0.287, -0.304], // Index
  <double>[0.049, -0.304, -0.307], // Middle
  <double>[0.035, -0.418, -0.371], // Ring
  <double>[0.009, -0.163, -0.138], // Pinky
];

/// 自然放松状态下五指的非对称弯曲梯度（真人放松手型：食指微舒展、无名指与小指自然略蜷）。
const List<double> _kIdleCurlBias = <double>[0.0, 0.90, 0.86, 1.00, 1.14, 1.24];

/// 每根手指相对前臂中轴的旋前/旋后杠杆方向（1/2 指旋前向内，4/5 指旋后向外）。
const List<double> _kFingerRollBias = <double>[
  0.0,
  -0.95,
  -0.35,
  0.0,
  0.42,
  0.92
];

/// 计算与屏幕键盘纵深比例匹配的模型 Y 缩放（X 永远保持 1.0 = 1 白键宽）。
double hand3dScaleY(double kbHeightWk) => (kbHeightWk / 8.5).clamp(0.65, 1.20);

class _TimedNote {
  const _TimedNote({
    required this.key,
    required this.finger,
    required this.onSec,
    required this.offSec,
    required this.wx,
    required this.black,
    required this.vel,
  });

  final int key;
  final int finger;
  final double onSec;
  final double offSec;
  final double wx;
  final double black;

  /// 归一化力度 0..1（驱动腕部吸震与手指发力幅度）。
  final double vel;
}

/// 单手的一个时间关键帧（20ms 内同时按下的单音或和弦）。
class _HandKeyframe {
  const _HandKeyframe({
    required this.tOn,
    required this.tRelease,
    required this.wristX,
    required this.blackFactor,
    required this.spanWk,
    required this.poisedSpanWk,
    required this.desiredTipYNorm,
    required this.refTipLocalY,
    required this.velocity,
    required this.rollBias,
    required this.fingerKeys,
  });

  final double tOn;
  final double tRelease;
  final double wristX;
  final double blackFactor;

  /// 本关键帧最外侧两指的实际横向跨度（单音为 0，八度为 7.0）。
  final double spanWk;

  /// 结合前后 0.45s 语境的“预备张开跨度”（避免连续八度/宽和弦间反复机械握拳）。
  final double poisedSpanWk;

  /// 本关键帧期望指尖落在键盘纵深的归一化高度（0=白键底边，0.40=黑键下沿，1.0=命中线）。
  final double desiredTipYNorm;

  /// 本关键帧主导手指在模型局部空间中的近似指尖 Y（短指如拇指弹黑键时自动前推手掌）。
  final double refTipLocalY;

  /// 本关键帧最大归一化力度 0..1。
  final double velocity;

  /// 本关键帧对应的前臂旋前/旋后倾角偏好（-1..+1）。
  final double rollBias;

  /// 下标 1..5 对应本关键帧中各手指的目标白键 X（未参与则为 null）。
  final List<double?> fingerKeys;
}

/// 预索引的手部运动轨迹（每首曲子构建一次，每帧 O(log N) 二分查询）。
class IndexedHandTrack {
  IndexedHandTrack._(
    this._song,
    this._buckets,
    this._keyframes,
  );

  static const double _kChordWindowSec = 0.020;

  factory IndexedHandTrack.build(
    Song song, {
    WaterfallConfig config = const WaterfallConfig(),
  }) {
    final tempo = song.tempoMap;
    final buckets = <Hand, List<List<_TimedNote>>>{
      Hand.left: List<List<_TimedNote>>.generate(6, (_) => <_TimedNote>[]),
      Hand.right: List<List<_TimedNote>>.generate(6, (_) => <_TimedNote>[]),
    };
    final perHandAll = <Hand, List<_TimedNote>>{
      Hand.left: <_TimedNote>[],
      Hand.right: <_TimedNote>[],
    };

    for (final n in song.notes) {
      final h = n.hand;
      final f = n.finger;
      if (h == null || f == null || f < 1 || f > 5) continue;
      final tn = _TimedNote(
        key: n.key,
        finger: f,
        onSec: tempo.tickToSeconds(n.tickOn),
        offSec: tempo.tickToSeconds(n.tickOff),
        wx: midiKeyToWhiteKeyX(n.key.toDouble(), config),
        black: WaterfallConfig.isBlackPitch(n.key) ? 1.0 : 0.0,
        vel: (n.velocity / 127.0).clamp(0.15, 1.0),
      );
      buckets[h]![f].add(tn);
      perHandAll[h]!.add(tn);
    }

    for (final handBuckets in buckets.values) {
      for (var f = 1; f <= 5; f++) {
        handBuckets[f].sort((a, b) {
          final c = a.onSec.compareTo(b.onSec);
          return c != 0 ? c : a.key.compareTo(b.key);
        });
      }
    }

    final keyframes = <Hand, List<_HandKeyframe>>{
      Hand.left: _buildKeyframes(perHandAll[Hand.left]!, Hand.left),
      Hand.right: _buildKeyframes(perHandAll[Hand.right]!, Hand.right),
    };

    return IndexedHandTrack._(song, buckets, keyframes);
  }

  final Song _song;
  final Map<Hand, List<List<_TimedNote>>> _buckets;
  final Map<Hand, List<_HandKeyframe>> _keyframes;

  static List<_HandKeyframe> _buildKeyframes(
      List<_TimedNote> notes, Hand hand) {
    if (notes.isEmpty) return const <_HandKeyframe>[];
    final sorted = List<_TimedNote>.of(notes)
      ..sort((a, b) {
        final c = a.onSec.compareTo(b.onSec);
        return c != 0 ? c : a.key.compareTo(b.key);
      });

    final isLeft = hand == Hand.left;
    final raw = <({
      double tOn,
      double tRelease,
      double wristX,
      double blackFactor,
      double spanWk,
      double desiredYNorm,
      double refTipY,
      double velocity,
      double rollBias,
      List<double?> fingerKeys,
    })>[];

    var i = 0;
    while (i < sorted.length) {
      final t0 = sorted[i].onSec;
      var j = i + 1;
      while (j < sorted.length && sorted[j].onSec - t0 <= _kChordWindowSec) {
        j++;
      }
      var wristSum = 0.0;
      var blackSum = 0.0;
      var maxOff = t0;
      var maxVel = 0.0;
      var rollSum = 0.0;
      var minWx = double.infinity;
      var maxWx = double.negativeInfinity;
      final fingerKeys = List<double?>.filled(6, null);
      final count = j - i;
      for (var k = i; k < j; k++) {
        final tn = sorted[k];
        final signedRest =
            isLeft ? -_kRestTipX[tn.finger] : _kRestTipX[tn.finger];
        wristSum += tn.wx - signedRest;
        blackSum += tn.black;
        if (tn.offSec > maxOff) maxOff = tn.offSec;
        if (tn.vel > maxVel) maxVel = tn.vel;
        rollSum += _kFingerRollBias[tn.finger];
        if (tn.wx < minWx) minWx = tn.wx;
        if (tn.wx > maxWx) maxWx = tn.wx;
        fingerKeys[tn.finger] = tn.wx;
      }
      final spanWk = count > 1 ? (maxWx - minWx) : 0.0;
      final spreadEst = ((spanWk - 4.6) / 2.6).clamp(0.0, 1.0);
      var desiredYNorm = 0.28;
      var refTipY = 5.8;
      var hasBlackNote = false;
      var shortestBlackTipY = double.infinity;
      var tipYSum = 0.0;
      var wantYSum = 0.0;
      for (var k = i; k < j; k++) {
        final tn = sorted[k];
        var approxTipY = _kRestTipY[tn.finger];
        if (tn.finger == 1) {
          approxTipY -= 1.05 * spreadEst;
        } else if (tn.finger == 5) {
          approxTipY -= 0.65 * spreadEst;
        }
        tipYSum += approxTipY;
        wantYSum += tn.black > 0.5 ? 0.62 : 0.27;
        if (tn.black > 0.5) {
          hasBlackNote = true;
          if (approxTipY < shortestBlackTipY) shortestBlackTipY = approxTipY;
        }
      }
      if (hasBlackNote) {
        desiredYNorm = 0.60;
        refTipY = shortestBlackTipY;
      } else {
        desiredYNorm = wantYSum / count;
        refTipY = tipYSum / count;
      }
      raw.add((
        tOn: t0,
        tRelease: maxOff,
        wristX: wristSum / count,
        blackFactor: blackSum / count,
        spanWk: spanWk,
        desiredYNorm: desiredYNorm,
        refTipY: refTipY,
        velocity: maxVel,
        rollBias: (rollSum / count) * (isLeft ? -1.0 : 1.0),
        fingerKeys: fingerKeys,
      ));
      i = j;
    }

    // 语境包络：相邻 0.45s 内若刚弹过或即将弹宽跨度（如八度/分解八度），保持适度张开态（姿态记忆）
    final out = <_HandKeyframe>[];
    for (var k = 0; k < raw.length; k++) {
      final r = raw[k];
      var poised = r.spanWk;
      if (k > 0) {
        final prev = raw[k - 1];
        final dtPrev = r.tOn - prev.tRelease;
        if (dtPrev < 0.45) {
          final decay = math.exp(-math.max(0.0, dtPrev) / 0.35);
          poised = math.max(poised, prev.spanWk * 0.65 * decay);
          // 相邻单音快速大跨度分解（如分解八度 C4→C5）也会自然撑开手型
          final sep = (r.wristX - prev.wristX).abs();
          if (dtPrev < 0.22 &&
              r.spanWk < 1.0 &&
              prev.spanWk < 1.0 &&
              sep < 5.0) {
            final minK = _minActiveWx(r.fingerKeys, prev.fingerKeys);
            final maxK = _maxActiveWx(r.fingerKeys, prev.fingerKeys);
            if (maxK - minK > poised && maxK - minK <= 7.8) {
              poised = math.max(poised, (maxK - minK) * 0.85);
            }
          }
        }
      }
      if (k + 1 < raw.length) {
        final next = raw[k + 1];
        final dtNext = next.tOn - r.tOn;
        if (dtNext < 0.32) {
          final antic = 1.0 - (dtNext / 0.32);
          poised = math.max(poised, next.spanWk * (0.45 + 0.35 * antic));
        }
      }
      out.add(_HandKeyframe(
        tOn: r.tOn,
        tRelease: r.tRelease,
        wristX: r.wristX,
        blackFactor: r.blackFactor,
        spanWk: r.spanWk,
        poisedSpanWk: poised,
        desiredTipYNorm: r.desiredYNorm,
        refTipLocalY: r.refTipY,
        velocity: r.velocity,
        rollBias: r.rollBias,
        fingerKeys: r.fingerKeys,
      ));
    }
    return out;
  }

  static double _minActiveWx(List<double?> a, List<double?> b) {
    var m = double.infinity;
    for (var f = 1; f <= 5; f++) {
      if (a[f] != null && a[f]! < m) m = a[f]!;
      if (b[f] != null && b[f]! < m) m = b[f]!;
    }
    return m == double.infinity ? 0.0 : m;
  }

  static double _maxActiveWx(List<double?> a, List<double?> b) {
    var m = double.negativeInfinity;
    for (var f = 1; f <= 5; f++) {
      if (a[f] != null && a[f]! > m) m = a[f]!;
      if (b[f] != null && b[f]! > m) m = b[f]!;
    }
    return m == double.negativeInfinity ? 0.0 : m;
  }

  /// 是否存在该手的音符。
  bool hasHand(Hand hand) => _keyframes[hand]!.isNotEmpty;

  /// O(log N) 计算 [hand] 在 [nowTick] 的五指离散姿态（兼容查询与单测）。
  HandPose? poseAt(int nowTick, Hand hand) {
    final tNow = _song.tempoMap.tickToSeconds(nowTick);
    final handBuckets = _buckets[hand]!;
    final kfs = _keyframes[hand]!;
    if (kfs.isEmpty) return null;

    final fingers = <FingerPose>[const FingerPose(null, false)];
    var sum = 0.0;
    var cnt = 0;

    for (var f = 1; f <= 5; f++) {
      final list = handBuckets[f];
      if (list.isEmpty) {
        fingers.add(const FingerPose(null, false));
        continue;
      }
      final lo = _upperBound(list, tNow);
      final prev = lo > 0 ? list[lo - 1] : null;
      final next = lo < list.length ? list[lo] : null;
      final active = (prev != null && prev.offSec > tNow) ? prev : null;

      double? key;
      var pressed = false;
      var press = 0.0;

      if (active != null) {
        key = active.key.toDouble();
        pressed = true;
        press = ((tNow - active.onSec) / 0.05).clamp(0.0, 1.0);
      } else if (next != null) {
        final dist = prev == null ? 0 : (next.key - prev.key).abs();
        final lead = (0.25 + 0.012 * dist).clamp(0.25, 0.6);
        var start = next.onSec - lead;
        if (prev != null && prev.offSec > start) start = prev.offSec;
        final span = next.onSec - start;
        final raw =
            span <= 1e-9 ? 1.0 : ((tNow - start) / span).clamp(0.0, 1.0);
        final eased = _easeInOutCubic(raw);
        if (prev != null) {
          final dtOff = tNow - prev.offSec;
          press = (1.0 - dtOff / 0.08).clamp(0.0, 1.0);
          if (dtOff < 0.85 || next.onSec - tNow <= lead + 0.25) {
            key = prev.key + (next.key - prev.key) * eased;
          }
        } else if (next.onSec - tNow <= lead + 0.25) {
          key = next.key.toDouble();
        }
      } else if (prev != null) {
        final dtOff = tNow - prev.offSec;
        press = (1.0 - dtOff / 0.08).clamp(0.0, 1.0);
        if (dtOff < 0.85) key = prev.key.toDouble();
      }

      if (key != null) {
        sum += key;
        cnt++;
      }
      fingers.add(FingerPose(key, pressed, press));
    }

    if (cnt == 0) {
      final first = kfs.first;
      return HandPose(fingers, first.wristX);
    }
    return HandPose(fingers, sum / cnt);
  }

  /// 直接以连续秒 [tNow] 解算完整的 56-float 3D 骨骼姿态写入 [out]。
  bool solveAtSeconds({
    required double tNow,
    required Hand hand,
    required double kbHeightWk,
    required Float32List out,
  }) {
    final kfs = _keyframes[hand]!;
    if (kfs.isEmpty) return false;

    assert(out.length >= kHand3dPoseFloats);
    out.fillRange(0, kHand3dPoseFloats, 0.0);

    final isLeft = hand == Hand.left;
    final handScaleY = hand3dScaleY(kbHeightWk);

    // 1) 关键帧连续轨迹：手腕位移、黑键纵深、张开跨度、前臂滚转、腕部吸震与提腕呼吸
    final idx = _lastKeyframeAtOrBefore(kfs, tNow);
    double wristX;
    double blackFactor;
    double targetSpanWk;
    double desiredTipYNorm;
    double refTipLocalY;
    double baseRoll;
    var leapArcZ = 0.0;
    var leapRoll = 0.0;
    var weightDipZ = 0.0;
    var phraseFloatZ = 0.0;
    var approachBlend = 0.0;
    _HandKeyframe? nextKf;

    if (idx < 0) {
      final first = kfs.first;
      wristX = first.wristX;
      blackFactor = first.blackFactor;
      targetSpanWk = first.poisedSpanWk;
      desiredTipYNorm = first.desiredTipYNorm;
      refTipLocalY = first.refTipLocalY;
      baseRoll = first.rollBias * 0.08;
      nextKf = first;
      approachBlend = 1.0;
    } else if (idx >= kfs.length - 1) {
      final last = kfs.last;
      final dtSinceRel = math.max(0.0, tNow - last.tRelease);
      // 乐句结束：手型缓慢放松而非瞬间重置（τ ≈ 0.75s），并带轻柔提腕呼吸
      final memDecay = math.exp(-dtSinceRel / 0.75);
      wristX = last.wristX;
      blackFactor = last.blackFactor * (0.4 + 0.6 * memDecay);
      targetSpanWk = last.poisedSpanWk * memDecay;
      desiredTipYNorm =
          0.28 + (last.desiredTipYNorm - 0.28) * (0.4 + 0.6 * memDecay);
      refTipLocalY = 5.6 + (last.refTipLocalY - 5.6) * (0.4 + 0.6 * memDecay);
      baseRoll = last.rollBias * 0.11 * memDecay;
      weightDipZ = _strikeWeightDip(tNow - last.tOn, last.velocity);
      if (dtSinceRel > 0.03 && dtSinceRel < 0.75) {
        final u = ((dtSinceRel - 0.03) / 0.72).clamp(0.0, 1.0);
        phraseFloatZ = math.sin(math.pi * u) * 0.22;
      }
    } else {
      final a = kfs[idx];
      final b = kfs[idx + 1];
      nextKf = b;
      final spanAB = math.max(1e-4, b.tOn - a.tOn);
      final dx = b.wristX - a.wristX;
      final leapDist = dx.abs();

      final glideDur = (0.09 + 0.018 * leapDist).clamp(0.09, 0.46);
      final attackHold = math.min(0.042, spanAB * 0.22);
      final earliestLaunch = a.tOn + attackHold;

      final minTravel = math.min(spanAB * 0.78, 0.075 + 0.014 * leapDist);
      final latestLaunch = b.tOn - minTravel;

      final idealLaunch = b.tOn - glideDur;
      final releaseGuided = math.max(a.tRelease, idealLaunch);
      final tDepart = math.max(
        earliestLaunch,
        math.min(releaseGuided, latestLaunch),
      );

      final travelDur = math.max(1e-4, b.tOn - tDepart);
      final u = ((tNow - tDepart) / travelDur).clamp(0.0, 1.0);
      final s = _easeInOutCubic(u);

      wristX = a.wristX + dx * s;
      blackFactor = a.blackFactor + (b.blackFactor - a.blackFactor) * s;
      // 休止较长时在等待段缓慢向放松态衰减，快接近 B 时再平滑展开到 B 的跨度
      final restGap = b.tOn - a.tRelease;
      final aSpanNow = (restGap > 0.50 && tNow > a.tRelease)
          ? a.poisedSpanWk * math.exp(-(tNow - a.tRelease) / 0.65)
          : a.poisedSpanWk;
      targetSpanWk = aSpanNow + (b.poisedSpanWk - aSpanNow) * s;
      desiredTipYNorm =
          a.desiredTipYNorm + (b.desiredTipYNorm - a.desiredTipYNorm) * s;
      refTipLocalY = a.refTipLocalY + (b.refTipLocalY - a.refTipLocalY) * s;

      // 前臂旋前/旋后滚转波：随主弹指在 1..5 间切换连续滚动
      baseRoll = (a.rollBias + (b.rollBias - a.rollBias) * s) * 0.13;
      approachBlend = s;

      // 击键瞬间腕部重力吸震（力度越大下沉感越真切）
      weightDipZ = _strikeWeightDip(tNow - a.tOn, a.velocity);

      // 乐句休止 (> 0.35s) 时的优雅提腕呼吸（起止均为 sin(0)=sin(π)=0，严格 C⁰/C¹ 连续）
      if (restGap > 0.35 && tNow > a.tRelease) {
        final avail = math.max(0.08, (tDepart + 0.08) - a.tRelease);
        final floatDur = math.min(0.55, avail);
        final fu = ((tNow - a.tRelease) / floatDur).clamp(0.0, 1.0);
        phraseFloatZ = math.sin(math.pi * fu) * 0.20;
      }

      // 大跳（> 2.5 白键）附加抛物线抬手弧与侧倾动量
      if (leapDist > 2.5) {
        final arcShape = math.sin(math.pi * u);
        leapArcZ = arcShape * ((leapDist - 2.5) * 0.085).clamp(0.0, 1.25);
        leapRoll =
            arcShape * dx.sign * ((leapDist - 2.5) * 0.020).clamp(0.0, 0.18);
      }
    }

    // 2) 五指独立“姿态记忆 + 协同预备 + 击键前微抬”解算
    final handBuckets = _buckets[hand]!;
    final fingerPress = List<double>.filled(6, 0.0);
    final fingerPreLift = List<double>.filled(6, 0.0);
    final fingerBlack = List<double>.filled(6, blackFactor);
    final fingerWx = List<double?>.filled(6, null);
    final fingerRetention = List<double>.filled(6, 0.0);
    final fingerActiveReach = List<double>.filled(6, 0.0);
    final fingerFkWeight = List<double>.filled(6, 0.0);

    // 离键大跳腾空段平滑淡出 FK 腕部拉扯，落地前平滑恢复 100% 精准校准
    final groundFactor = 1.0 - _smoothstep((leapArcZ - 0.12) / 0.35);
    final preOpenEst = ((targetSpanWk - 4.6) / 2.6).clamp(0.0, 1.0);
    final reachFull = 2.6 + 1.1 * preOpenEst;

    var activePressSum = 0.0;

    for (var f = 1; f <= 5; f++) {
      final signedRest = isLeft ? -_kRestTipX[f] : _kRestTipX[f];
      final restWx = wristX + signedRest;

      final list = handBuckets[f];
      var press = 0.0;
      var preLift = 0.0;
      double? targetWx;
      var weight = 0.0;
      var fkW = 0.0;
      var bk = blackFactor;

      if (list.isNotEmpty) {
        final lo = _upperBound(list, tNow);
        final prev = lo > 0 ? list[lo - 1] : null;
        final next = lo < list.length ? list[lo] : null;
        final active = (prev != null && prev.offSec > tNow) ? prev : null;

        if (active != null) {
          press = ((tNow - active.onSec) / 0.042).clamp(0.0, 1.0);
          final distFromRest = (active.wx - restWx).abs();
          // 大跳起飞时随距手腕变远平滑松脱（与松键后的 reachMask 完全同公式，边界零跳变）
          final reachMask = _smoothstep(1.0 - (distFromRest - reachFull) / 2.2);
          targetWx = active.wx;
          weight = reachMask;
          fkW = reachMask;
          bk = active.black;
          fingerRetention[f] = reachMask;
          fingerActiveReach[f] = reachMask * math.max(press, 0.25);
        } else {
          // A) 姿态记忆（Posture Memory）：刚弹完的手指不会在 85ms 内瞬间弹回标准姿，
          //    而是平滑停留在刚弹过的位置附近（τ = 0.55s 缓慢衰减，且限制在手腕舒适生理范围内）。
          double? memWx;
          var memW = 0.0;
          if (prev != null) {
            final dtOff = tNow - prev.offSec;
            final distFromRest = (prev.wx - restWx).abs();
            final reachMask =
                _smoothstep(1.0 - (distFromRest - reachFull) / 2.2);
            if (dtOff < 0.095) {
              final releaseFade = (1.0 - dtOff / 0.095).clamp(0.0, 1.0);
              final peakPress =
                  ((prev.offSec - prev.onSec) / 0.042).clamp(0.0, 1.0);
              press = peakPress * releaseFade;
              fkW = releaseFade * reachMask;
            }
            if (dtOff < 1.60) {
              memW = math.exp(-dtOff / 0.55) * reachMask;
              if (memW > 0.02) {
                memWx = prev.wx;
                bk = prev.black;
                fingerRetention[f] = memW;
              }
            }
          }

          // B) 单指独立协同预备（Co-articulation）：前瞻本手指自己的下一个音（最多提前 0.48s），
          //    在起音前平滑向目标键滑移，并在最后 ~120ms 微微起指准备发力！
          double? antWx;
          var antW = 0.0;
          if (next != null) {
            final dtToNext = next.onSec - tNow;
            final dist = prev == null ? 2.0 : (next.wx - prev.wx).abs();
            final lead = (0.24 + 0.03 * dist).clamp(0.24, 0.48);
            if (dtToNext <= lead) {
              final rawT = (1.0 - dtToNext / lead).clamp(0.0, 1.0);
              final distNext = (next.wx - restWx).abs();
              final nextReach = _smoothstep(1.0 - (distNext - reachFull) / 2.4);
              antW = _easeInOutCubic(rawT) * nextReach;
              if (antW > 1e-4) {
                antWx = next.wx;
                bk = bk + (next.black - bk) * antW;
              }
              // 击键前 140ms~15ms 轻轻抬指蓄力，像真人准备落键
              if (dtToNext < 0.14 && dtToNext > 0.015) {
                final lu = ((0.14 - dtToNext) / 0.125).clamp(0.0, 1.0);
                preLift = math.sin(math.pi * lu) * (0.55 + 0.45 * next.vel);
              }
            }
          }

          // 融合记忆位置与预备位置（两者连续过渡，绝无跳变）
          if (memWx != null && antWx != null) {
            targetWx = memWx + (antWx - memWx) * antW;
            weight = math.max(memW, antW);
          } else if (antWx != null) {
            targetWx = antWx;
            weight = antW;
          } else if (memWx != null) {
            targetWx = memWx;
            weight = memW;
          }
        }
      }

      // 若该手指将在下一关键帧 B 弹奏，在进入生理可达范围后无缝接管到落键点
      final nextTargetWx = nextKf?.fingerKeys[f];
      if (nextTargetWx != null && approachBlend > 0.0) {
        final distNext = (nextTargetWx - restWx).abs();
        final nextReach = _smoothstep(1.0 - (distNext - reachFull) / 2.4);
        final appW = approachBlend * nextReach;
        if (appW > 1e-4) {
          if (targetWx == null) {
            targetWx = nextTargetWx;
            weight = appW;
          } else {
            targetWx = targetWx + (nextTargetWx - targetWx) * appW;
            weight = math.max(weight, appW);
          }
          fkW = math.max(fkW, appW);
        }
      }

      fingerPress[f] = press;
      fingerPreLift[f] = preLift;
      fingerBlack[f] = bk;
      fingerFkWeight[f] = fkW * groundFactor;
      activePressSum += press;

      if (targetWx != null && weight > 1e-4) {
        fingerWx[f] = restWx + (targetWx - restWx) * weight;
      } else {
        fingerWx[f] = restWx;
      }
    }

    // 实时跨度：结合关键帧语境包络与同时按住的可达双指跨度（平滑加权，大跳绝不突变）
    var liveSpanWk = 0.0;
    for (var i = 1; i <= 5; i++) {
      if (fingerActiveReach[i] <= 1e-4) continue;
      for (var j = i + 1; j <= 5; j++) {
        final pairW = math.min(fingerActiveReach[i], fingerActiveReach[j]);
        if (pairW <= 1e-4) continue;
        final span = (fingerWx[i]! - fingerWx[j]!).abs() * pairW;
        if (span > liveSpanWk) liveSpanWk = span;
      }
    }
    final effectiveSpanWk = math.max(targetSpanWk, liveSpanWk);
    final spread = ((effectiveSpanWk - 4.6) / 2.6).clamp(0.0, 1.35);
    final handScaleX =
        effectiveSpanWk > 7.6 ? (effectiveSpanWk / 7.6).clamp(1.0, 1.32) : 1.0;

    // 3) 检测穿指（Thumb-under）
    var thumbUnder = 0.0;
    if (spread < 0.35) {
      final wxThumb = fingerWx[1]!;
      final wxIndex = fingerWx[2]!;
      final cross = isLeft ? (wxIndex - wxThumb) : (wxThumb - wxIndex);
      if (cross > -0.25) {
        thumbUnder = ((cross + 0.25) / 1.8).clamp(0.0, 1.0) * (1.0 - spread);
      }
    }

    // 4) 肌腱联动（Tendon Coupling）：3-4-5 指间真实解剖耦合，让闲置手指随主弹指呼吸起伏
    final coupledPress = List<double>.filled(6, 0.0);
    for (var f = 1; f <= 5; f++) {
      var c = fingerPress[f];
      if (f == 2) c = math.max(c, fingerPress[3] * 0.14);
      if (f == 3) {
        c = math.max(c, fingerPress[2] * 0.12);
        c = math.max(c, fingerPress[4] * 0.24);
      }
      if (f == 4) {
        c = math.max(c, fingerPress[3] * 0.24);
        c = math.max(c, fingerPress[5] * 0.26);
      }
      if (f == 5) c = math.max(c, fingerPress[4] * 0.24);
      coupledPress[f] = c;
    }

    // 5) 写入手腕世界坐标与灵动姿态（吸震下沉 + 乐句提腕 + 前臂滚转波）
    final targetTipY = kbHeightWk * desiredTipYNorm;
    final wristY = targetTipY - refTipLocalY * handScaleY;
    final wristZ = 0.22 +
        0.16 * blackFactor +
        0.22 * thumbUnder +
        leapArcZ +
        phraseFloatZ -
        weightDipZ -
        0.12 * spread.clamp(0.0, 1.0);
    final wristPitch = 0.06 +
        0.045 * activePressSum.clamp(0.0, 1.5) +
        weightDipZ * 0.35 -
        phraseFloatZ * 0.30 -
        leapArcZ * 0.10 -
        0.05 * spread.clamp(0.0, 1.0);
    final wristYaw = (isLeft ? 1.0 : -1.0) * (0.04 * thumbUnder);
    final wristRoll = baseRoll +
        (fingerPress[5] - fingerPress[1]) * 0.06 * (isLeft ? -1.0 : 1.0) +
        leapRoll;

    out[0] = wristX;
    out[1] = wristY;
    out[2] = wristZ;
    out[3] = wristPitch;
    out[4] = wristYaw;
    out[5] = wristRoll;
    out[6] = handScaleX;
    out[7] = isLeft ? 1.0 : 0.0;

    // 6) 五指 3 关节解析 IK + 精确 FK 指尖 (X, Y) 双轴闭环校准
    var errXSum = 0.0;
    var errYSum = 0.0;
    var errWeight = 0.0;
    var maxBlackForwardNeeded = -double.infinity;
    var blackNeedWeight = 0.0;
    final openT = spread.clamp(0.0, 1.0);

    for (var f = 1; f <= 5; f++) {
      final rawPress = fingerPress[f].clamp(0.0, 1.0);
      final press = _easeOutCubic(rawPress);
      // 非主弹指使用肌腱联动后的柔和弯曲，避免像木头一样纹丝不动
      final symp = math.max(0.0, coupledPress[f] - rawPress);
      final preLift = fingerPreLift[f];
      final bk = fingerBlack[f];

      final depth = press * (1.0 - 0.25 * bk);
      final curlScale = 1.0 - 0.72 * openT;
      final idleBias = _kIdleCurlBias[f];
      // 刚弹完处于姿态记忆中的手指略保持柔和低姿，不再瞬间弹高归位
      final memSoft = fingerRetention[f] * (1.0 - press) * 0.06;

      final double flex1;
      final double flex2;
      final double flex3;
      var twist1 = 0.0;

      if (f == 1) {
        flex1 = (0.02 + 0.15 * depth + memSoft * 0.6 - 0.05 * preLift) *
                (1.0 - 0.75 * openT) +
            0.16 * thumbUnder;
        flex2 = (0.02 + 0.08 * depth + memSoft * 0.4) * (1.0 - 0.80 * openT) +
            0.08 * thumbUnder;
        flex3 = (0.01 + 0.05 * depth) * (1.0 - 0.82 * openT);
        twist1 = (0.06 + 0.10 * thumbUnder) * (1.0 - 0.60 * openT);
      } else if (f == 5) {
        final restLift = (1.0 - press) *
            (0.05 + 0.04 * thumbUnder + 0.04 * leapArcZ + 0.09 * preLift);
        flex1 = ((0.05 * idleBias - restLift) +
                0.20 * depth +
                0.10 * symp +
                memSoft * 0.7) *
            (1.0 - 0.75 * openT);
        flex2 = (0.06 * idleBias + 0.11 * depth + 0.06 * symp - 0.04 * bk) *
            (1.0 - 0.80 * openT);
        flex3 = (0.03 * idleBias + 0.05 * depth + 0.04 * symp) *
            (1.0 - 0.82 * openT);
      } else {
        final restLift = (1.0 - press) *
            (0.06 + 0.04 * thumbUnder + 0.04 * leapArcZ + 0.10 * preLift);
        flex1 = ((0.05 * idleBias - restLift) +
                0.20 * depth +
                0.10 * symp +
                memSoft * 0.7) *
            curlScale;
        flex2 = (0.06 * idleBias + 0.11 * depth + 0.06 * symp - 0.04 * bk) *
            curlScale;
        flex3 = (0.03 * idleBias + 0.05 * depth + 0.04 * symp) * curlScale;
      }

      final wx = fingerWx[f]!;
      final localTargetX =
          (isLeft ? (wristX - wx) : (wx - wristX)) / handScaleX;
      final splay = _solveFingerSplayForTargetX(
        finger: f,
        targetLocalX: localTargetX,
        flex1: flex1,
        flex2: flex2,
        flex3: flex3,
        twist1: twist1,
        spread: spread,
      );

      final baseSlot = 1 + (f - 1) * 3;
      _setBone(out, baseSlot + 0, flex1, splay, twist1);
      _setBone(out, baseSlot + 1, flex2, 0.0, 0.0);
      _setBone(out, baseSlot + 2, flex3, 0.0, 0.0);

      // 精确 FK 校准：确保任何按压或即将落键的手指（含黑白键与八度）精准对齐高亮键，
      // 并在离键起飞/落键边界保持 C¹ 连续（无瞬移）
      final w = fingerFkWeight[f];
      if (w > 1e-4) {
        final tip = evalFingertipWorldXY(
          pose: out,
          finger: f,
          scaleY: handScaleY,
        );
        errXSum += (wx - tip.$1) * w;
        final wantY = kbHeightWk * (0.27 + 0.35 * bk);
        errYSum += (wantY - tip.$2) * w;
        errWeight += w;

        if (bk > 0.5) {
          final need = kbHeightWk * 0.58 - tip.$2;
          if (need > maxBlackForwardNeeded) maxBlackForwardNeeded = need;
          if (w > blackNeedWeight) blackNeedWeight = w;
        }
      }
    }

    if (errWeight > 1e-4) {
      final blend = _smoothstep(errWeight / 0.30);
      out[0] += ((errXSum / errWeight) * blend).clamp(-1.8, 1.8);
      var dy = (errYSum / errWeight) * blend;
      if (blackNeedWeight > 1e-4 && maxBlackForwardNeeded > dy) {
        final bBlend = _smoothstep(blackNeedWeight / 0.30);
        dy = math.max(dy, maxBlackForwardNeeded * bBlend);
      }
      out[1] += dy.clamp(-2.5, 3.2);
    }

    return true;
  }

  /// 击键后的腕部重力吸震脉冲（0..0.18s 内下沉再回弹，振幅正比于 MIDI 力度）。
  static double _strikeWeightDip(double dtOn, double vel) {
    if (dtOn <= 0.0 || dtOn >= 0.20) return 0.0;
    final u = dtOn / 0.20;
    return vel * 0.16 * math.sin(math.pi * u) * math.exp(-1.8 * u);
  }

  static int _upperBound(List<_TimedNote> list, double t) {
    var lo = 0;
    var hi = list.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (list[mid].onSec <= t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  static int _lastKeyframeAtOrBefore(List<_HandKeyframe> kfs, double t) {
    var lo = 0;
    var hi = kfs.length;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (kfs[mid].tOn <= t) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }
}

/// 将连续 MIDI 键号换算为白键坐标（0..52），与 [WaterfallConfig.keySpan] 严格对齐。
double midiKeyToWhiteKeyX(double key, WaterfallConfig config) {
  final lo = key.floor();
  final hi = key.ceil();
  double single(int k) {
    final wb = config.whiteKeysBefore(k).toDouble();
    return WaterfallConfig.isBlackPitch(k) ? wb : wb + 0.5;
  }

  if (lo == hi) return single(lo);
  final t = key - lo;
  return single(lo) * (1.0 - t) + single(hi) * t;
}

/// 判断连续键号附近的黑键权重（0 = 纯白键，1 = 纯黑键），用于手指前探/抬高平滑过渡。
double blackKeyBlend(double key) {
  final lo = key.floor();
  final hi = key.ceil();
  final bLo = WaterfallConfig.isBlackPitch(lo) ? 1.0 : 0.0;
  if (lo == hi) return bLo;
  final bHi = WaterfallConfig.isBlackPitch(hi) ? 1.0 : 0.0;
  final t = key - lo;
  return bLo * (1.0 - t) + bHi * t;
}

/// 从静态 [HandPose] 直接解算 56-float 3D 骨骼姿态（供无时间轴单测/冒烟工具使用）。
void solveHandPose3D({
  required HandPose pose,
  required Hand hand,
  required WaterfallConfig config,
  required double kbHeightWk,
  required Float32List out,
}) {
  assert(out.length >= kHand3dPoseFloats);
  out.fillRange(0, kHand3dPoseFloats, 0.0);

  final isLeft = hand == Hand.left;
  final fingerWx = List<double?>.filled(6, null);
  var wristXSum = 0.0;
  var wristXWeight = 0.0;
  var blackSum = 0.0;
  var blackWeight = 0.0;
  var activePressSum = 0.0;
  var thumbPress = 0.0;
  var pinkyPress = 0.0;
  var minWx = double.infinity;
  var maxWx = double.negativeInfinity;
  var activeCount = 0;

  for (var f = 1; f <= 5; f++) {
    final fp = pose.fingers[f];
    if (fp.key == null) continue;
    final wx = midiKeyToWhiteKeyX(fp.key!, config);
    fingerWx[f] = wx;
    if (wx < minWx) minWx = wx;
    if (wx > maxWx) maxWx = wx;
    activeCount++;
    final signedRest = isLeft ? -_kRestTipX[f] : _kRestTipX[f];
    final w = fp.pressed ? 2.2 : (0.7 + fp.press);
    wristXSum += (wx - signedRest) * w;
    wristXWeight += w;

    final bk = blackKeyBlend(fp.key!);
    blackSum += bk * w;
    blackWeight += w;

    activePressSum += fp.press;
    if (f == 1) thumbPress = fp.press;
    if (f == 5) pinkyPress = fp.press;
  }

  final effectiveSpanWk = activeCount > 1 ? (maxWx - minWx) : 0.0;
  final spread = ((effectiveSpanWk - 4.6) / 2.6).clamp(0.0, 1.35);
  final openT = spread.clamp(0.0, 1.0);
  final handScaleX =
      effectiveSpanWk > 7.6 ? (effectiveSpanWk / 7.6).clamp(1.0, 1.32) : 1.0;

  final wristX = wristXWeight > 1e-6
      ? wristXSum / wristXWeight
      : midiKeyToWhiteKeyX(pose.anchorKey, config);
  final blackFactor = blackWeight > 1e-6 ? (blackSum / blackWeight) : 0.0;

  var thumbUnder = 0.0;
  if (spread < 0.35) {
    final wxThumb = fingerWx[1];
    final wxIndex = fingerWx[2];
    final wxMiddle = fingerWx[3];
    if (wxThumb != null && (wxIndex != null || wxMiddle != null)) {
      final ref = wxIndex ?? wxMiddle!;
      final cross = isLeft ? (ref - wxThumb) : (wxThumb - ref);
      if (cross > -0.25) {
        thumbUnder = ((cross + 0.25) / 1.8).clamp(0.0, 1.0) * (1.0 - spread);
      }
    }
  }

  final handScaleY = hand3dScaleY(kbHeightWk);
  final targetMiddleY = kbHeightWk * (0.34 + 0.32 * blackFactor - 0.05 * openT);
  final wristY = targetMiddleY - 6.05 * handScaleY;
  final wristZ = 0.22 + 0.16 * blackFactor + 0.22 * thumbUnder - 0.12 * openT;

  final wristPitch =
      0.06 + 0.04 * activePressSum.clamp(0.0, 1.5) - 0.05 * openT;
  final wristYaw = (isLeft ? 1.0 : -1.0) * (0.04 * thumbUnder);
  final wristRoll = (pinkyPress - thumbPress) * 0.07 * (isLeft ? -1.0 : 1.0);

  out[0] = wristX;
  out[1] = wristY;
  out[2] = wristZ;
  out[3] = wristPitch;
  out[4] = wristYaw;
  out[5] = wristRoll;
  out[6] = handScaleX;
  out[7] = isLeft ? 1.0 : 0.0;

  for (var f = 1; f <= 5; f++) {
    final fp = pose.fingers[f];
    final press = _easeOutCubic(fp.press.clamp(0.0, 1.0));
    final bk = fp.key != null ? blackKeyBlend(fp.key!) : 0.0;

    final depth = press * (1.0 - 0.25 * bk);
    final curlScale = 1.0 - 0.72 * openT;
    final idleBias = _kIdleCurlBias[f];
    final double flex1;
    final double flex2;
    final double flex3;
    var twist1 = 0.0;

    if (f == 1) {
      flex1 = (0.02 + 0.15 * depth) * (1.0 - 0.75 * openT) + 0.16 * thumbUnder;
      flex2 = (0.02 + 0.08 * depth) * (1.0 - 0.80 * openT) + 0.08 * thumbUnder;
      flex3 = (0.01 + 0.05 * depth) * (1.0 - 0.82 * openT);
      twist1 = (0.06 + 0.10 * thumbUnder) * (1.0 - 0.60 * openT);
    } else if (f == 5) {
      final restLift = (1.0 - press) * (0.05 + 0.04 * thumbUnder);
      flex1 =
          ((0.05 * idleBias - restLift) + 0.20 * depth) * (1.0 - 0.75 * openT);
      flex2 =
          (0.06 * idleBias + 0.11 * depth - 0.04 * bk) * (1.0 - 0.80 * openT);
      flex3 = (0.03 * idleBias + 0.05 * depth) * (1.0 - 0.82 * openT);
    } else {
      final restLift = (1.0 - press) * (0.06 + 0.04 * thumbUnder);
      flex1 = ((0.05 * idleBias - restLift) + 0.20 * depth) * curlScale;
      flex2 = (0.06 * idleBias + 0.11 * depth - 0.04 * bk) * curlScale;
      flex3 = (0.03 * idleBias + 0.05 * depth) * curlScale;
    }

    var splay = 0.0;
    final wx = fingerWx[f];
    if (wx != null) {
      final localTargetX =
          (isLeft ? (wristX - wx) : (wx - wristX)) / handScaleX;
      splay = _solveFingerSplayForTargetX(
        finger: f,
        targetLocalX: localTargetX,
        flex1: flex1,
        flex2: flex2,
        flex3: flex3,
        twist1: twist1,
        spread: spread,
      );
    }

    final baseSlot = 1 + (f - 1) * 3;
    _setBone(out, baseSlot + 0, flex1, splay, twist1);
    _setBone(out, baseSlot + 1, flex2, 0.0, 0.0);
    _setBone(out, baseSlot + 2, flex3, 0.0, 0.0);
  }
}

/// 用与 `mw_hand3d.c` 完全一致的 3 节指骨前向运动学，反解使指尖精准命中 [targetLocalX] 的 splay 角。
double _solveFingerSplayForTargetX({
  required int finger,
  required double targetLocalX,
  required double flex1,
  required double flex2,
  required double flex3,
  required double twist1,
  double spread = 0.0,
}) {
  final v0 = _evalFingerOffsetLocal(
    finger: finger,
    flex1: flex1,
    flex2: flex2,
    flex3: flex3,
    splay1: 0.0,
    twist1: twist1,
  );
  final wantX = targetLocalX - _kMcpX[finger];
  final r = math.sqrt(v0.$1 * v0.$1 + v0.$2 * v0.$2);
  if (r < 1e-4) return 0.0;
  final phi = math.atan2(v0.$1, v0.$2);
  final sinVal = (wantX / r).clamp(-0.985, 0.985);
  final splay = phi - math.asin(sinVal);
  final openT = spread.clamp(0.0, 1.0);
  final maxSplay = switch (finger) {
    1 => 0.62 + 0.70 * openT,
    4 => 0.42 + 0.45 * openT,
    5 => 0.42 + 0.73 * openT,
    _ => 0.42 + 0.30 * openT,
  };
  return splay.clamp(-maxSplay, maxSplay);
}

/// 计算单指在模型局部空间中相对 MCP 的指尖位移（严格对齐 `mw_hand3d.c` 的 `Rz*Ry*Rx`）。
(double, double, double) _evalFingerOffsetLocal({
  required int finger,
  required double flex1,
  required double flex2,
  required double flex3,
  required double splay1,
  required double twist1,
}) {
  final s3 = _rotEuler(
    _kSegDx[finger][2],
    _kSegDy[finger][2],
    _kSegDz[finger][2],
    flex3,
    0.0,
    0.0,
  );
  final s2 = _rotEuler(
    _kSegDx[finger][1] + s3.$1,
    _kSegDy[finger][1] + s3.$2,
    _kSegDz[finger][1] + s3.$3,
    flex2,
    0.0,
    0.0,
  );
  return _rotEuler(
    _kSegDx[finger][0] + s2.$1,
    _kSegDy[finger][0] + s2.$2,
    _kSegDz[finger][0] + s2.$3,
    flex1,
    splay1,
    twist1,
  );
}

/// 精确计算 [pose] 中第 [finger]（1..5）指尖在世界白键坐标系中的 (X, Y) 坐标（与 `mw_hand3d.c` 完全一致）。
(double, double) evalFingertipWorldXY({
  required Float32List pose,
  required int finger,
  required double scaleY,
}) {
  final baseSlot = 1 + (finger - 1) * 3;
  final i1 = 8 + baseSlot * 3;
  final i2 = 8 + (baseSlot + 1) * 3;
  final i3 = 8 + (baseSlot + 2) * 3;

  final off = _evalFingerOffsetLocal(
    finger: finger,
    flex1: pose[i1],
    flex2: pose[i2],
    flex3: pose[i3],
    splay1: pose[i1 + 1],
    twist1: pose[i1 + 2],
  );
  final lx = _kMcpX[finger] + off.$1;
  final ly = _kMcpY[finger] + off.$2;
  final lz = _kMcpZ[finger] + off.$3;

  final scaleX = pose[6] > 0.01 ? pose[6] : 1.0;
  final mirror = pose[7] > 0.5;
  final sx = mirror ? -scaleX : scaleX;

  final r = _rotEuler(
    lx * sx,
    ly * scaleY,
    lz * scaleX,
    pose[3],
    pose[4],
    pose[5],
  );
  return (pose[0] + r.$1, pose[1] + r.$2);
}

/// 精确计算 [pose] 中第 [finger]（1..5）指尖在世界白键坐标系中的 X 坐标（与 `mw_hand3d.c` 完全一致）。
double evalFingertipWorldX({
  required Float32List pose,
  required int finger,
  required double scaleY,
}) =>
    evalFingertipWorldXY(pose: pose, finger: finger, scaleY: scaleY).$1;

(double, double, double) _rotEuler(
  double x,
  double y,
  double z,
  double flexRx,
  double splayRz,
  double twistRy,
) {
  final ax = -flexRx;
  final ay = twistRy;
  final az = splayRz;
  final cx = math.cos(ax), sx = math.sin(ax);
  final cy = math.cos(ay), sy = math.sin(ay);
  final cz = math.cos(az), sz = math.sin(az);

  final rx = (cz * cy) * x +
      (cz * sy * sx - sz * cx) * y +
      (cz * sy * cx + sz * sx) * z;
  final ry = (sz * cy) * x +
      (sz * sy * sx + cz * cx) * y +
      (sz * sy * cx - cz * sx) * z;
  final rz = (-sy) * x + (cy * sx) * y + (cy * cx) * z;
  return (rx, ry, rz);
}

void _setBone(
    Float32List out, int slot, double flex, double splay, double twist) {
  final i = 8 + slot * 3;
  out[i + 0] = flex;
  out[i + 1] = splay;
  out[i + 2] = twist;
}

double _easeInOutCubic(double t) {
  if (t < 0.5) return 4 * t * t * t;
  final f = -2 * t + 2;
  return 1 - f * f * f / 2;
}

double _easeOutCubic(double t) {
  final f = 1 - t;
  return 1 - f * f * f;
}

double _smoothstep(double x) {
  final t = x.clamp(0.0, 1.0);
  return t * t * (3.0 - 2.0 * t);
}
