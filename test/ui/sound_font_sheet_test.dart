import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:midi_waterfall/app/settings.dart';
import 'package:midi_waterfall/ui/sound_font_sheet.dart';

void main() {
  testWidgets('无原生引擎时音色弹层给出提示且按钮禁用', (tester) async {
    final settings = SettingsController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SoundFontSheet(engine: null, settings: settings)),
      ),
    );
    expect(find.text('音色（SoundFont）'), findsOneWidget);
    expect(find.textContaining('未找到原生音频引擎'), findsOneWidget);
    final btn =
        tester.widget<FilledButton>(find.byKey(const Key('pickSf2Button')));
    expect(btn.onPressed, isNull);
  });
}
