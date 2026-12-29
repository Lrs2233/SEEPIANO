import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../app/backdrop.dart';

/// 渲染背景图：裁剪（zoom / offset）+ 高斯模糊 + 主题色蒙版。
class BackdropView extends StatelessWidget {
  const BackdropView({super.key, required this.config});

  final BackdropConfig config;

  @override
  Widget build(BuildContext context) {
    if (!config.enabled) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final image = ClipRect(
      child: Transform.translate(
        offset: Offset(config.offsetX * 60, config.offsetY * 60),
        child: Transform.scale(
          scale: config.zoom,
          child: Image.file(
            File(config.path),
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) =>
                ColoredBox(color: scheme.surfaceContainer),
          ),
        ),
      ),
    );
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (config.blur > 0)
            ImageFiltered(
              imageFilter:
                  ui.ImageFilter.blur(sigmaX: config.blur, sigmaY: config.blur),
              child: image,
            )
          else
            image,
          if (config.mask > 0)
            ColoredBox(color: scheme.surface.withValues(alpha: config.mask)),
        ],
      ),
    );
  }
}
