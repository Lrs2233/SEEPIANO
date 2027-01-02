import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart'
    show BuildContext, InheritedNotifier, ThemeMode;

import '../render/appearance.dart';
import 'backdrop.dart';

/// 应用设置（持久化为 JSON 文件）。
@immutable
class AppSettings {
  const AppSettings({
    this.seedIndex = 0,
    this.themeModeIndex = 1,
    this.pixelsPerSecond = 150,
    this.speedPercent = 100,
    this.showLeftHand = false,
    this.showRightHand = false,
    this.showFingering = false,
    this.showHands3d = false,
    this.hand3dStyle = 1,
    this.hand3dOpacity = 0.78,
    this.hand3dShowLeft = true,
    this.hand3dShowRight = true,
    this.hand3dDiagMode = 0,
    this.hand3dDiagStrength = 0.52,
    this.hand3dDiagWidth = 0.082,
    this.hand3dDiagDensity = 1.0,
    this.velocityMode = 0,
    this.sf2History = const <String>[],
    this.homeBackdrop = const BackdropConfig(),
    this.playerBackdrop = const BackdropConfig(),
    this.seedChosen = false,
    this.recentMidis = const <String>[],
    this.sf2Path = '',
    this.sf2Preset = 0,
    this.appearance = const AppearanceConfig(),
  });

  /// 配色种子索引（见 kPaletteSeeds）。
  final int seedIndex;

  /// 0 = 跟随系统，1 = 浅色，2 = 深色。
  final int themeModeIndex;

  /// 视觉下落速度（px/秒，纯视觉缩放）。
  final double pixelsPerSecond;

  /// 播放速度百分比（相对原谱 tempo）：用户唯一操控的速度量。
  final double speedPercent;

  final bool showLeftHand;
  final bool showRightHand;

  /// 指法：开启后在琴键位置实时显示正在弹奏音符的手指序号（1–5）。
  final bool showFingering;

  /// 3D 虚拟双手总开关（默认关闭；关闭时零渲染、零内存开销）。
  final bool showHands3d;

  /// 3D 虚拟双手材质风格：0 = 写实皮肤，1 = 全息线框（Holographic Wireframe）。
  final int hand3dStyle;

  /// 3D 虚拟双手不透明度（0.20–1.0）。
  final double hand3dOpacity;

  /// 3D 虚拟双手开启时是否显示左手 / 右手。
  final bool hand3dShowLeft;
  final bool hand3dShowRight;

  /// 全息线框的斜向流线样式：0 = 直线斜线，1 = 沿手指弯曲的弧线，2 = 关闭（只留纵向流线 + 等高轮廓 + 边缘光）。
  final int hand3dDiagMode;

  /// 全息线框斜向流线的亮度权重（0–1，默认 0.52）。
  final double hand3dDiagStrength;

  /// 全息线框斜向流线的粗细（UV 单位，默认 0.082，越大线越粗）。
  final double hand3dDiagWidth;

  /// 全息线框斜向流线的密度（倍率 0.5–2.0，默认 1.0）。
  final double hand3dDiagDensity;

  /// 力度显示模式：0 = 关，1 = 亮度，2 = 数字（归一化百分比）。
  final int velocityMode;

  /// 之前加载过的 SF2 路径（新的在前）。
  final List<String> sf2History;

  /// 首页 / 播放页自定义背景图片。
  final BackdropConfig homeBackdrop;
  final BackdropConfig playerBackdrop;

  /// 用户是否主动选过配色（false = 每次启动在配色池随机选一个）。
  final bool seedChosen;

  /// 最近播放的 MIDI 文件路径（新的在前）。
  final List<String> recentMidis;

  /// 最近一次使用的 SF2 文件路径（空 = 使用内置占位音色）。
  final String sf2Path;

  /// 选中的 preset 索引。
  final int sf2Preset;

  /// 音符外观（配色规则 / 特效 / 图片填充 / 自动降级）。
  final AppearanceConfig appearance;

  ThemeMode get themeMode => ThemeMode.values[themeModeIndex.clamp(0, 2)];

