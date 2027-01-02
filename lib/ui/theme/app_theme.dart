import 'package:material_ui/material_ui.dart';

/// Material You 种子配色：每套由 [ColorScheme.fromSeed] 生成浅色 + 深色完整 tonal 角色。
class PaletteSeed {
  const PaletteSeed(this.name, this.seed);

  final String name;
  final Color seed;
}

const List<PaletteSeed> kPaletteSeeds = <PaletteSeed>[
  PaletteSeed('谷歌蓝', Color(0xFF1A73E8)),
  PaletteSeed('松石绿', Color(0xFF00897B)),
  PaletteSeed('丁香紫', Color(0xFF6750A4)),
  PaletteSeed('珊瑚橙', Color(0xFFE8710A)),
  PaletteSeed('玫瑰粉', Color(0xFFD81B60)),
  PaletteSeed('青碧', Color(0xFF0097A7)),
  PaletteSeed('琥珀金', Color(0xFFF9AB00)),
  PaletteSeed('石墨', Color(0xFF5F6368)),
];

/// 数字等宽字形（BPM / 时间读数不抖动）。
const List<FontFeature> kTabularFigures = <FontFeature>[
  FontFeature.tabularFigures(),
];

/// M3 主题：扁平 tonal 色阶、大圆角、pill 按钮。
ThemeData buildAppTheme({
  required Color seed,
  required Brightness brightness,
}) {
  final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
  final base = ThemeData(
    useMaterial3: true,
    fontFamily: 'NotoSansSC',
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: scheme.surface,
  );
  final text = base.textTheme;
  return base.copyWith(
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      },
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge?.copyWith(
        color: scheme.onSurface,
        fontWeight: FontWeight.w600,
      ),
    ),
    sliderTheme: base.sliderTheme.copyWith(
      trackHeight: 4,
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.surfaceContainerHighest,
      thumbColor: scheme.primary,
      overlayColor: scheme.primary.withValues(alpha: 0.12),
      valueIndicatorColor: scheme.inverseSurface,
      valueIndicatorTextStyle: TextStyle(
        color: scheme.onInverseSurface,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 52),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 52),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: TextStyle(color: scheme.onInverseSurface),
    ),
  );
}
