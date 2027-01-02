/// 播放页 3D 虚拟双手叠加层（仅在开启 `showHands3d` 时才挂载到 Widget 树）。
///
/// 零开销保证：
/// - 关闭时本 Widget 完全不存在：不加载 `.glb`、不监听播放时钟、不跑 IK、不占原生内存；
/// - 开启时懒加载 `assets/models/hand_default.glb` 到原生 C 渲染器（cgltf + LBS + Z-Buffer + MatCap）；
/// - 暂停且参数未变时跳过光栅化（0% CPU）；
/// - 关闭或离开播放页时 `dispose()` 立即调用 `mw_hand3d_unload()` 释放全部 C 侧网格与帧缓冲。
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/document/song.dart';
import '../render/hand_kinematics.dart';
import '../render/layout_strategy.dart';
import '../render/native_hand3d.dart';
import '../render/waterfall_config.dart';

/// 默认手部 `.glb` 资产路径（后续换正式美术建模只需替换该文件即可）。
const String kDefaultHandGlbAsset = 'assets/models/hand_default.glb';

/// 定稿的全息线框斜向流线参数（用户选定）：沿手指弧线 / 亮度 50% / 细线 0.03。
/// 只有密度（settings.hand3dDiagDensity）是可调项。
const int kHand3dHoloDiagMode = 1;
const double kHand3dHoloDiagStrength = 0.5;
const double kHand3dHoloDiagWidth = 0.03;

class Hands3dOverlay extends StatefulWidget {
  const Hands3dOverlay({
    super.key,
    required this.song,
    required this.songVersion,
    required this.clock,
    required this.positionProvider,
    required this.config,
    required this.stageSize,
    required this.style,
    required this.opacity,
    required this.showLeft,
    required this.showRight,
    required this.leftColor,
    required this.rightColor,
    this.diagMode = kHand3dHoloDiagMode,
    this.diagStrength = kHand3dHoloDiagStrength,
    this.diagWidth = kHand3dHoloDiagWidth,
    this.diagDensity = 2.0,
    this.modelAssetPath = kDefaultHandGlbAsset,
  });

  final Song song;
  final int songVersion;
  final Listenable clock;
  final double Function() positionProvider;
  final WaterfallConfig config;
  final Size stageSize;
  final Hand3dStyle style;
  final double opacity;
  final bool showLeft;
  final bool showRight;
  final Color leftColor;
  final Color rightColor;

  /// 全息线框 · 斜向流线参数（见 mw_hand3d.c 的 diag_mode/strength/width/density）。
  final int diagMode;
  final double diagStrength;
  final double diagWidth;
  final double diagDensity;
  final String modelAssetPath;

  @override
  State<Hands3dOverlay> createState() => _Hands3dOverlayState();
}

class _Hands3dOverlayState extends State<Hands3dOverlay> {
  static const double _kTopPadFraction = 0.24;
  static const int _kMaxFbW = 960;
  static const int _kMaxFbH = 320;

  NativeHand3dRenderer? _renderer;
  late IndexedHandTrack _track;

  final Float32List _leftPose = Float32List(kHand3dPoseFloats);
  final Float32List _rightPose = Float32List(kHand3dPoseFloats);
  final Float32List _cam = Float32List(8);
  final ValueNotifier<int> _frameTick = ValueNotifier<int>(0);

  ui.Image? _image;
  bool _decoding = false;
  bool _pendingRender = false;
  bool _disposed = false;
  String _lastRenderKey = '';

  @override
  void initState() {
    super.initState();
    _track = IndexedHandTrack.build(widget.song);
    widget.clock.addListener(_onClockTick);
    unawaited(_initRenderer());
  }

