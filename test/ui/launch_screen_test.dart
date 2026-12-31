import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:midi_waterfall/app/settings.dart';
import 'package:midi_waterfall/ui/launch_screen.dart';

Widget _wrap(SettingsController settings, Widget child) => SettingsScope(
      notifier: settings,
      child: MaterialApp(home: child),
    );

void main() {
  testWidgets('启动页：显示品牌与进度，结束后进入首页', (tester) async {
    final settings = SettingsController();
    await tester.pumpWidget(_wrap(settings, const LaunchScreen()));
    expect(find.text('SEEPIANO'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    // 启动页里有真实文件 I/O（查 SF2 缓存）→ 交替 runAsync / pump 推进。
    for (var i = 0; i < 12; i++) {
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pump(const Duration(seconds: 1));
      if (find.text('打开 MIDI').evaluate().isNotEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.text('打开 MIDI'), findsOneWidget);
  });
}
