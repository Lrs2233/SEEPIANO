import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/app/settings.dart';
import 'package:midi_waterfall/main.dart';

void main() {
  testWidgets('应用启动到首页', (tester) async {
    await tester.pumpWidget(
        MidiWaterfallApp(settings: SettingsController(), showLaunch: false));
    expect(find.text('打开 MIDI'), findsOneWidget);
    expect(find.byKey(const Key('demoButton')), findsOneWidget);
  });

  testWidgets('演示曲可进入播放器', (tester) async {
    await tester.pumpWidget(
        MidiWaterfallApp(settings: SettingsController(), showLaunch: false));
    await tester.tap(find.byKey(const Key('demoButton')));
    // 进入播放页后会有"指法优化中"的不定进度指示（持续动画），不能 pumpAndSettle。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('playPause')), findsOneWidget);
  });
}
