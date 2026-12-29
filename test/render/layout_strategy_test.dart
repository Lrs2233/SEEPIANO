import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/render/layout_strategy.dart';
import 'package:midi_waterfall/render/waterfall_config.dart';

Note note(int key) => Note(
      id: 0,
      track: 0,
      channel: 0,
      key: key,
      tickOn: 0,
      tickOff: 480,
      velocity: 100,
    );

void main() {
  const config = WaterfallConfig();
  const size = Size(880, 500);
  const s = VerticalLayout();

  test('竖向：命中线、键盘区域与音符投影', () {
    expect(s.hitLine(size, config), closeTo(350, 1e-9));
    expect(s.keyboardRect(size, config), const Rect.fromLTRB(0, 350, 880, 500));

    // 钢琴布局：白键均分（52 白键）→ 880/52 ≈ 16.923；C4(60) 是第 23 个白键（0 起）
    // → left = 23*880/52，right = 24*880/52
    // on=2s off=3s now=0.5s pps=150：
    // yOn = 350 - 1.5*150 = 125；yOff = 350 - 2.5*150 = -25（裁剪到 0）
    final r = s.noteRect(note(60), 2, 3, 0.5, size, config);
    expect(r, isNotNull);
    expect(r!.left, closeTo(23 * 880 / 52, 1e-9));
    expect(r.right, closeTo(24 * 880 / 52, 1e-9));
    expect(r.top, closeTo(0, 1e-9));
    expect(r.bottom, closeTo(125, 1e-9));
  });

  test('已播完 / 太远的音符返回 null', () {
    expect(s.noteRect(note(60), 0, 1, 5, size, config), isNull);
    expect(s.noteRect(note(60), 100, 101, 0, size, config), isNull);
  });

  test('正在发声的音符块可见（被命中线裁剪）', () {
    // on=0 off=1 now=0.5：yOn=425→裁剪 350；yOff=275
    final r = s.noteRect(note(60), 0, 1, 0.5, size, config);
    expect(r, isNotNull);
    expect(r!.top, closeTo(275, 1e-9));
    expect(r.bottom, closeTo(350, 1e-9));
  });

  test('横向缩放/平移映射（zoom=2, scrollKeys=10）', () {
    const z = WaterfallConfig(zoom: 2, scrollKeys: 10);
    // 平均键宽（徽章尺寸参考）：880/88*2 = 20
    expect(z.keyWidth(880), closeTo(20, 1e-9));
    // 白键数 52；zoom=2 → 可见 26 个白键 → maxScroll = 52-26 = 26
    expect(z.whiteKeyCount, 52);
    expect(z.maxScrollKeys, closeTo(26, 1e-9));

    const w = 880 / 52 * 2; // 白键宽 33.846
    // key 48 (C3) 是第 16 个白键 → left = 16w - 10w = 6w
    final r = s.noteRect(note(48), 2, 3, 0.5, size, z);
    expect(r, isNotNull);
    expect(r!.left, closeTo(6 * w, 1e-9));
    expect(r.right, closeTo(7 * w, 1e-9));

    // 黑键 49 (C#3) 叠在第 16/17 白键交界处，宽 0.62 白键
    final b = s.noteRect(note(49), 2, 3, 0.5, size, z);
    expect(b, isNotNull);
    expect(b!.width, closeTo(0.62 * w, 1e-9));
    expect(b.left + b.width / 2, closeTo(17 * w - 10 * w, 1e-9));

    // key 21（第 0 个白键）完全在左侧视野外 → null
    expect(s.noteRect(note(21), 2, 3, 0.5, size, z), isNull);
    // key 83（第 36 个白键）完全在右侧视野外 → null
    expect(s.noteRect(note(83), 2, 3, 0.5, size, z), isNull);
    // key 81（第 35 个白键）→ left = (35-10)w 可见
    expect(
        s.noteRect(note(81), 2, 3, 0.5, size, z)?.left, closeTo(25 * w, 1e-9));
  });
}
