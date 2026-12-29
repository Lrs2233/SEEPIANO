import 'package:flutter/foundation.dart';

/// 背景图片配置（首页 / 播放页各一份）：
/// [path] 图片路径；[zoom]/[offsetX]/[offsetY] 裁剪（缩放 + 平移，归一化 -1..1）；
/// [blur] 高斯模糊 sigma；[mask] 蒙版强度（主题表面色叠加，防止喧宾夺主）。
@immutable
class BackdropConfig {
  const BackdropConfig({
    this.path = '',
    this.zoom = 1.0,
    this.offsetX = 0.0,
    this.offsetY = 0.0,
    this.blur = 0.0,
    this.mask = 0.25,
  });

  final String path;
  final double zoom;
  final double offsetX;
  final double offsetY;
  final double blur;
  final double mask;

  bool get enabled => path.isNotEmpty;

  BackdropConfig copyWith({
    String? path,
    double? zoom,
    double? offsetX,
    double? offsetY,
    double? blur,
    double? mask,
  }) {
    return BackdropConfig(
      path: path ?? this.path,
      zoom: zoom ?? this.zoom,
      offsetX: offsetX ?? this.offsetX,
      offsetY: offsetY ?? this.offsetY,
      blur: blur ?? this.blur,
      mask: mask ?? this.mask,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'path': path,
        'zoom': zoom,
        'offsetX': offsetX,
        'offsetY': offsetY,
        'blur': blur,
        'mask': mask,
      };

  factory BackdropConfig.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const BackdropConfig();
    return BackdropConfig(
      path: j['path'] as String? ?? '',
      zoom: ((j['zoom'] as num?)?.toDouble() ?? 1.0).clamp(1.0, 4.0),
      offsetX: ((j['offsetX'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0),
      offsetY: ((j['offsetY'] as num?)?.toDouble() ?? 0.0).clamp(-1.0, 1.0),
      blur: ((j['blur'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 40.0),
      mask: ((j['mask'] as num?)?.toDouble() ?? 0.25).clamp(0.0, 0.95),
    );
  }
}