  AppSettings copyWith({
    int? seedIndex,
    int? themeModeIndex,
    double? pixelsPerSecond,
    double? speedPercent,
    bool? showLeftHand,
    bool? showRightHand,
    bool? showFingering,
    bool? showHands3d,
    int? hand3dStyle,
    double? hand3dOpacity,
    bool? hand3dShowLeft,
    bool? hand3dShowRight,
    int? hand3dDiagMode,
    double? hand3dDiagStrength,
    double? hand3dDiagWidth,
    double? hand3dDiagDensity,
    int? velocityMode,
    List<String>? sf2History,
    BackdropConfig? homeBackdrop,
    BackdropConfig? playerBackdrop,
    bool? seedChosen,
    List<String>? recentMidis,
    String? sf2Path,
    int? sf2Preset,
    AppearanceConfig? appearance,
  }) {
    return AppSettings(
      seedIndex: seedIndex ?? this.seedIndex,
      themeModeIndex: themeModeIndex ?? this.themeModeIndex,
      pixelsPerSecond: pixelsPerSecond ?? this.pixelsPerSecond,
      speedPercent: speedPercent ?? this.speedPercent,
      showLeftHand: showLeftHand ?? this.showLeftHand,
      showRightHand: showRightHand ?? this.showRightHand,
      showFingering: showFingering ?? this.showFingering,
      showHands3d: showHands3d ?? this.showHands3d,
      hand3dStyle: hand3dStyle ?? this.hand3dStyle,
      hand3dOpacity: hand3dOpacity ?? this.hand3dOpacity,
      hand3dShowLeft: hand3dShowLeft ?? this.hand3dShowLeft,
      hand3dShowRight: hand3dShowRight ?? this.hand3dShowRight,
      hand3dDiagMode: hand3dDiagMode ?? this.hand3dDiagMode,
      hand3dDiagStrength: hand3dDiagStrength ?? this.hand3dDiagStrength,
      hand3dDiagWidth: hand3dDiagWidth ?? this.hand3dDiagWidth,
      hand3dDiagDensity: hand3dDiagDensity ?? this.hand3dDiagDensity,
      velocityMode: velocityMode ?? this.velocityMode,
      sf2History: sf2History ?? this.sf2History,
      homeBackdrop: homeBackdrop ?? this.homeBackdrop,
      playerBackdrop: playerBackdrop ?? this.playerBackdrop,
      seedChosen: seedChosen ?? this.seedChosen,
      recentMidis: recentMidis ?? this.recentMidis,
      sf2Path: sf2Path ?? this.sf2Path,
      sf2Preset: sf2Preset ?? this.sf2Preset,
      appearance: appearance ?? this.appearance,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'seedIndex': seedIndex,
        'themeModeIndex': themeModeIndex,
        'pixelsPerSecond': pixelsPerSecond,
        'speedPercent': speedPercent,
        'showLeftHand': showLeftHand,
        'showRightHand': showRightHand,
        'showFingering': showFingering,
        'showHands3d': showHands3d,
        'hand3dStyle': hand3dStyle,
        'hand3dOpacity': hand3dOpacity,
        'hand3dShowLeft': hand3dShowLeft,
        'hand3dShowRight': hand3dShowRight,
        'hand3dDiagMode': hand3dDiagMode,
        'hand3dDiagStrength': hand3dDiagStrength,
        'hand3dDiagWidth': hand3dDiagWidth,
        'hand3dDiagDensity': hand3dDiagDensity,
        'velocityMode': velocityMode,
        'sf2History': sf2History,
        'homeBackdrop': homeBackdrop.toJson(),
        'playerBackdrop': playerBackdrop.toJson(),
        'seedChosen': seedChosen,
        'recentMidis': recentMidis,
        'sf2Path': sf2Path,
        'sf2Preset': sf2Preset,
        'appearance': appearance.toJson(),
      };

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    return AppSettings(
      seedIndex: (j['seedIndex'] as num?)?.toInt() ?? 0,
      themeModeIndex: (j['themeModeIndex'] as num?)?.toInt() ?? 1,
      pixelsPerSecond: (j['pixelsPerSecond'] as num?)?.toDouble() ?? 150,
      speedPercent: (j['speedPercent'] as num?)?.toDouble() ?? 100,
      showLeftHand: j['showLeftHand'] as bool? ?? true,
      showRightHand: j['showRightHand'] as bool? ?? true,
      showFingering: j['showFingering'] as bool? ?? false,
      showHands3d: j['showHands3d'] as bool? ?? false,
      hand3dStyle: ((j['hand3dStyle'] as num?)?.toInt() ?? 1).clamp(0, 1),
      hand3dOpacity:
          ((j['hand3dOpacity'] as num?)?.toDouble() ?? 0.78).clamp(0.20, 1.0),
      hand3dShowLeft: j['hand3dShowLeft'] as bool? ?? true,
      hand3dShowRight: j['hand3dShowRight'] as bool? ?? true,
      hand3dDiagMode: ((j['hand3dDiagMode'] as num?)?.toInt() ?? 0).clamp(0, 2),
      hand3dDiagStrength:
          ((j['hand3dDiagStrength'] as num?)?.toDouble() ?? 0.52)
              .clamp(0.0, 1.0),
      hand3dDiagWidth: ((j['hand3dDiagWidth'] as num?)?.toDouble() ?? 0.082)
          .clamp(0.03, 0.16),
      hand3dDiagDensity:
          ((j['hand3dDiagDensity'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.0),
      velocityMode: (j['velocityMode'] as num?)?.toInt() ??
          (j['showVelocity'] == true ? 2 : 0),
      sf2History: <String>[
        for (final e in (j['sf2History'] as List? ?? const <Object?>[]))
          if (e is String) e,
      ],
      homeBackdrop: BackdropConfig.fromJson(j['homeBackdrop'] is Map
          ? Map<String, dynamic>.from(j['homeBackdrop'] as Map)
          : null),
      playerBackdrop: BackdropConfig.fromJson(j['playerBackdrop'] is Map
          ? Map<String, dynamic>.from(j['playerBackdrop'] as Map)
          : null),
      seedChosen: j['seedChosen'] as bool? ?? false,
      recentMidis: <String>[
        for (final e in (j['recentMidis'] as List? ?? const <Object?>[]))
          if (e is String) e,
      ],
      sf2Path: j['sf2Path'] as String? ?? '',
      sf2Preset: (j['sf2Preset'] as num?)?.toInt() ?? 0,
      appearance: AppearanceConfig.fromJson(
        j['appearance'] is Map
            ? Map<String, dynamic>.from(j['appearance'] as Map)
            : null,
      ),
    );
  }
}

/// 设置控制器：变更即通知 + 落盘（JSON）。
class SettingsController extends ChangeNotifier {
  SettingsController({String? filePath}) : _filePath = filePath;

  final String? _filePath; // null = 内存模式（测试用，不落盘）
  AppSettings _value = const AppSettings();

  AppSettings get value => _value;

  static String defaultFile() {
    // 写在软件根目录（exe 同目录）的 settings.json：便携，不依赖 AppData 权限。
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    return '$exeDir${Platform.pathSeparator}settings.json';
  }

  Future<void> load() async {
    final path = _filePath;
    if (path == null) return;
    try {
      final f = File(path);
      if (await f.exists()) {
        final decoded = jsonDecode(await f.readAsString());
        if (decoded is Map<String, dynamic>) {
          _value = AppSettings.fromJson(decoded);
        }
      }
    } catch (_) {
      _value = const AppSettings();
    }
  }

  Future<void> update(AppSettings next) async {
    _value = next;
    notifyListeners();
    await save();
  }

  Future<void> save() async {
    final path = _filePath;
    if (path == null) return;
    try {
      final f = File(path);
      await f.parent.create(recursive: true);
      await f.writeAsString(jsonEncode(_value.toJson()));
    } catch (_) {
      // 写入失败不影响本次会话使用
    }
  }
}

/// 把 [SettingsController] 提供给子树（位于 MaterialApp 之上，路由内也可访问）。
class SettingsScope extends InheritedNotifier<SettingsController> {
  const SettingsScope({
    super.key,
    required SettingsController super.notifier,
    required super.child,
  });

  static SettingsController of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<SettingsScope>();
    assert(scope != null, 'SettingsScope 未找到：请确认在 MidiWaterfallApp 下');
    return scope!.notifier!;
  }
}
