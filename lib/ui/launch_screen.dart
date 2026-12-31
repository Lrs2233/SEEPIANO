import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../audio/builtin_soundfont.dart';
import '../core/song_loader.dart';
import '../render/appearance.dart';
import '../render/waterfall_config.dart';
import '../render/waterfall_painter.dart';
import 'home_screen.dart';

/// 启动页：播放 10 秒「首次启动」加载动画，同时把内置音色解包等一次性开销做掉。
/// 首次启动（需要解 96MB SF2）至少展示 10 秒；之后每次启动展示 1.2 秒的短版。
class LaunchScreen extends StatefulWidget {
  const LaunchScreen({super.key});

  static const Duration firstRunDuration = Duration(seconds: 10);
  static const Duration warmRunDuration = Duration(milliseconds: 1200);

  @override
  State<LaunchScreen> createState() => _LaunchScreenState();
}

class _LaunchScreenState extends State<LaunchScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;
  bool _firstRun = false;
  String _status = '正在准备…';
  bool _gone = false;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
        vsync: this, duration: LaunchScreen.firstRunDuration);
    _run();
  }

  Future<void> _run() async {
    final sw = Stopwatch()..start();
    var first = false;
    try {
      first = !await isBuiltinSf2Ready();
    } catch (_) {}
    if (!mounted) return;
    final total =
        first ? LaunchScreen.firstRunDuration : LaunchScreen.warmRunDuration;
    setState(() {
      _firstRun = first;
      _status = first ? '首次启动 · 正在准备温暖的钢琴音色…' : '正在准备…';
    });
    _anim.duration = total;
    _anim.forward(from: 0);

    // 一次性开销：把 96MB 的内置 SF2 从 asset 解到临时文件（已解过则瞬间返回）。
    try {
      await ensureBuiltinSf2File();
    } catch (_) {}

    // 再预热一遍真实瀑布流的离屏绘制（带光晕）：把 GPU shader / 光栅化缓存也做好。
    try {
      await _warmUpWaterfallPaint();
    } catch (_) {}

    final remain = total - sw.elapsed;
    if (remain > Duration.zero) await Future<void>.delayed(remain);
    if (!mounted || _gone) return;
    _gone = true;
    Navigator.of(context).pushReplacement(_fadeRoute(const HomeScreen()));
  }

  /// 用真实 WaterfallPainter 在离屏画布上画几帧（toImage 会真的走一遍光栅化），
  /// 预热 blur shader / 绘制缓存，避免首播第一秒卡顿。
  Future<void> _warmUpWaterfallPaint() async {
    if (!mounted) return;
    final size = MediaQuery.of(context).size;
    final data = await rootBundle.load('assets/songs/otoha_nihon_fukei.mid');
    final song = await loadSongAsync(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    for (final frac in <double>[0.2, 0.45, 0.7]) {
      WaterfallPainter(
        song: song,
        config: const WaterfallConfig(),
        repaint: _anim,
        positionProvider: () => song.durationSeconds * frac,
        appearance: const AppearanceConfig(),
      ).paint(canvas, size);
    }
    final pic = recorder.endRecording();
    final img = await pic.toImage(
        size.width.round().clamp(1, 4096), size.height.round().clamp(1, 4096));
    img.dispose();
    pic.dispose();
  }

  Route<void> _fadeRoute(Widget page) => PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 600),
        pageBuilder: (_, __, ___) => page,
        transitionsBuilder: (_, a, __, child) => FadeTransition(
          opacity: CurvedAnimation(parent: a, curve: Curves.easeOutCubic),
          child: child,
        ),
      );

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  scheme.primaryContainer.withValues(alpha: 0.55),
                  scheme.surface,
                ],
              ),
            ),
          ),
          RepaintBoundary(
            child: CustomPaint(
              painter: _LaunchRainPainter(anim: _anim, color: scheme.primary),
            ),
          ),
          SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.piano_rounded, size: 88, color: scheme.primary),
                    const SizedBox(height: 14),
                    Text(
                      'SEEPIANO',
                      style: TextStyle(
                        fontSize: 38,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 5,
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '让音符落成雨 · 让指尖有回声',
                      style: TextStyle(
                        fontSize: 14,
                        color: scheme.onSurfaceVariant,
                        letterSpacing: 1,
                      ),
                    ),
                    const SizedBox(height: 44),
                    SizedBox(
                      width: 228,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(99),
                        child: AnimatedBuilder(
                          animation: _anim,
                          builder: (_, __) => LinearProgressIndicator(
                            value: _anim.value,
                            minHeight: 5,
                            backgroundColor:
                                scheme.onSurface.withValues(alpha: 0.08),
                            color: scheme.primary,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _status,
                      style: TextStyle(
                        fontSize: 13,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    if (_firstRun) ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 3),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Text(
                          '首次启动，请稍候',
                          style: TextStyle(
                            fontSize: 11,
                            color: scheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 启动页背景：一串串"音符块"从上往下落的瀑布雨（复用水瀑的意象）。
class _LaunchRainPainter extends CustomPainter {
  _LaunchRainPainter({required this.anim, required this.color})
      : super(repaint: anim);

  final Animation<double> anim;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t = anim.value * 9.0; // 整个启动动画里大约落 9 轮
    final paint = Paint();
    for (var i = 0; i < 16; i++) {
      final phase = (t + i * 0.211) % 1.0;
      final fx = (i * 0.618 + 0.13) % 1.0;
      final x = size.width * (0.05 + fx * 0.90);
      final w = mapRange(i % 4, 0, 4, size.width * 0.024, size.width * 0.055);
      final h = mapRange(i % 3, 0, 3, size.height * 0.10, size.height * 0.20);
      final y = phase * (size.height + h) - h;
      final alpha = 0.10 + (i % 5) * 0.055;
      paint.color = color.withValues(alpha: alpha);
      final rr = RRect.fromRectAndRadius(
        Rect.fromLTWH(x - w / 2, y, w, math.min(h, math.max(w, 1)) * 1.38),
        Radius.circular(math.min(w * 0.35, 7)),
      );
      canvas.drawRRect(rr, paint);
    }
  }

  static double mapRange(
          num v, num inMin, num inMax, double outMin, double outMax) =>
      outMin + (outMax - outMin) * ((v - inMin) / (inMax - inMin));

  @override
  bool shouldRepaint(covariant _LaunchRainPainter old) =>
      old.color != color || old.anim != anim;
}
