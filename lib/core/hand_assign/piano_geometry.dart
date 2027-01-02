/// 真实钢琴键盘物理几何模型（严格单调递增，彻底消除旧版八度倒飞 Bug）。
///
/// 单位：白键宽度（`1.0 wk ≈ 23.5 mm`，1 个八度 = `7.0 wk ≈ 16.5 cm`）。
library;

/// 每个八度内 12 个半音中心相对于该八度 C 白键中心的横向偏移（单位：白键宽）。
/// 严格单调递增：C < C# < D < D# < E < F < F# < G < G# < A < A# < B < next C (7.0)。
const List<double> _kOctaveOffsetsWk = <double>[
  0.00, // C
  0.55, // C#
  1.00, // D
  1.45, // D#
  2.00, // E
  3.00, // F
  3.55, // F#
  4.00, // G
  4.50, // G#
  5.00, // A
  5.45, // A#
  6.00, // B
];

const List<bool> _kBlackByPc = <bool>[
  false, // C
  true, // C#
  false, // D
  true, // D#
  false, // E
  false, // F
  true, // F#
  false, // G
  true, // G#
  false, // A
  true, // A#
  false, // B
];

/// 白键物理宽度（cm）：标准三角钢琴 16.5 cm / 7。
const double kWhiteKeyWidthCm = 16.5 / 7.0;

/// 返回 MIDI 键号 [midiKey] 在物理键盘上的严格单调横向坐标（单位：白键宽度）。
double pianoKeyX(int midiKey) {
  final oct = midiKey ~/ 12;
  final pc = midiKey % 12;
  return oct * 7.0 + _kOctaveOffsetsWk[pc];
}

/// 返回 MIDI 键号 [midiKey] 的物理横向坐标（cm）。
double pianoKeyCm(int midiKey) => pianoKeyX(midiKey) * kWhiteKeyWidthCm;

/// 是否为黑键。
bool isBlackPianoKey(int midiKey) => _kBlackByPc[midiKey % 12];
