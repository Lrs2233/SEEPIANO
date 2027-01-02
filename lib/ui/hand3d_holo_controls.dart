/// 全息线框 · 斜向流线密度控件（设置页与播放页「3D 虚拟双手外观」弹窗共用）。
///
/// 线框外观已定稿：沿手指弧线（mode 1）、亮度 50%、细线 0.03，
/// 仅保留「密度」一个可调滑块（对应 mw_hand3d.c 的 diag_density）。
library;

import 'package:material_ui/material_ui.dart';

import '../app/settings.dart';
import 'theme/app_theme.dart';

class Hand3dHoloControls extends StatelessWidget {
  const Hand3dHoloControls({super.key, required this.settings});

  final SettingsController settings;

  @override
  Widget build(BuildContext context) {
    final v = settings.value;
    final text = Theme.of(context).textTheme;
    final density = v.hand3dDiagDensity.clamp(0.5, 2.0);
    return Row(
      children: [
        Text('线框密度', style: text.bodyMedium),
        Expanded(
          child: Slider(
            key: const Key('hand3dDiagDensitySlider'),
            value: density,
            min: 0.5,
            max: 2.0,
            divisions: 30,
            label: '${density.toStringAsFixed(2)}×',
            onChanged: (x) => settings.update(v.copyWith(hand3dDiagDensity: x)),
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(
            '${density.toStringAsFixed(2)}×',
            textAlign: TextAlign.end,
            style: text.labelSmall?.copyWith(fontFeatures: kTabularFigures),
          ),
        ),
      ],
    );
  }
}
