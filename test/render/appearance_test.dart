import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/render/appearance.dart';

import '../core/helpers.dart';

void main() {
  test('配色规则匹配：手 / 音高范围，先匹配先生效', () {
    final song = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 0, 480],
      <int>[48, 480, 960],
    ]);
    HandAssigner.assign(song, splitKey: 60);
    final n60 = song.notes.firstWhere((n) => n.key == 60);
    final n48 = song.notes.firstWhere((n) => n.key == 48);

    const cfg = AppearanceConfig(rules: <NoteColorRule>[
      NoteColorRule(hand: 'left', color: 0xFF00FF00),
      NoteColorRule(minKey: 60, maxKey: 64, color: 0xFFFF0000),
    ]);
    expect(cfg.colorFor(n48), 0xFF00FF00);
    expect(cfg.colorFor(n60), 0xFFFF0000);

    // 空配置 → 无匹配（用默认调色板）
    expect(const AppearanceConfig().colorFor(n60), isNull);
  });

  test('轨道规则匹配', () {
    final song = buildSong(<List<int>>[
      <int>[60, 0, 480],
    ]);
    final n = song.notes.first; // track 0
    const cfg = AppearanceConfig(rules: <NoteColorRule>[
      NoteColorRule(track: 0, color: 0xFF112233),
    ]);
    expect(cfg.colorFor(n), 0xFF112233);
    final n2 = Note(
      id: 99,
      track: 3,
      channel: 0,
      key: 60,
      tickOn: 0,
      tickOff: 480,
      velocity: 100,
    );
    expect(cfg.colorFor(n2), isNull);
  });

  test('AppearanceConfig JSON 往返', () {
    const cfg = AppearanceConfig(
      rules: <NoteColorRule>[
        NoteColorRule(hand: 'right', color: 0xFF123456),
        NoteColorRule(track: 2, minKey: 30, maxKey: 60, color: 0xFF654321),
      ],
      glow: false,
      imagePath: r'D:\img.png',
      imageOpacity: 0.4,
      autoDegrade: false,
    );
    final back = AppearanceConfig.fromJson(cfg.toJson());
    expect(back.glow, isFalse);
    expect(back.imagePath, r'D:\img.png');
    expect(back.imageOpacity, 0.4);
    expect(back.autoDegrade, isFalse);
    expect(back.rules.length, 2);
    expect(back.rules[0].hand, 'right');
    expect(back.rules[1].track, 2);
    expect(back.rules[1].minKey, 30);
    expect(back.rules[1].color, 0xFF654321);
  });

  test('NoteColorRule describe / 空规则', () {
    const r =
        NoteColorRule(hand: 'left', track: 2, minKey: 48, maxKey: 72, color: 0);
    expect(r.describe(), contains('左手'));
    expect(r.describe(), contains('轨道 2'));
    expect(r.describe(), contains('48–72'));
    expect(const NoteColorRule(color: 0).isEmpty, isTrue);
  });
}
