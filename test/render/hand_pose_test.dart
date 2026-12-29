import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/render/hand_painter.dart';
import 'package:midi_waterfall/render/waterfall_config.dart';

import '../core/helpers.dart';

void main() {
  group('handPoseAt', () {
    late Song song;

    setUp(() {
      song = buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[64, 240, 720],
      ]);
      HandAssigner.assign(song, splitKey: 60);
      // 固定手指分配便于断言：C4 → 1 指，E4 → 3 指（都是右手）
      final byKey = <int, Note>{for (final n in song.notes) n.key: n};
      byKey[60]!.finger = 1;
      byKey[64]!.finger = 3;
    });

    test('按下中的手指 → pressed=true，锚点=按下键平均值', () {
      final pose = handPoseAt(song, 300, Hand.right)!;
      expect(pose.fingers[1].key, 60);
      expect(pose.fingers[1].pressed, isTrue);
      expect(pose.fingers[3].key, 64);
      expect(pose.fingers[3].pressed, isTrue);
      expect(pose.anchorKey, closeTo(62, 1e-9));
      // 左手没有音符 → null
      expect(handPoseAt(song, 300, Hand.left), isNull);
    });

    test('抬起后 → pressed=false，但附近仍有悬停落点', () {
      // nowTick=500：C4 已过 tickOff(480)，E4 仍按下
      final pose = handPoseAt(song, 500, Hand.right)!;
      expect(pose.fingers[1].key, 60);
      expect(pose.fingers[1].pressed, isFalse);
      expect(pose.fingers[3].key, 64);
      expect(pose.fingers[3].pressed, isTrue);
      // 锚点 = 所有有落点手指的平均（含刚抬起的悬停指）
      expect(pose.anchorKey, closeTo(62, 1e-9));
    });

    test('很久以后 → 手仍在（停在最后一键，不再因长休止消失）', () {
      final p = handPoseAt(song, 5000, Hand.right);
      expect(p, isNotNull);
      expect(p!.fingers[1].key, 60);
      expect(p.fingers[1].pressed, isFalse);
    });

    test('按压缓动 press：起音 50ms 内 0→1，抬指 80ms 内 1→0', () {
      final p0 = handPoseAt(song, 0, Hand.right)!;
      expect(p0.fingers[1].pressed, isTrue);
      expect(p0.fingers[1].press, closeTo(0, 1e-9));

      final p300 = handPoseAt(song, 300, Hand.right)!;
      expect(p300.fingers[1].press, closeTo(1, 1e-9));

      final p500 = handPoseAt(song, 500, Hand.right)!;
      expect(p500.fingers[1].pressed, isFalse);
      expect(p500.fingers[1].press, greaterThan(0));
      expect(p500.fingers[1].press, lessThan(1));
    });

    test('预备动作：下一音起音前手指已开始滑向目标键', () {
      final s2 = buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[64, 960, 1440],
      ]);
      HandAssigner.assign(s2, splitKey: 60);
      // 同一根手指（1 指）连弹 C4 → E4
      s2.notes[0].finger = 1;
      s2.notes[1].finger = 1;

      // tick 600（0.625s）：还没进入预备窗（lead≈0.30s → start≈0.70s）→ 仍在 C4
      final before = handPoseAt(s2, 600, Hand.right)!;
      expect(before.fingers[1].key, closeTo(60, 1e-9));

      // tick 900（0.9375s）：已在移动中（在 60 与 64 之间）
      final mid = handPoseAt(s2, 900, Hand.right)!;
      expect(mid.fingers[1].key!, greaterThan(60.5));
      expect(mid.fingers[1].key!, lessThan(64.0));
      expect(mid.fingers[1].pressed, isFalse);

      // tick 1000：已到 E4 并按下
      final at = handPoseAt(s2, 1000, Hand.right)!;
      expect(at.fingers[1].key, closeTo(64, 1e-9));
      expect(at.fingers[1].pressed, isTrue);
    });
  });

  test('keyCenterX', () {
    // 钢琴布局：白键均分 880/52；C4(60) 是第 23 个白键 → 中心 = 23.5*880/52
    expect(keyCenterX(60, const WaterfallConfig(), 880),
        closeTo(23.5 * 880 / 52, 1e-9));
  });
}