  Future<void> _initRenderer() async {
    final renderer = NativeHand3dRenderer.tryOpen();
    if (renderer == null || _disposed) {
      renderer?.dispose();
      return;
    }
    try {
      final bd = await rootBundle.load(widget.modelAssetPath);
      if (_disposed) {
        renderer.dispose();
        return;
      }
      final bytes = bd.buffer.asUint8List(bd.offsetInBytes, bd.lengthInBytes);
      if (!renderer.loadGlb(bytes)) {
        renderer.dispose();
        return;
      }
      _renderer = renderer;
      _lastRenderKey = '';
      _renderFrame();
    } catch (_) {
      renderer.dispose();
    }
  }

  @override
  void didUpdateWidget(covariant Hands3dOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clock != widget.clock) {
      oldWidget.clock.removeListener(_onClockTick);
      widget.clock.addListener(_onClockTick);
    }
    if (oldWidget.song != widget.song ||
        oldWidget.songVersion != widget.songVersion) {
      _track = IndexedHandTrack.build(widget.song);
      _lastRenderKey = '';
    }
    if (oldWidget.modelAssetPath != widget.modelAssetPath) {
      _renderer?.dispose();
      _renderer = null;
      _lastRenderKey = '';
      unawaited(_initRenderer());
      return;
    }
    if (oldWidget.style != widget.style ||
        oldWidget.opacity != widget.opacity ||
        oldWidget.showLeft != widget.showLeft ||
        oldWidget.showRight != widget.showRight ||
        oldWidget.leftColor != widget.leftColor ||
        oldWidget.rightColor != widget.rightColor ||
        oldWidget.diagMode != widget.diagMode ||
        oldWidget.diagStrength != widget.diagStrength ||
        oldWidget.diagWidth != widget.diagWidth ||
        oldWidget.diagDensity != widget.diagDensity ||
        oldWidget.stageSize != widget.stageSize ||
        oldWidget.config.zoom != widget.config.zoom ||
        oldWidget.config.scrollKeys != widget.config.scrollKeys) {
      _lastRenderKey = '';
      _renderFrame();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    widget.clock.removeListener(_onClockTick);
    _image?.dispose();
    _image = null;
    _frameTick.dispose();
    _renderer?.dispose();
    _renderer = null;
    super.dispose();
  }

  void _onClockTick() {
    _renderFrame();
  }

  Rect _overlayRect() {
    const LayoutStrategy strategy = VerticalLayout();
    final kb = strategy.keyboardRect(widget.stageSize, widget.config);
    final padTop = kb.height * _kTopPadFraction;
    final top = math.max(0.0, kb.top - padTop);
    return Rect.fromLTWH(
        0, top, widget.stageSize.width, math.max(0.0, kb.bottom - top));
  }

