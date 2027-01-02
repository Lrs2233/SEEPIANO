/// 全息线框 · 斜向流线调节控件（设置页与播放页「3D 双手外观」弹窗共用）。
///
/// 对应 mw_hand3d.c 中的 diag_mode / diag_strength / diag_width / diag_density 参数：
///  - 斜向流线模式：0 直线，1 沿手指弯曲的弧线，2 关闭（极简：只留纵向流线 + 等高轮廓 + 边缘光）
///  - 亮度 / 粗细 / 密度 三个可调滑块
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
    final mode = v.hand3dDiagMode.clamp(0, 2);
    final strength = v.hand3dDiagStrength.clamp(0.0, 1.0);
    final width = v.hand3dDiagWidth.clamp(0.03, 0.16);
    final density = v.hand3dDiagDensity.clamp(0.5, 2.0);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        Text('全息线框 · 斜向流线', style: text.labelLarge),
        const SizedBox(height: 6),
        SegmentedButton<int>(
          key: const Key('hand3dDiagModeSegment'),
          segments: const <ButtonSegment<int>>[
            ButtonSegment<int>(value: 0, label: Text('直线')),
            ButtonSegment<int>(value: 1, label: Text('弧线')),
            ButtonSegment<int>(value: 2, label: Text('关闭')),
          ],
          selected: <int>{mode},
          onSelectionChanged: (sel) =>
              settings.update(v.copyWith(hand3dDiagMode: sel.first)),
        ),
        if (mode == 2)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              '极简：只留纵向流线 + 等高轮廓 + 边缘光',
              style: text.bodySmall,
            ),
          )
        else ...[
          _TuneRow(
            sliderKey: const Key('hand3dDiagStrengthSlider'),
            label: '亮度',
            valueText: '${(strength * 100).round()}%',
            value: strength,
            min: 0.0,
            max: 1.0,
            divisions: 20,
            onChanged: (x) =>
                settings.update(v.copyWith(hand3dDiagStrength: x)),
          ),
          _TuneRow(
            sliderKey: const Key('hand3dDiagWidthSlider'),
            label: '粗细',
            valueText: '${(width / 0.082 * 100).round()}%',
            value: width,
            min: 0.03,
            max: 0.16,
            divisions: 26,
            onChanged: (x) => settings.update(v.copyWith(hand3dDiagWidth: x)),
          ),
          _TuneRow(
            sliderKey: const Key('hand3dDiagDensitySlider'),
            label: '密度',
            valueText: '${density.toStringAsFixed(2)}×',
            value: density,
            min: 0.5,
            max: 2.0,
            divisions: 30,
            onChanged: (x) => settings.update(v.copyWith(hand3dDiagDensity: x)),
          ),
        ],
      ],
    );
  }
}

class _TuneRow extends StatelessWidget {
  const _TuneRow({
    required this.sliderKey,
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final Key sliderKey;
  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        SizedBox(width: 36, child: Text(label, style: text.bodySmall)),
        Expanded(
          child: Slider(
            key: sliderKey,
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: divisions,
            label: valueText,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 52,
          child: Text(
            valueText,
            textAlign: TextAlign.end,
            style: text.labelSmall?.copyWith(fontFeatures: kTabularFigures),
          ),
        ),
      ],
    );
  }
}
