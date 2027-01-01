/// 练习模式的"和弦容差"：30ms 内的音符视为同一个和弦、一起弹。
///
/// 歌曲里同一和弦的音往往差几毫秒到几十毫秒（如 a 在 0.000s，b 在 0.022s），
/// 若按精确 tick 判定就会把 a、b 拆成两个先后卡点。这里用统一的 30ms 容差：
///   - 歌曲侧：相隔 <=30ms 的 tick 合并成同一个卡点（取组内最早的 tick）
///   - 输入侧：卡点触发前 30ms 内按下的键也算"已经弹对"
library;

/// 和弦容差（秒）。
const double kPracticeToleranceSeconds = 0.030;

/// 和弦容差（毫秒）——输入侧计时用。
const int kPracticeToleranceMs = 30;

/// 把按 tick 升序排列的 tick 列表按容差分成"卡点"。
/// 返回每个分组的起始 tick（= 该卡点的时刻）。
List<int> groupPracticeGateTicks(
  List<int> sortedTicks,
  double Function(int tick) tickToSeconds, {
  double tolerance = kPracticeToleranceSeconds,
}) {
  final gates = <int>[];
  for (final t in sortedTicks) {
    if (gates.isEmpty ||
        tickToSeconds(t) - tickToSeconds(gates.last) > tolerance) {
      gates.add(t);
    }
  }
  return gates;
}

/// [tick] 是否属于以 [gateStartTick] 为首的那个卡点分组（<=30ms 内）。
bool practiceTickInGate(
  int tick,
  int gateStartTick,
  double Function(int tick) tickToSeconds, {
  double tolerance = kPracticeToleranceSeconds,
}) {
  if (tick < gateStartTick) return false;
  return tickToSeconds(tick) - tickToSeconds(gateStartTick) <= tolerance;
}
