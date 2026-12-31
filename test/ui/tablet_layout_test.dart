import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:midi_waterfall/app/settings.dart';
import 'package:midi_waterfall/core/demo/demo_song.dart';
import 'package:midi_waterfall/ui/player_screen.dart';
import 'package:midi_waterfall/ui/home_screen.dart';
import 'package:midi_waterfall/ui/settings_page.dart';

Widget _wrap(SettingsController settings, Widget child) => SettingsScope(
      notifier: settings,
      child: MaterialApp(home: child),
    );

void main() {
  for (final sz in [
    const Size(1280, 800),
    const Size(800, 1280),
    const Size(1024, 768)
  ]) {
    testWidgets('平板尺寸 $sz PlayerScreen 无溢出', (tester) async {
      tester.view.physicalSize = sz * 2;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final settings = SettingsController();
      await tester
          .pumpWidget(_wrap(settings, PlayerScreen(song: buildDemoSong())));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: 'PlayerScreen $sz');
    });
    testWidgets('平板尺寸 $sz HomeScreen 无溢出', (tester) async {
      tester.view.physicalSize = sz * 2;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final settings = SettingsController();
      await tester.pumpWidget(_wrap(settings, const HomeScreen()));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: 'HomeScreen $sz');
    });
    testWidgets('平板尺寸 $sz SettingsPage 无溢出', (tester) async {
      tester.view.physicalSize = sz * 2;
      tester.view.devicePixelRatio = 2.0;
      addTearDown(tester.view.reset);
      final settings = SettingsController();
      await tester.pumpWidget(_wrap(settings, const SettingsPage()));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: 'SettingsPage $sz');
    });
  }
}