  void _renderFrame() {
    if (_disposed) return;
    final renderer = _renderer;
    if (renderer == null || !renderer.isLoaded) return;
    if (!widget.showLeft && !widget.showRight) {
      if (_image != null) {
        _image?.dispose();
        _image = null;
        _frameTick.value++;
      }
      return;
    }
    if (_decoding) {
      _pendingRender = true;
      return;
    }

    final size = widget.stageSize;
    if (size.width <= 1 || size.height <= 1) return;

    const LayoutStrategy strategy = VerticalLayout();
    final kb = strategy.keyboardRect(size, widget.config);
    if (kb.height <= 1) return;

    final ov = _overlayRect();
    if (ov.width <= 1 || ov.height <= 1) return;

    // 限制软光栅像素分辨率，大屏/高刷平板上单帧也保持 ~1ms
    var scale = 0.75;
    if (ov.width * scale > _kMaxFbW) scale = _kMaxFbW / ov.width;
    if (ov.height * scale > _kMaxFbH) {
      scale = math.min(scale, _kMaxFbH / ov.height);
    }
    final fbW = math.max(64, (ov.width * scale).round());
    final fbH = math.max(32, (ov.height * scale).round());

    final nowSec = widget.positionProvider();
    final nowMs = (nowSec * 1000.0).round();
    final leftArgb = widget.leftColor.toARGB32();
    final rightArgb = widget.rightColor.toARGB32();

    final renderKey = '$nowMs|${widget.songVersion}|${widget.style.code}|'
        '${(widget.opacity * 100).round()}|${widget.showLeft}|${widget.showRight}|'
        '$fbW|$fbH|${widget.config.zoom.toStringAsFixed(3)}|'
        '${widget.config.scrollKeys.toStringAsFixed(3)}|$leftArgb|$rightArgb|'
        '${widget.diagMode}|${widget.diagStrength.toStringAsFixed(3)}|'
        '${widget.diagWidth.toStringAsFixed(3)}|${widget.diagDensity.toStringAsFixed(3)}';
    if (renderKey == _lastRenderKey) return;
    _lastRenderKey = renderKey;

    final whiteW = widget.config.whiteKeyWidth(size.width);
    if (whiteW <= 0.1) return;
    final kbHeightWk = kb.height / whiteW;
    final overlayHeightWk = ov.height / whiteW;
    final visibleWk = widget.config.whiteKeyCount / widget.config.zoom;

    Float32List? pLeft;
    if (widget.showLeft &&
        _track.solveAtSeconds(
          tNow: nowSec,
          hand: Hand.left,
          kbHeightWk: kbHeightWk,
          out: _leftPose,
        )) {
      pLeft = _leftPose;
    }

    Float32List? pRight;
    if (widget.showRight &&
        _track.solveAtSeconds(
          tNow: nowSec,
          hand: Hand.right,
          kbHeightWk: kbHeightWk,
          out: _rightPose,
        )) {
      pRight = _rightPose;
    }

    if (pLeft == null && pRight == null) {
      if (_image != null) {
        _image?.dispose();
        _image = null;
        _frameTick.value++;
      }
      return;
    }

    _cam[0] = widget.config.scrollKeys;
    _cam[1] = visibleWk;
    _cam[2] = overlayHeightWk; // overlay_top_wk（相对键盘底边 y=0）
    _cam[3] = overlayHeightWk;
    _cam[4] = 28.0; // 柔和顶视弱透视焦距
    _cam[5] = hand3dScaleY(kbHeightWk); // 仅按键盘纵深微调 Y，X 恒定 1:1 对齐白键

    final rgba = renderer.renderFrame(
      width: fbW,
      height: fbH,
      leftPose: pLeft,
      rightPose: pRight,
      cam: _cam,
      style: widget.style,
      opacity: widget.opacity,
      leftArgb: leftArgb,
      rightArgb: rightArgb,
      diagMode: widget.diagMode,
      diagStrength: widget.diagStrength,
      diagWidth: widget.diagWidth,
      diagDensity: widget.diagDensity,
    );
    if (rgba == null) return;

    _decoding = true;
    ui.decodeImageFromPixels(
      rgba,
      fbW,
      fbH,
      ui.PixelFormat.rgba8888,
      (img) {
        _decoding = false;
        if (_disposed) {
          img.dispose();
          return;
        }
        final old = _image;
        _image = img;
        old?.dispose();
        _frameTick.value++;
        if (_pendingRender) {
          _pendingRender = false;
          _renderFrame();
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ov = _overlayRect();
    if (ov.width <= 0 || ov.height <= 0) return const SizedBox.shrink();
    return Stack(
      children: [
        Positioned.fromRect(
          rect: ov,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _Hands3dImagePainter(
                repaint: _frameTick,
                imageProvider: () => _image,
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ],
    );
  }
}

class _Hands3dImagePainter extends CustomPainter {
  _Hands3dImagePainter({
    required Listenable repaint,
    required this.imageProvider,
  }) : super(repaint: repaint);

  final ui.Image? Function() imageProvider;

  @override
  void paint(Canvas canvas, Size size) {
    final img = imageProvider();
    if (img == null) return;
    final src = Offset.zero & Size(img.width.toDouble(), img.height.toDouble());
    final dst = Offset.zero & size;
    canvas.drawImageRect(
      img,
      src,
      dst,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(covariant _Hands3dImagePainter oldDelegate) =>
      oldDelegate.imageProvider != imageProvider;
}
