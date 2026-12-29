import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:midi_waterfall/ui/about_page.dart';

void main() {
  testWidgets('关于页面：版本号 + 两位开发者 + 两个头像', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AboutPage()));
    expect(find.text('SEEPIANO'), findsOneWidget);
    expect(find.textContaining('版本 ${AboutPage.appVersion}'), findsOneWidget);
    expect(find.text('Lrs2233'), findsOneWidget);
    expect(find.text('小肥鱼'), findsOneWidget);
    expect(find.text('DeepSeek v4.1 Flash'), findsOneWidget);
    expect(find.byType(CircleAvatar), findsNWidgets(2));
  });
}
