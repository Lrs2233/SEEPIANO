import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/app/backdrop.dart';
import 'package:midi_waterfall/app/settings.dart';

void main() {
  test('AppSettings JSON 往返', () {
    const original = AppSettings(
      seedIndex: 3,
      themeModeIndex: 2,
      pixelsPerSecond: 220,
      speedPercent: 75,
      showLeftHand: false,
      showFingering: true,
      seedChosen: true,
      recentMidis: <String>[r'D:\a.mid', r'D:\b.mid'],
      sf2Path: r'D:\soundfonts\test.sf2',
      sf2Preset: 3,
    );
    final restored = AppSettings.fromJson(original.toJson());
    expect(restored.seedIndex, 3);
    expect(restored.themeModeIndex, 2);
    expect(restored.themeMode.name, 'dark');
    expect(restored.pixelsPerSecond, 220);
    expect(restored.speedPercent, 75);
    expect(restored.showLeftHand, isFalse);
    expect(restored.showRightHand, isFalse);
    expect(restored.showFingering, isTrue);
    expect(restored.seedChosen, isTrue);
    expect(restored.recentMidis, <String>[r'D:\a.mid', r'D:\b.mid']);
    expect(restored.sf2Path, r'D:\soundfonts\test.sf2');
    expect(restored.sf2Preset, 3);
  });

  test('SettingsController 落盘并重新加载', () async {
    final dir = await Directory.systemTemp.createTemp('mw_settings_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final path = '${dir.path}${Platform.pathSeparator}settings.json';
    final c1 = SettingsController(filePath: path);
    await c1.load();
    expect(c1.value.seedIndex, 0);
    await c1.update(c1.value.copyWith(seedIndex: 4, speedPercent: 125));
    final c2 = SettingsController(filePath: path);
    await c2.load();
    expect(c2.value.seedIndex, 4);
    expect(c2.value.speedPercent, 125);
  });

  test('默认设置：浅色主题 / 未主动选配色 / 无最近播放', () {
    const d = AppSettings();
    expect(d.themeModeIndex, 1);
    expect(d.seedChosen, isFalse);
    expect(d.recentMidis, isEmpty);
    expect(d.showFingering, isFalse);
  });

  test('BackdropConfig JSON 往返（裁剪/模糊/蒙版）', () {
    const b = BackdropConfig(
      path: r'D:\bg.png',
      zoom: 1.5,
      offsetX: 0.2,
      offsetY: -0.3,
      blur: 8,
      mask: 0.4,
    );
    final r = BackdropConfig.fromJson(b.toJson());
    expect(r.path, r'D:\bg.png');
    expect(r.zoom, 1.5);
    expect(r.offsetX, 0.2);
    expect(r.offsetY, -0.3);
    expect(r.blur, 8);
    expect(r.mask, 0.4);
    expect(r.enabled, isTrue);
    expect(const BackdropConfig().enabled, isFalse);
  });
}
