import 'dart:math' as math;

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
Route<T> expandFromButtonRoute<T>({
  required Rect buttonRect,
  required WidgetBuilder builder,
}) {
  return PageRouteBuilder<T>(
    opaque: false,
    barrierColor: Colors.transparent,
    barrierDismissible: false,
    transitionDuration: const Duration(milliseconds: 460),
    reverseTransitionDuration: const Duration(milliseconds: 340),
    pageBuilder: (context, animation, secondaryAnimation) => builder(context),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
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
          final size = MediaQuery.of(context).size;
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
    },
  );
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
/// 新页自右侧滑入并淡入；被覆盖的旧页向左轻退并淡出。曲线使用 Material 3 emphasized。
Route<T> sharedAxisRoute<T>({required WidgetBuilder builder}) {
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
