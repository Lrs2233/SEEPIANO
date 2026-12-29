/// 瀑布流可配置项（仅竖向布局：琴键横向置底，音符自上而下落入命中线）。
///
/// 音高轴采用**钢琴布局**：白键均分整宽平铺，黑键叠在白键交界处（宽 0.62 白键）。
/// 支持横向缩放 zoom / 平移 scrollKeys（scrollKeys 单位 = 白键宽度）。
library;

class WaterfallConfig {
  const WaterfallConfig({
    this.pixelsPerSecond = 150,
    this.firstKey = 21,
    this.lastKey = 108,
    this.keyboardFraction = 0.3,
    this.zoom = 1.0,
    this.scrollKeys = 0.0,
  });

  /// "下落速度"：时间轴的像素/秒（视觉缩放，不改变音频速度）。
  final double pixelsPerSecond;

  /// 显示音域（默认 A0..C8，88 键）。
  final int firstKey;
  final int lastKey;

  /// 键盘占窗口底部高度的比例；命中线 hitY = height × (1 − fraction)。
  final double keyboardFraction;

  /// 横向缩放（1 = 显示全部键；>1 = 放大，只显示一部分键，可左右拖）。
  final double zoom;

  /// 横向平移偏移（单位：白键宽度；范围 0 .. maxScrollKeys）。
  final double scrollKeys;

  int get keyCount => lastKey - firstKey + 1;

  /// 是否为黑键（按八度内的音级）。
  static bool isBlackPitch(int key) {
    final pc = key % 12;
    return pc == 1 || pc == 3 || pc == 6 || pc == 8 || pc == 10;
  }

  bool isBlackKey(int key) => isBlackPitch(key);

  /// [firstKey, key) 之间的白键数量。
  double whiteKeysBefore(int key) {
    var n = 0;
    for (var k = firstKey; k < key; k++) {
      if (!isBlackPitch(k)) n++;
    }
    return n.toDouble();
  }

  /// 白键总数（默认 A0..C8 → 52）。
  int get whiteKeyCount => whiteKeysBefore(lastKey + 1).toInt();

  /// 白键宽度（像素）：白键均分整宽 × zoom。
  double whiteKeyWidth(double viewportWidth) =>
      viewportWidth / whiteKeyCount * zoom;

  /// 平均（视觉参考）键宽：徽章大小等用途。
  double keyWidth(double viewportWidth) => viewportWidth / keyCount * zoom;

  double get visibleKeyCount => keyCount / zoom;

  /// 可滚动上限（单位：白键宽度）。
  double get maxScrollKeys => whiteKeyCount - whiteKeyCount / zoom;

  /// 该音高键的横向范围（viewport px，已含 zoom / scroll）。
  /// 白键：均分槽位；黑键：叠在相邻白键交界处、宽 0.62 白键、居中于交界。
  ({double left, double width}) keySpan(int key, double viewportWidth) {
    final w = whiteKeyWidth(viewportWidth);
    final scrollX = scrollKeys * w;
    final before = whiteKeysBefore(key);
    if (!isBlackPitch(key)) {
      return (left: before * w - scrollX, width: w);
    }
    final bw = w * 0.62;
    return (left: before * w - scrollX - bw / 2, width: bw);
  }

  /// key 中心 x。可为小数：在相邻键中心之间线性插值（手指预备动画用）。
  double keyCenterX(num key, double viewportWidth) {
    if (key is int) {
      final s = keySpan(key, viewportWidth);
      return s.left + s.width / 2;
    }
    final lo = key.floor();
    final f = key - lo;
    final a = keyCenterX(lo, viewportWidth);
    final b = keyCenterX(lo + 1, viewportWidth);
    return a * (1 - f) + b * f;
  }

  WaterfallConfig copyWith({
    double? pixelsPerSecond,
    int? firstKey,
    int? lastKey,
    double? keyboardFraction,
    double? zoom,
    double? scrollKeys,
  }) {
    return WaterfallConfig(
      pixelsPerSecond: pixelsPerSecond ?? this.pixelsPerSecond,
      firstKey: firstKey ?? this.firstKey,
      lastKey: lastKey ?? this.lastKey,
      keyboardFraction: keyboardFraction ?? this.keyboardFraction,
      zoom: zoom ?? this.zoom,
      scrollKeys: scrollKeys ?? this.scrollKeys,
    );
  }
}
