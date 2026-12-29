import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:midi_waterfall/app/settings.dart';
import 'package:midi_waterfall/core/demo/demo_song.dart';
import 'package:midi_waterfall/ui/player_screen.dart';

Widget _wrap(SettingsController settings, Widget child) => SettingsScope(
      notifier: settings,
      child: MaterialApp(home: child),
    );

void main() {
  testWidgets('播放器：顶部控制区 + 波浪进度条 + 播放/暂停', (tester) async {
    final settings = SettingsController();
    await tester
        .pumpWidget(_wrap(settings, PlayerScreen(song: buildDemoSong())));

    expect(find.byKey(const Key('playPause')), findsOneWidget);
    expect(find.byKey(const Key('exitButton')), findsOneWidget);
    expect(find.byKey(const Key('seekSlider')), findsOneWidget);
    expect(find.byKey(const Key('percentSlider')), findsOneWidget);
    expect(find.byKey(const Key('soundFontButton')), findsOneWidget);
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

    await tester.tap(find.byKey(const Key('playPause')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

    await tester.tap(find.byKey(const Key('playPause')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget);

    await tester.tap(find.byKey(const Key('stopButton')));
    await tester.pump();
    expect(find.textContaining('0:00 / '), findsOneWidget);
  });

  testWidgets('百分比改变 → BPM 绝对读数联动', (tester) async {
    final settings = SettingsController();
    await tester
        .pumpWidget(_wrap(settings, PlayerScreen(song: buildDemoSong())));
    expect(find.textContaining('♩=120'), findsOneWidget);

    await settings.update(settings.value.copyWith(speedPercent: 50));
    await tester.pump();
    expect(find.textContaining('♩=60'), findsOneWidget);
  });
}
