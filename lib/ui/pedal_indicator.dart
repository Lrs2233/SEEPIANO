/// 播放页角落的延音踏板（CC64）指示器：
/// 一列圆角小方块，踩下时从下往上依次点亮、松开时熄灭。
library;

import 'package:material_ui/material_ui.dart';

import '../core/document/song.dart';
import '../render/transport_clock.dart';

class PedalIndicator extends StatefulWidget {
  const PedalIndicator({
    super.key,
    required this.song,
    required this.clock,
    this.blocks = 5,
  });

  final Song song;
  final TransportClock clock;
  final int blocks;

  @override
  State<PedalIndicator> createState() => _PedalIndicatorState();
}

class _PedalIndicatorState extends State<PedalIndicator> {
  bool _down = false;

  @override
  void initState() {
    super.initState();
    widget.clock.addListener(_onClock);
    _onClock();
  }

  @override
  void didUpdateWidget(covariant PedalIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clock != widget.clock) {
      oldWidget.clock.removeListener(_onClock);
      widget.clock.addListener(_onClock);
    }
    if (oldWidget.clock != widget.clock || oldWidget.song != widget.song) {
      _onClock();
    }
  }

  @override
  void dispose() {
    widget.clock.removeListener(_onClock);
    super.dispose();
  }

  /// 时钟每帧通知都会来；只有踏板状态翻转时才 setState。
  void _onClock() {
    final tick =
        widget.song.tempoMap.secondsToTick(widget.clock.positionSeconds);
    final down = widget.song.pedalDownAtTick(tick);
    if (down != _down && mounted) {
      setState(() => _down = down);
    }
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Semantics(
        label: _down ? '延音踏板：踩下' : '延音踏板：松开',
        child: _PedalBlocks(down: _down, blocks: widget.blocks),
      ),
    );
  }
}

class _PedalBlocks extends StatelessWidget {
  const _PedalBlocks({required this.down, required this.blocks});

  final bool down;
  final int blocks;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dim = scheme.onSurfaceVariant.withValues(alpha: 0.22);
    final lit = scheme.primary;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: down ? 1 : 0),
      duration: const Duration(milliseconds: 110),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) {
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh.withValues(alpha: 0.8),
            borderRadius: BorderRadius.circular(10),
            border:
                Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = blocks - 1; i >= 0; i--)
                Padding(
                  padding: EdgeInsets.only(top: i == blocks - 1 ? 0 : 3),
                  child: Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      // 自下而上填充：i=0 是最底下的块
                      color: Color.lerp(
                          dim, lit, (t * blocks - i).clamp(0.0, 1.0)),
                      borderRadius: BorderRadius.circular(2.5),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
