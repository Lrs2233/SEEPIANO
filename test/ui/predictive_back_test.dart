import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:midi_waterfall/ui/motion.dart';
import 'package:midi_waterfall/ui/theme/app_theme.dart';

Future<void> _sendBackGesture(
  WidgetTester tester,
  String method, [
  Map<String, dynamic>? args,
]) async {
  final msg = const StandardMethodCodec().encodeMethodCall(
    MethodCall(method, args),
  );
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/backgesture',
    msg,
    (ByteData? _) {},
  );
}

void main() {
  test('Android 主题启用 PredictiveBackPageTransitionsBuilder', () {
    final theme = buildAppTheme(
      seed: kPaletteSeeds.first.seed,
      brightness: Brightness.light,
    );
    expect(
      theme.pageTransitionsTheme.builders[TargetPlatform.android],
      isA<PredictiveBackPageTransitionsBuilder>(),
    );
  });

  test('AndroidManifest 启用 android:enableOnBackInvokedCallback="true"', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:enableOnBackInvokedCallback="true"'));
  });

  test('sharedAxisRoute 在 Android 返回 MaterialPageRoute，桌面返回 PageRouteBuilder',
      () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final androidRoute =
          sharedAxisRoute<void>(builder: (_) => const SizedBox());
      expect(androidRoute, isA<MaterialPageRoute<void>>());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      final winRoute = sharedAxisRoute<void>(builder: (_) => const SizedBox());
      expect(winRoute, isA<PageRouteBuilder<void>>());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Android sharedAxisRoute 响应预测性返回手势（取消保留 / 提交返回）', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          theme: buildAppTheme(
            seed: kPaletteSeeds.first.seed,
            brightness: Brightness.light,
          ),
          home: const Scaffold(body: Text('首页')),
        ),
      );

      navKey.currentState!.push(
        sharedAxisRoute<void>(
          builder: (_) => const Scaffold(body: Text('子页面')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('子页面'), findsOneWidget);

      // 1) 开始预测返回并取消 → 停留在子页面
      await _sendBackGesture(tester, 'startBackGesture', <String, dynamic>{
        'touchOffset': <double>[12.0, 240.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await _sendBackGesture(
        tester,
        'updateBackGestureProgress',
        <String, dynamic>{
          'touchOffset': <double>[90.0, 250.0],
          'progress': 0.4,
          'swipeEdge': 0,
        },
      );
      await tester.pump();
      await _sendBackGesture(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('子页面'), findsOneWidget);

      // 2) 开始预测返回并提交 → 返回首页
      await _sendBackGesture(tester, 'startBackGesture', <String, dynamic>{
        'touchOffset': <double>[12.0, 240.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await _sendBackGesture(
        tester,
        'updateBackGestureProgress',
        <String, dynamic>{
          'touchOffset': <double>[160.0, 260.0],
          'progress': 0.7,
          'swipeEdge': 0,
        },
      );
      await tester.pump();
      await _sendBackGesture(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('子页面'), findsNothing);
      expect(find.text('首页'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Android expandFromButtonRoute 响应预测性返回手势（取消保留 / 提交返回）',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final navKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          theme: buildAppTheme(
            seed: kPaletteSeeds.first.seed,
            brightness: Brightness.light,
          ),
          home: const Scaffold(body: Text('播放页')),
        ),
      );

      navKey.currentState!.push(
        expandFromButtonRoute<void>(
          buttonRect: const Rect.fromLTWH(320, 12, 48, 48),
          builder: (_) => const Scaffold(body: Text('设置页')),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('设置页'), findsOneWidget);

      // 1) 开始预测返回并取消 → 停留在设置页
      await _sendBackGesture(tester, 'startBackGesture', <String, dynamic>{
        'touchOffset': <double>[12.0, 200.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await _sendBackGesture(
        tester,
        'updateBackGestureProgress',
        <String, dynamic>{
          'touchOffset': <double>[110.0, 220.0],
          'progress': 0.45,
          'swipeEdge': 0,
        },
      );
      await tester.pump();
      await _sendBackGesture(tester, 'cancelBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('设置页'), findsOneWidget);

      // 2) 开始预测返回并提交 → 返回播放页
      await _sendBackGesture(tester, 'startBackGesture', <String, dynamic>{
        'touchOffset': <double>[12.0, 200.0],
        'progress': 0.0,
        'swipeEdge': 0,
      });
      await tester.pump();
      await _sendBackGesture(
        tester,
        'updateBackGestureProgress',
        <String, dynamic>{
          'touchOffset': <double>[180.0, 210.0],
          'progress': 0.75,
          'swipeEdge': 0,
        },
      );
      await tester.pump();
      await _sendBackGesture(tester, 'commitBackGesture');
      await tester.pumpAndSettle();
      expect(find.text('设置页'), findsNothing);
      expect(find.text('播放页'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
