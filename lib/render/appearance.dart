import '../core/document/song.dart';

/// 一条音符配色规则（按顺序 first-match-wins）。
class NoteColorRule {
  const NoteColorRule({
    this.hand,
    this.track,
    this.minKey,
    this.maxKey,
    required this.color,
  });

  final String? hand; // 'left' / 'right' / null
  final int? track;
  final int? minKey;
  final int? maxKey;
  final int color; // 0xAARRGGBB

  bool get isEmpty =>
      hand == null && track == null && minKey == null && maxKey == null;

  bool matches(Note n) {
    if (hand != null && n.hand?.name != hand) return false;
    if (track != null && n.track != track) return false;
    if (minKey != null && n.key < minKey!) return false;
    if (maxKey != null && n.key > maxKey!) return false;
    return true;
  }

  String describe() {
    final parts = <String>[];
    if (hand == 'left') parts.add('左手');
    if (hand == 'right') parts.add('右手');
    if (track != null) parts.add('轨道 $track');
    if (minKey != null || maxKey != null) {
      parts.add('音高 ${minKey ?? 0}–${maxKey ?? 127}');
    }
    return parts.isEmpty ? '（空规则）' : parts.join(' · ');
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (hand != null) 'hand': hand,
        if (track != null) 'track': track,
        if (minKey != null) 'minKey': minKey,
        if (maxKey != null) 'maxKey': maxKey,
        'color': color,
      };

  factory NoteColorRule.fromJson(Map<String, dynamic> j) => NoteColorRule(
        hand: j['hand'] as String?,
        track: (j['track'] as num?)?.toInt(),
        minKey: (j['minKey'] as num?)?.toInt(),
        maxKey: (j['maxKey'] as num?)?.toInt(),
        color: (j['color'] as num?)?.toInt() ?? 0xFF42A5F5,
      );
}

/// 音符外观设置：配色规则 + 特效开关 + 图片填充 + 自动降级。
class AppearanceConfig {
  const AppearanceConfig({
    this.rules = const <NoteColorRule>[],
    this.glow = true,
    this.glowStrength = 1.0,
    this.imagePath = '',
    this.imageOpacity = 0.55,
    this.autoDegrade = true,
  });

  final List<NoteColorRule> rules;

  /// 光晕特效开关（性能不足时可自动降级关闭）。
  final bool glow;

  /// 光晕强度倍率：0.5（现在的一半）… 3.0（现在的三倍），1.0 = 现在的效果。
  final double glowStrength;

  /// 音符块填充图片（空 = 纯色）。
  final String imagePath;
  final double imageOpacity;

  /// 性能不足时自动降级特效。
  final bool autoDegrade;

  /// 规则颜色（int 0xAARRGGBB）；没匹配上返回 null → 使用默认轨道调色板。
  int? colorFor(Note n) {
    for (final r in rules) {
      if (r.matches(n)) return r.color;
    }
    return null;
  }

  AppearanceConfig copyWith({
    List<NoteColorRule>? rules,
    bool? glow,
    double? glowStrength,
    String? imagePath,
    double? imageOpacity,
    bool? autoDegrade,
  }) {
    return AppearanceConfig(
      rules: rules ?? this.rules,
      glow: glow ?? this.glow,
      glowStrength: glowStrength ?? this.glowStrength,
      imagePath: imagePath ?? this.imagePath,
      imageOpacity: imageOpacity ?? this.imageOpacity,
      autoDegrade: autoDegrade ?? this.autoDegrade,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'rules': <Map<String, dynamic>>[for (final r in rules) r.toJson()],
        'glow': glow,
        'glowStrength': glowStrength,
        'imagePath': imagePath,
        'imageOpacity': imageOpacity,
        'autoDegrade': autoDegrade,
      };

  factory AppearanceConfig.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const AppearanceConfig();
    final rulesJson = j['rules'];
    return AppearanceConfig(
      rules: rulesJson is List
          ? <NoteColorRule>[
              for (final e in rulesJson)
                if (e is Map)
                  NoteColorRule.fromJson(Map<String, dynamic>.from(e)),
            ]
          : const <NoteColorRule>[],
      glow: j['glow'] as bool? ?? true,
      glowStrength:
          ((j['glowStrength'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 3.0),
      imagePath: j['imagePath'] as String? ?? '',
      imageOpacity: (j['imageOpacity'] as num?)?.toDouble() ?? 0.55,
      autoDegrade: j['autoDegrade'] as bool? ?? true,
    );
  }
}

/// 规则颜色选择器候选色（Material 风）。
const List<int> kRuleColorChoices = <int>[
  0xFF1A73E8, 0xFF00897B, 0xFF6750A4, 0xFFE8710A, 0xFFD81B60, 0xFF0097A7, //
  0xFFF9AB00, 0xFF5F6368, 0xFF43A047, 0xFF8E24AA, 0xFF3949AB, 0xFFD32F2F, //
];
