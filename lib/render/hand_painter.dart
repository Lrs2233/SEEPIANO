import 'dart:math' as math;
import 'dart:ui';

import 'package:midi_waterfall/core/document/song.dart';

import 'hand3d.dart';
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

/// 计算 [hand] 在 [nowTick] 的姿态。
///
/// 动态：
///  - 按下：起音后 50ms 内 press 0→1；
///  - 抬指：tickOff 后 80ms 内 press 1→0；
///  - 预备动作（lookahead）：每根手指在自己的下一音起音前按距离提前 0.25–0.6s，
///    用 easeInOutCubic 从上一键滑向下一键（像真人弹琴提前移指）；
///  - 只要该手有音符就一直有姿态（不再因长休止而消失）。
HandPose? handPoseAt(Song song, int nowTick, Hand hand) {
  final tempo = song.tempoMap;
  final tNow = tempo.tickToSeconds(nowTick);

  // 该手音符按手指分桶。
  final byFinger = <int, List<Note>>{};
  for (final n in song.notes) {
    if (n.hand != hand) continue;
    final f = n.finger;
    if (f == null || f < 1 || f > 5) continue;
    byFinger.putIfAbsent(f, () => <Note>[]).add(n);
  }
  for (final list in byFinger.values) {
    list.sort((a, b) {
      final c = a.tickOn.compareTo(b.tickOn);
      return c != 0 ? c : a.key.compareTo(b.key);
    });
  }

  final fingers = <FingerPose>[const FingerPose(null, false)];
  var sum = 0.0;
  var cnt = 0;

  for (var f = 1; f <= 5; f++) {
    final list = byFinger[f] ?? const <Note>[];
    // i = 第一个 tickOn > nowTick 的下标
    var i = 0;
    while (i < list.length && list[i].tickOn <= nowTick) {
      i++;
    }
    final prev = i > 0 ? list[i - 1] : null;
    final next = i < list.length ? list[i] : null;
    final active = (prev != null && prev.tickOff > nowTick) ? prev : null;

    double? key;
    var pressed = false;
    var press = 0.0;

    if (active != null) {
      key = active.key.toDouble();
      pressed = true;
      final dt = tNow - tempo.tickToSeconds(active.tickOn);
      press = (dt / 0.05).clamp(0.0, 1.0).toDouble();
    } else if (next != null) {
      // 预备动作：起音前按距离提前 lead 秒（0.25–0.6s）从上一键滑向下一键。
      final prevKey = prev?.key.toDouble();
      final tNext = tempo.tickToSeconds(next.tickOn);
      final dist = prev == null ? 0 : (next.key - prev.key).abs();
      final lead = (0.25 + 0.012 * dist).clamp(0.25, 0.6).toDouble();
      var start = tNext - lead;
      if (prev != null) {
        final tPrevOff = tempo.tickToSeconds(prev.tickOff);
        if (tPrevOff > start) start = tPrevOff;
      }
      final span = tNext - start;
      final raw = span <= 1e-9
          ? 1.0
          : ((tNow - start) / span).clamp(0.0, 1.0).toDouble();
      final eased = _easeInOutCubic(raw);
      if (prevKey == null) {
        key = next.key.toDouble();
      } else {
        key = prevKey + (next.key - prevKey) * eased;
      }
      if (prev != null) {
        final dt = tNow - tempo.tickToSeconds(prev.tickOff);
        press = (1.0 - dt / 0.08).clamp(0.0, 1.0).toDouble();
      }
    } else if (prev != null) {
      // 没有下一音了：停在最后一键，按抬起缓动。
      key = prev.key.toDouble();
      final dt = tNow - tempo.tickToSeconds(prev.tickOff);
      press = (1.0 - dt / 0.08).clamp(0.0, 1.0).toDouble();
    }

    if (key != null) {
      sum += key;
      cnt++;
    }
    fingers.add(FingerPose(key, pressed, press));
  }
  if (cnt == 0) return null;
  return HandPose(fingers, sum / cnt);
}

double _easeInOutCubic(double t) {
  if (t < 0.5) {
    return 4 * t * t * t;
  }
  final f = -2 * t + 2;
  return 1 - f * f * f / 2;
}

/// 把双手画到键盘区域上：带皮肤渐变 / 高光 / 投影 / 指甲的"写实感 2.5D"手。
/// 五指长度/粗细/倾斜各异，指根成弧；手掌含大鱼际鼓包 + 手腕。
/// 由 [WaterfallPainter] 每帧调用；与瀑布流共享同一个 nowTick。
/// 支持横向缩放/平移（[WaterfallConfig.zoom] / [WaterfallConfig.scrollKeys]）。
/// 委托给 hand3d.dart 的软件 3D 渲染（保留原签名，waterfall_painter 不用改）。
void paintHands(
  Canvas canvas,
  Size size,
  WaterfallConfig config,
  Song song,
  int nowTick, {
  required Color leftColor,
  required Color rightColor,
  Color? leftPalmColor,
  Color? rightPalmColor,
  bool showLeft = true,
  bool showRight = true,
}) {
  paintHands3D(
    canvas,
    size,
    config,
    song,
    nowTick,
    leftColor: leftColor,
    rightColor: rightColor,
    leftPalmColor: leftPalmColor,
    rightPalmColor: rightPalmColor,
    showLeft: showLeft,
    showRight: showRight,
  );
}

/// 给定 key 的中心 x 坐标（便于测试/复用）。
double keyCenterX(int key, WaterfallConfig config, double width) =>
    config.keyCenterX(key, width);

/// 常用缓动（指尖下压用）。
double easeOutCubic(double t) => 1 - math.pow(1 - t, 3).toDouble();
