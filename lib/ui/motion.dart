import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Material 3 动效 token：时长 + emphasized 曲线族。
class AppMotion {
  static const Duration short2 = Duration(milliseconds: 100);
  static const Duration short4 = Duration(milliseconds: 200);
  static const Duration medium2 = Duration(milliseconds: 300);
  static const Duration long2 = Duration(milliseconds: 500);

  /// Material 3 emphasized（快出慢入）。
  static const Curve emphasized = Cubic(0.2, 0.0, 0.0, 1.0);
  static const Curve emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1.0);
  static const Curve emphasizedAccelerate = Cubic(0.3, 0.0, 0.8, 0.15);
  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);
}

/// Material Motion 风格：从按钮中心 **圆形扩张** 到下一个页面（circular reveal）。
/// opaque: false + 透明 barrier → 旧页面在衔接完成前保持可见、不销毁，不叠加黑色蒙版。
/// 在 Android 上同时支持系统预测性返回手势（边缘滑动跟手缩放/圆角，按钮返回仍保持圆形收缩）。
Route<T> expandFromButtonRoute<T>({
  required Rect buttonRect,
  required WidgetBuilder builder,
}) {
  return _ExpandFromButtonPageRoute<T>(
    buttonRect: buttonRect,
    builder: builder,
  );
}

class _ExpandFromButtonPageRoute<T> extends PageRoute<T> {
  _ExpandFromButtonPageRoute({
    required this.buttonRect,
    required this.builder,
  });

  final Rect buttonRect;
  final WidgetBuilder builder;

  @override
  bool get opaque => false;

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  String? get barrierLabel => null;

  @override
  bool get barrierDismissible => false;

  @override
  bool get maintainState => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 460);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 340);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return builder(context);
  }

  Widget _buildCircleReveal(
    BuildContext context,
    Animation<double> animation,
    Widget child,
  ) {
    final curved = CurvedAnimation(
      parent: animation,
      curve: AppMotion.emphasizedDecelerate,
      reverseCurve: AppMotion.emphasizedAccelerate,
    );
    return AnimatedBuilder(
      animation: curved,
      child: child,
      builder: (context, child) {
        final t = curved.value.clamp(0.0, 1.0);
        final size = MediaQuery.sizeOf(context);
        final c = buttonRect.center;
        final dx = math.max(c.dx, size.width - c.dx);
        final dy = math.max(c.dy, size.height - c.dy);
        final maxR = math.sqrt(dx * dx + dy * dy) + 8;
        return ClipPath(
          clipper: _CircleRevealClipper(center: c, radius: maxR * t),
          child: child,
        );
      },
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (Theme.of(context).platform != TargetPlatform.android) {
      return _buildCircleReveal(context, animation, child);
    }
    return _PredictiveBackCustomTransition(
      route: this,
      animation: animation,
      fallbackBuilder: (ctx, anim, content) =>
          _buildCircleReveal(ctx, anim, content),
      child: child,
    );
  }
}

/// 为自定义 [PageRoute] 接入 Android 14+ 预测性返回手势：
/// - 未处于边缘返回手势时，原样走 [fallbackBuilder]（如圆形扩张/收缩）。
/// - 触发系统预测性返回手势时，跟随手指进度实时缩放、偏移并裁出屏幕圆角，露出下方页面。
class _PredictiveBackCustomTransition extends StatefulWidget {
  const _PredictiveBackCustomTransition({
    required this.route,
    required this.animation,
    required this.fallbackBuilder,
    required this.child,
  });

  final PageRoute<dynamic> route;
  final Animation<double> animation;
  final Widget Function(
    BuildContext context,
    Animation<double> animation,
    Widget child,
  ) fallbackBuilder;
  final Widget child;

  @override
  State<_PredictiveBackCustomTransition> createState() =>
      _PredictiveBackCustomTransitionState();
}

