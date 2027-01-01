import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 双击音符后弹出的 **Material 3 Expressive FAB speed-dial 风格"旋转菜单"**：
///  - 中央主按钮原地旋转 45°（＋ → ×），缩放带回弹
///  - 3 个小 FAB（轨道A / 轨道B / 删除）沿弧线原地 **scale-in**（easeOutBack），
///    各带 Intervals 交错延迟；每个按钮只轻微回旋到位，不做"从中心飞出"的位移动画
/// 返回 'trackA' | 'trackB' | 'delete' | 'velocity'，点空白处关闭返回 null。
Future<String?> showNoteActionMenu(
  BuildContext context, {
  required Offset center,
}) {
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '音符操作',
    barrierColor: Colors.black.withValues(alpha: 0.25),
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (ctx, a1, a2) => _NoteActionMenu(center: center),
    transitionBuilder: (ctx, a1, a2, child) => child,
  );
}

double _interval(double v, double start, double end, Curve curve) {
  final t = ((v - start) / (end - start)).clamp(0.0, 1.0);
  return curve.transform(t);
}

class _NoteActionMenu extends StatefulWidget {
  const _NoteActionMenu({required this.center});

  final Offset center;

  @override
  State<_NoteActionMenu> createState() => _NoteActionMenuState();
}

class _NoteActionMenuState extends State<_NoteActionMenu>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c;

  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 430));
    _c.forward();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  bool _closing = false;

  /// 关闭：先反向播放（旋转回去），完成后再 pop。
  Future<void> _close(String? result) async {
    if (_closing) return;
    _closing = true;
    try {
      await _c.reverse().orCancel;
    } catch (_) {}
    if (mounted) Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final items = <_MenuEntry>[
      _MenuEntry('trackA', '轨道A', Icons.looks_one_rounded, scheme.primary,
          scheme.onPrimary),
      _MenuEntry('trackB', '轨道B', Icons.looks_two_rounded, scheme.tertiary,
          scheme.onTertiary),
      _MenuEntry('delete', '删除', Icons.delete_outline_rounded, scheme.error,
          scheme.onError),
      _MenuEntry('velocity', '力度…', Icons.speed_rounded, scheme.secondary,
          scheme.onSecondary),
    ];
    const anglesDeg = <double>[-157.5, -112.5, -67.5, -22.5];
    const radius = 92.0;
    const startDelay = 0.10;
    const stagger = 0.11;
    const span = 0.55;

    return Material(
      color: Colors.transparent,
      child: Stack(
        children: [
          // 点击任意空白处 → 关闭菜单
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _close(null),
            ),
          ),
          // 弧线上 3 个小 FAB：原地 scale-in（交错），仅轻微回旋。
          for (var i = 0; i < items.length; i++)
            AnimatedBuilder(
              animation: _c,
              builder: (context, child) {
                final v = _c.value;
                final t = _interval(v, startDelay + i * stagger,
                        startDelay + i * stagger + span, Curves.easeOutBack)
                    .clamp(0.0, 1.2);
                final angle = anglesDeg[i] * math.pi / 180;
                final pos = widget.center +
                    Offset(math.cos(angle), math.sin(angle)) * radius;
                final fade = ((v - (startDelay + i * stagger)) / 0.18)
                    .clamp(0.0, 1.0)
                    .toDouble();
                return Positioned(
                  left: pos.dx - 32,
                  top: pos.dy - 32,
                  child: Opacity(
                    opacity: fade,
                    child: Transform.rotate(
                      // 只回旋 ~14°，不是整圈自转
                      angle: (1 - t.clamp(0.0, 1.0)) * -0.25,
                      child: Transform.scale(
                        scale: t.clamp(0.0, 1.15),
                        child: child,
                      ),
                    ),
                  ),
                );
              },
              child: _MenuButton(
                  entry: items[i],
                  text: text,
                  onTap: () => _close(items[i].value)),
            ),
          // 中央主按钮：原地旋转 45°（＋ → ×）
          AnimatedBuilder(
            animation: _c,
            builder: (context, child) {
              final v = _c.value;
              final t =
                  _interval(v, 0.0, 0.5, Curves.easeOutBack).clamp(0.0, 1.25);
              final fade = (v / 0.12).clamp(0.0, 1.0).toDouble();
              return Positioned(
                left: widget.center.dx - 28,
                top: widget.center.dy - 28,
                child: Opacity(
                  opacity: fade,
                  child: Transform.scale(
                    scale: 0.6 + 0.4 * t.clamp(0.0, 1.0),
                    child: Transform.rotate(
                      angle: t.clamp(0.0, 1.25) * (math.pi / 4),
                      child: child,
                    ),
                  ),
                ),
              );
            },
            child: Material(
              color: scheme.primary,
              shape: const CircleBorder(),
              elevation: 8,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _close(null),
                child: const SizedBox(
                  width: 56,
                  height: 56,
                  child: Icon(Icons.add_rounded, color: Colors.white, size: 28),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MenuEntry {
  const _MenuEntry(this.value, this.label, this.icon, this.bg, this.fg);

  final String value;
  final String label;
  final IconData icon;
  final Color bg;
  final Color fg;
}

class _MenuButton extends StatelessWidget {
  const _MenuButton(
      {required this.entry, required this.text, required this.onTap});

  final _MenuEntry entry;
  final TextTheme text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: entry.bg,
      shape: const CircleBorder(),
      elevation: 6,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: 64,
          height: 64,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(entry.icon, color: entry.fg, size: 22),
              Text(
                entry.label,
                style: text.labelSmall?.copyWith(color: entry.fg, height: 1.15),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
