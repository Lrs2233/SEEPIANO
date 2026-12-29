import 'package:material_ui/material_ui.dart';

import '../app/backdrop.dart';
import 'backdrop_view.dart';

/// 背景图编辑器：预览 + 裁剪（缩放 / 水平 / 垂直）+ 高斯模糊 + 蒙版。
/// 保存时通过 Navigator.pop 返回新的 [BackdropConfig]。
class BackdropEditorPage extends StatefulWidget {
  const BackdropEditorPage({
    super.key,
    required this.imagePath,
    required this.initial,
    required this.title,
  });

  final String imagePath;
  final BackdropConfig initial;
  final String title;

  @override
  State<BackdropEditorPage> createState() => _BackdropEditorPageState();
}

class _BackdropEditorPageState extends State<BackdropEditorPage> {
  late double _zoom;
  late double _offsetX;
  late double _offsetY;
  late double _blur;
  late double _mask;

  @override
  void initState() {
    super.initState();
    _zoom = widget.initial.zoom.clamp(1.0, 3.0);
    _offsetX = widget.initial.offsetX.clamp(-1.0, 1.0);
    _offsetY = widget.initial.offsetY.clamp(-1.0, 1.0);
    _blur = widget.initial.blur.clamp(0.0, 30.0);
    _mask = widget.initial.mask.clamp(0.0, 0.9);
  }

  BackdropConfig get _current => BackdropConfig(
        path: widget.imagePath,
        zoom: _zoom,
        offsetX: _offsetX,
        offsetY: _offsetY,
        blur: _blur,
        mask: _mask,
      );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        children: [
          AspectRatio(
            aspectRatio: 16 / 10,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  BackdropView(config: _current),
                  Center(
                    child: Text(
                      '预览',
                      style: text.headlineSmall?.copyWith(
                        color: scheme.onSurface.withValues(alpha: 0.65),
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text('裁剪', style: text.titleMedium),
          _Slider(
            label: '缩放',
            value: _zoom,
            min: 1.0,
            max: 3.0,
            display: '${_zoom.toStringAsFixed(2)}×',
            onChanged: (v) => setState(() => _zoom = v),
          ),
          _Slider(
            label: '水平位置',
            value: _offsetX,
            min: -1.0,
            max: 1.0,
            display: _offsetX.toStringAsFixed(2),
            onChanged: (v) => setState(() => _offsetX = v),
          ),
          _Slider(
            label: '垂直位置',
            value: _offsetY,
            min: -1.0,
            max: 1.0,
            display: _offsetY.toStringAsFixed(2),
            onChanged: (v) => setState(() => _offsetY = v),
          ),
          const SizedBox(height: 12),
          Text('柔化（不喧宾夺主）', style: text.titleMedium),
          _Slider(
            label: '高斯模糊',
            value: _blur,
            min: 0.0,
            max: 30.0,
            display: _blur.toStringAsFixed(1),
            onChanged: (v) => setState(() => _blur = v),
          ),
          _Slider(
            label: '蒙版',
            value: _mask,
            min: 0.0,
            max: 0.9,
            display: '${(_mask * 100).round()}%',
            onChanged: (v) => setState(() => _mask = v),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('backdropCancelButton'),
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const Key('backdropSaveButton'),
                  onPressed: () => Navigator.of(context).pop(_current),
                  child: const Text('保存'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Slider extends StatelessWidget {
  const _Slider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String display;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      children: [
        SizedBox(width: 84, child: Text(label, style: text.bodyMedium)),
        Expanded(
          child: Slider(
            value: value.clamp(min, max).toDouble(),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 56,
          child:
              Text(display, textAlign: TextAlign.right, style: text.bodySmall),
        ),
      ],
    );
  }
}
