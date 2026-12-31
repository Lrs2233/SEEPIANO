import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:midi_waterfall/ui/about_page.dart';

void main() {
  testWidgets('关于页面：版本号 + 开发者 Lrs2233（仅一位）', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: AboutPage()));
    expect(find.text('SEEPIANO'), findsOneWidget);
    expect(find.textContaining('版本 ${AboutPage.appVersion}'), findsOneWidget);
    expect(find.text('Lrs2233'), findsOneWidget);
    expect(find.text('小肥鱼'), findsNothing);
    expect(find.byType(CircleAvatar), findsOneWidget);
  });
}