class _PredictiveBackCustomTransitionState
    extends State<_PredictiveBackCustomTransition> with WidgetsBindingObserver {
  static const double _kMinScale = 0.90;
  static const double _kDivisionFactor = 20.0;
  static const double _kMargin = 8.0;
  static const double _kFallbackCornerRadius = 32.0;

  PredictiveBackEvent? _startEvent;
  PredictiveBackEvent? _currentEvent;
  bool _committing = false;
  SwipeEdge _lastSwipeEdge = SwipeEdge.left;
  Offset _lastDragOffset = Offset.zero;
  double _lastDragScale = 1.0;

  bool get _isEnabled =>
      widget.route.isCurrent && widget.route.popGestureEnabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    if (backEvent.isButtonEvent || !_isEnabled) return false;
    widget.route.handleStartBackGesture(progress: 1.0 - backEvent.progress);
    if (mounted) {
      setState(() {
        _committing = false;
        _startEvent = backEvent;
        _currentEvent = backEvent;
        _lastSwipeEdge = backEvent.swipeEdge;
      });
    }
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    widget.route.handleUpdateBackGestureProgress(
      progress: 1.0 - backEvent.progress,
    );
    if (mounted) {
      setState(() {
        _currentEvent = backEvent;
        _lastSwipeEdge = backEvent.swipeEdge;
      });
    }
  }

  @override
  void handleCancelBackGesture() {
    widget.route.handleCancelBackGesture();
    if (mounted) {
      setState(() {
        _committing = false;
        _startEvent = null;
        _currentEvent = null;
      });
    }
  }

  @override
  void handleCommitBackGesture() {
    if (mounted) {
      setState(() {
        _committing = true;
        _startEvent = null;
        _currentEvent = null;
      });
    }
    widget.route.handleCommitBackGesture();
  }

  double _yShift(double screenHeight) {
    final startY = _startEvent?.touchOffset?.dy ?? 0.0;
    final curY = _currentEvent?.touchOffset?.dy ?? startY;
    final maxShift =
        math.max(0.0, (screenHeight / _kDivisionFactor) - _kMargin);
    final raw = curY - startY;
    final t = Curves.easeOut.transform(
      clampDouble(raw.abs() / math.max(1.0, screenHeight), 0.0, 1.0),
    );
    return clampDouble(t * raw.sign * maxShift, -maxShift, maxShift);
  }

  @override
  Widget build(BuildContext context) {
    final inGesture = widget.route.popGestureInProgress;
    if (!inGesture && !_committing) {
      return widget.fallbackBuilder(context, widget.animation, widget.child);
    }

    return AnimatedBuilder(
      animation: widget.animation,
      child: widget.child,
      builder: (context, child) {
        final size = MediaQuery.sizeOf(context);
        final progress = (1.0 - widget.animation.value).clamp(0.0, 1.0);
        final xMax = math.max(0.0, (size.width / _kDivisionFactor) - _kMargin);
        final sign = _lastSwipeEdge == SwipeEdge.right ? -1.0 : 1.0;

        final double scale;
        final Offset offset;
        final double opacity;
        if (_committing) {
          final t = AppMotion.emphasizedAccelerate.transform(progress);
          scale = _lastDragScale;
          offset = Offset.lerp(
                _lastDragOffset,
                Offset(_lastDragOffset.dx + sign * size.width * 0.08,
                    _lastDragOffset.dy),
                t,
              ) ??
              _lastDragOffset;
          opacity = (1.0 - t).clamp(0.0, 1.0);
        } else {
          scale = 1.0 - (1.0 - _kMinScale) * progress;
          offset = Offset(sign * xMax * progress, _yShift(size.height));
          _lastDragScale = scale;
          _lastDragOffset = offset;
          opacity = 1.0;
        }

        final radii = MediaQuery.displayCornerRadiiOf(context) ??
            BorderRadius.circular(_kFallbackCornerRadius * progress);

        return Transform.scale(
          scale: scale,
          child: Transform.translate(
            offset: offset,
            child: Opacity(
              opacity: opacity,
              child: ClipRRect(
                borderRadius: radii,
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _CircleRevealClipper extends CustomClipper<Path> {
  _CircleRevealClipper({required this.center, required this.radius});
  final Offset center;
  final double radius;

  @override
  Path getClip(Size size) =>
      Path()..addOval(Rect.fromCircle(center: center, radius: radius));

  @override
  bool shouldReclip(covariant _CircleRevealClipper old) =>
      old.center != center || old.radius != radius;
}

/// Material Motion：Shared Axis（横向）页面转场。
/// - Android：走 [MaterialPageRoute] + 主题中的 [PredictiveBackPageTransitionsBuilder]，
///   原生支持 Android 14+ 预测性返回手势与 M3 FadeForwards 转场。
/// - 桌面等其它平台：保留横向 Shared Axis 转场。
Route<T> sharedAxisRoute<T>({required WidgetBuilder builder}) {
  if (defaultTargetPlatform == TargetPlatform.android) {
    return MaterialPageRoute<T>(builder: builder);
  }
  return PageRouteBuilder<T>(
    transitionDuration: AppMotion.medium2,
    reverseTransitionDuration: AppMotion.medium2,
    pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final inAnim = CurvedAnimation(
        parent: animation,
        curve: AppMotion.emphasizedDecelerate,
        reverseCurve: AppMotion.emphasizedAccelerate,
      );
      final outAnim = CurvedAnimation(
        parent: secondaryAnimation,
        curve: AppMotion.emphasizedDecelerate,
        reverseCurve: AppMotion.emphasizedAccelerate,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.08, 0),
          end: Offset.zero,
        ).animate(inAnim),
        child: FadeTransition(
          opacity: Tween<double>(begin: 0.0, end: 1.0).animate(inAnim),
          child: SlideTransition(
            position: Tween<Offset>(
              begin: Offset.zero,
              end: const Offset(-0.05, 0),
            ).animate(outAnim),
            child: FadeTransition(
              opacity: Tween<double>(begin: 1.0, end: 0.0).animate(outAnim),
              child: child,
            ),
          ),
        ),
      );
    },
  );
}

/// 尊重系统 reduced-motion 偏好。
Duration motionDuration(BuildContext context, Duration normal) {
  final disable = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
  return disable ? Duration.zero : normal;
}
