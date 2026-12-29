import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:midi_waterfall/ui/theme/app_theme.dart';

void main() {
  test('至少 6 套 Material You 种子配色，浅/深色均可构建主题', () {
    expect(kPaletteSeeds.length, greaterThanOrEqualTo(6));
    for (final p in kPaletteSeeds) {
      final light = buildAppTheme(seed: p.seed, brightness: Brightness.light);
      final dark = buildAppTheme(seed: p.seed, brightness: Brightness.dark);
      expect(light.colorScheme.brightness, Brightness.light);
      expect(dark.colorScheme.brightness, Brightness.dark);
      expect(light.useMaterial3, isTrue);
    }
  });
}
