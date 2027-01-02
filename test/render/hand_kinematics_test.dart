import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:midi_waterfall/app/settings.dart';
import 'package:midi_waterfall/core/demo/demo_song.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';
import 'package:midi_waterfall/render/hand_kinematics.dart';
import 'package:midi_waterfall/render/hand_painter.dart';
import 'package:midi_waterfall/render/waterfall_config.dart';
import 'package:midi_waterfall/ui/hands3d_overlay.dart';
import 'package:midi_waterfall/ui/player_screen.dart';
import 'package:midi_waterfall/ui/theme/app_theme.dart';

void main() {
  test('默认手模 assets/models/hand_default.glb 存在且为合法 glTF 2.0 二进制', () {
    final f = File(kDefaultHandGlbAsset);
    expect(f.existsSync(), isTrue);
    final bytes = f.readAsBytesSync();
    expect(bytes.length, greaterThan(1024));
    // GLB magic 'glTF' = 0x46546C67, version = 2
    final bd = ByteData.sublistView(bytes);
    expect(bd.getUint32(0, Endian.little), 0x46546C67);
    expect(bd.getUint32(4, Endian.little), 2);
  });

  test('IndexedHandTrack.poseAt 对活跃手指准确命中，且闲置手指不粘滞旧八度', () {
    final song = buildDemoSong();
    HandAssigner.assign(song);
    final track = IndexedHandTrack.build(song);

    for (final tick in <int>[0, 120, 480, 960, 1920, 3200]) {
      for (final hand in Hand.values) {
        final a = handPoseAt(song, tick, hand);
        final b = track.poseAt(tick, hand);
        if (a == null) {
          expect(b, isNull);
          continue;
        }
        expect(b, isNotNull);
        for (var f = 1; f <= 5; f++) {
          expect(b!.fingers[f].pressed, a.fingers[f].pressed);
          expect(b.fingers[f].press, closeTo(a.fingers[f].press, 1e-6));
          if (a.fingers[f].pressed) {
            expect(b.fingers[f].key!, closeTo(a.fingers[f].key!, 1e-6));
          }
        }
      }
    }
  });

  test('midiKeyToWhiteKeyX 与 WaterfallConfig.keySpan 白键/黑键中心严格对齐', () {
    const cfg = WaterfallConfig();
    const width = 1040.0; // 每白键刚好 20px
    for (var k = 21; k <= 108; k++) {
      final span = cfg.keySpan(k, width);
      final expectedX = (span.left + span.width * 0.5) / (width / 52.0);
      expect(midiKeyToWhiteKeyX(k.toDouble(), cfg), closeTo(expectedX, 1e-6));
    }
  });

  test('solveHandPose3D：左右手镜像、按压弯曲加深、黑键前探、穿指收拢', () {
    const cfg = WaterfallConfig();
    final rightIdle = Float32List(kHand3dPoseFloats);
    final rightPressed = Float32List(kHand3dPoseFloats);
    final rightBlack = Float32List(kHand3dPoseFloats);
    final leftPose = Float32List(kHand3dPoseFloats);
    final thumbUnderPose = Float32List(kHand3dPoseFloats);

    const idleHand = HandPose(
      <FingerPose>[
        FingerPose(null, false),
        FingerPose(60, false, 0.0),
        FingerPose(62, false, 0.0),
        FingerPose(64, false, 0.0),
        FingerPose(65, false, 0.0),
        FingerPose(67, false, 0.0),
      ],
      63.6,
    );
    const pressedHand = HandPose(
      <FingerPose>[
        FingerPose(null, false),
        FingerPose(60, false, 0.0),
        FingerPose(62, true, 1.0),
        FingerPose(64, false, 0.0),
        FingerPose(65, false, 0.0),
        FingerPose(67, false, 0.0),
      ],
      63.6,
    );
    const blackHand = HandPose(
      <FingerPose>[
        FingerPose(null, false),
        FingerPose(61, true, 1.0),
        FingerPose(63, true, 1.0),
        FingerPose(66, false, 0.0),
        FingerPose(68, false, 0.0),
        FingerPose(70, false, 0.0),
      ],
      65.6,
    );
    const crossThumbHand = HandPose(
      <FingerPose>[
        FingerPose(null, false),
        FingerPose(65, true, 1.0), // 右手大拇指穿到食指(62)右侧
        FingerPose(62, false, 0.0),
        FingerPose(64, false, 0.0),
        FingerPose(null, false),
        FingerPose(null, false),
      ],
      63.6,
    );

    solveHandPose3D(
      pose: idleHand,
      hand: Hand.right,
      config: cfg,
      kbHeightWk: 8.0,
      out: rightIdle,
    );
    solveHandPose3D(
      pose: pressedHand,
      hand: Hand.right,
      config: cfg,
      kbHeightWk: 8.0,
      out: rightPressed,
    );
    solveHandPose3D(
      pose: blackHand,
      hand: Hand.right,
      config: cfg,
      kbHeightWk: 8.0,
      out: rightBlack,
    );
    solveHandPose3D(
      pose: idleHand,
      hand: Hand.left,
      config: cfg,
      kbHeightWk: 8.0,
      out: leftPose,
    );
    solveHandPose3D(
      pose: crossThumbHand,
      hand: Hand.right,
      config: cfg,
      kbHeightWk: 8.0,
      out: thumbUnderPose,
    );

    // 右手不镜像、左手 X 镜像
    expect(rightIdle[7], 0.0);
    expect(leftPose[7], 1.0);

    // 食指(slot=4, offset=8+4*3=20) 按下后弯曲角明显大于悬空
    expect(rightPressed[8 + 4 * 3], greaterThan(rightIdle[8 + 4 * 3] + 0.25));

    // 黑键手腕比纯白键更靠前(+Y)、略微抬高(+Z)
    expect(rightBlack[1], greaterThan(rightIdle[1] + 0.8));
    expect(rightBlack[2], greaterThan(rightIdle[2] + 0.08));

    // 穿指时大拇指弯曲与手腕高度明显抬升
    expect(thumbUnderPose[8 + 1 * 3], greaterThan(rightIdle[8 + 1 * 3] + 0.3));
    expect(thumbUnderPose[2], greaterThan(rightIdle[2] + 0.1));
  });

  test('快速大跳连续性：2.5 八度 150ms 急速大跳全程平滑飞行无瞬移，并带抬手弧线', () {
    // 120 BPM, ppq=480 → 144 tick = 150 ms
    // C4(60, 1指) [0..144] → G6(91, 5指) [144..288]（满时值贴合，模拟极速大跳）
    final midi = MidiFile(
      format: 0,
      ppq: 480,
      tracks: <MidiTrack>[
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 60,
              velocity: 100),
          MidiEvent(
              tick: 144,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 60,
              velocity: 0),
          MidiEvent(
              tick: 144,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 91,
              velocity: 100),
          MidiEvent(
              tick: 288,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 91,
              velocity: 0),
        ]),
      ],
    );
    final song = SongBuilder.build(midi);
    song.notes[0].hand = Hand.right;
    song.notes[0].finger = 1;
    song.notes[1].hand = Hand.right;
    song.notes[1].finger = 5;

    final track = IndexedHandTrack.build(song);
    final pose = Float32List(kHand3dPoseFloats);

    double? prevX;
    var maxStepX = 0.0;
    var maxZ = 0.0;
    var startZ = 0.0;
    var endX = 0.0;
    var startX = 0.0;

    // 每 2ms 采样一次，覆盖 0ms..200ms（含 150ms 落点边界）
    for (var ms = 0; ms <= 200; ms += 2) {
      final ok = track.solveAtSeconds(
        tNow: ms / 1000.0,
        hand: Hand.right,
        kbHeightWk: 8.0,
        out: pose,
      );
      expect(ok, isTrue);
      final x = pose[0];
      final z = pose[2];
      if (ms == 0) {
        startX = x;
        startZ = z;
      }
      if (ms == 150) endX = x;
      if (z > maxZ) maxZ = z;
      if (prevX != null) {
        final step = (x - prevX).abs();
        if (step > maxStepX) maxStepX = step;
      }
      prevX = x;
    }

    final totalLeap = (endX - startX).abs();
    expect(totalLeap, greaterThan(10.0));
    // 每 2ms 最大步长远小于总跳距的 6% → 绝对没有瞬移！
    expect(maxStepX, lessThan(totalLeap * 0.06),
        reason: '检测到瞬移：2ms 步长=$maxStepX, 总跳距=$totalLeap');
    // 飞行中段明显抬起抛物弧
    expect(maxZ, greaterThan(startZ + 0.4));
  });

  test('指尖落点对齐校准：不同屏幕纵横比、左右手、白键/黑键、和弦下指尖精准命中目标琴键（误差 < 0.15 白键）', () {
    const cfg = WaterfallConfig();
    final pose = Float32List(kHand3dPoseFloats);

    // 1) 单音测试（覆盖左手低音区 + 右手中/高音区 + 黑键 + 不同窗口高宽比 kbHeightWk）
    final singleCases = <(Hand, int, int)>[
      (Hand.left, 36, 5), // C2 左手小指
      (Hand.left, 52, 3), // E3 左手中指
      (Hand.left, 55, 1), // G3 左手拇指
      (Hand.right, 60, 1), // C4 右手拇指
      (Hand.right, 66, 3), // F#4 黑键 右手中指
      (Hand.right, 84, 5), // C6 右手小指
    ];
    for (final kbH in <double>[6.0, 8.5, 11.8]) {
      final sy = hand3dScaleY(kbH);
      for (final (hand, key, finger) in singleCases) {
        final midi = MidiFile(
          format: 0,
          ppq: 480,
          tracks: <MidiTrack>[
            MidiTrack(events: <MidiEvent>[
              MidiEvent(
                  tick: 0,
                  kind: MidiEventKind.noteOn,
                  channel: 0,
                  note: key,
                  velocity: 100),
              MidiEvent(
                  tick: 480,
                  kind: MidiEventKind.noteOff,
                  channel: 0,
                  note: key,
                  velocity: 0),
            ]),
          ],
        );
        final song = SongBuilder.build(midi);
        song.notes[0].hand = hand;
        song.notes[0].finger = finger;
        final track = IndexedHandTrack.build(song, config: cfg);
        expect(
          track.solveAtSeconds(
              tNow: 0.10, hand: hand, kbHeightWk: kbH, out: pose),
          isTrue,
        );
        final tipX =
            evalFingertipWorldX(pose: pose, finger: finger, scaleY: sy);
        final targetX = midiKeyToWhiteKeyX(key.toDouble(), cfg);
        expect(
          (tipX - targetX).abs(),
          lessThan(0.12),
          reason:
              'hand=$hand key=$key finger=$finger kbH=$kbH: tipX=$tipX vs targetX=$targetX',
        );
      }
    }

    // 2) 右手 C 大调三和弦 C4(1)-E4(3)-G4(5)：三根指尖同时命中各自琴键
    final chordMidi = MidiFile(
      format: 0,
      ppq: 480,
      tracks: <MidiTrack>[
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 60,
              velocity: 100),
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 64,
              velocity: 100),
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 67,
              velocity: 100),
          MidiEvent(
              tick: 480,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 60,
              velocity: 0),
          MidiEvent(
              tick: 480,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 64,
              velocity: 0),
          MidiEvent(
              tick: 480,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 67,
              velocity: 0),
        ]),
      ],
    );
    final chordSong = SongBuilder.build(chordMidi);
    HandAssigner.assign(chordSong, splitKey: 60);
    final chordTrack = IndexedHandTrack.build(chordSong, config: cfg);
    chordTrack.solveAtSeconds(
        tNow: 0.10, hand: Hand.right, kbHeightWk: 8.5, out: pose);
    final sy = hand3dScaleY(8.5);
    for (final n in chordSong.notes) {
      final tipX =
          evalFingertipWorldX(pose: pose, finger: n.finger!, scaleY: sy);
      final targetX = midiKeyToWhiteKeyX(n.key.toDouble(), cfg);
      expect(
        (tipX - targetX).abs(),
        lessThan(0.18),
        reason: '和弦音 ${n.key}(${n.finger}指) tipX=$tipX vs targetX=$targetX',
      );
    }

    // 3) 八度与宽和弦：左右手白键八度(1-5)、黑键八度(1-5)、四音八度和弦、十度均须张开伸直且 X/Y 同时命中！
    final wideCases = <(Hand, List<(int, int)>)>[
      (Hand.right, <(int, int)>[(60, 1), (72, 5)]), // 右手 C4-C5 白键八度 (7.0 wk)
      (Hand.left, <(int, int)>[(36, 5), (48, 1)]), // 左手 C2-C3 白键八度 (7.0 wk)
      (Hand.right, <(int, int)>[(61, 1), (73, 5)]), // 右手 C#4-C#5 黑键 1-5 八度
      (Hand.left, <(int, int)>[(42, 5), (54, 1)]), // 左手 F#2-F#3 黑键 5-1 八度
      (Hand.right, <(int, int)>[(60, 1), (64, 2), (67, 3), (72, 5)]), // 四音八度和弦
      (Hand.right, <(int, int)>[(60, 1), (76, 5)]), // 极宽十度 (9.0 wk)
    ];
    for (final (hand, notesSpec) in wideCases) {
      final ev = <MidiEvent>[];
      for (final (k, _) in notesSpec) {
        ev.add(MidiEvent(
            tick: 0,
            kind: MidiEventKind.noteOn,
            channel: 0,
            note: k,
            velocity: 100));
        ev.add(MidiEvent(
            tick: 480,
            kind: MidiEventKind.noteOff,
            channel: 0,
            note: k,
            velocity: 0));
      }
      final s = SongBuilder.build(MidiFile(
          format: 0, ppq: 480, tracks: <MidiTrack>[MidiTrack(events: ev)]));
      for (var i = 0; i < notesSpec.length; i++) {
        s.notes[i].hand = hand;
        s.notes[i].finger = notesSpec[i].$2;
      }
      final tr = IndexedHandTrack.build(s, config: cfg);
      tr.solveAtSeconds(tNow: 0.10, hand: hand, kbHeightWk: 8.5, out: pose);
      for (final (k, f) in notesSpec) {
        final tip = evalFingertipWorldXY(pose: pose, finger: f, scaleY: sy);
        final targetX = midiKeyToWhiteKeyX(k.toDouble(), cfg);
        expect(
          (tip.$1 - targetX).abs(),
          lessThan(0.15),
          reason:
              '宽跨度 hand=$hand key=$k($f指): tipX=${tip.$1} vs targetX=$targetX',
        );
        // 黑键音符必须落在黑键纵深区 [0.46*kbH .. 0.96*kbH]（绝不落到下方白键 < 0.40*kbH！）
        if (WaterfallConfig.isBlackPitch(k)) {
          expect(
            tip.$2,
            greaterThan(8.5 * 0.46),
            reason: '黑键 $k($f指) Y=${tip.$2} 落到了黑键下沿(${8.5 * 0.40})下方的白键上！',
          );
          expect(
            tip.$2,
            lessThan(8.5 * 0.98),
            reason: '黑键 $k($f指) Y=${tip.$2} 超出了键盘顶部(${8.5})！',
          );
        }
      }
    }

    // 3b) 单音黑键（尤其短指大拇指和小指）：同样必须落在黑键区 (> 0.46 * kbH)
    for (final (hand, key, finger) in <(Hand, int, int)>[
      (Hand.right, 61, 1), // 右手大拇指弹 C#4
      (Hand.right, 66, 3), // 右手中指弹 F#4
      (Hand.right, 70, 5), // 右手小指弹 Bb4
      (Hand.left, 54, 1), // 左手大拇指弹 F#3
      (Hand.left, 42, 5), // 左手小指弹 F#2
    ]) {
      final s = SongBuilder.build(MidiFile(
        format: 0,
        ppq: 480,
        tracks: <MidiTrack>[
          MidiTrack(events: <MidiEvent>[
            MidiEvent(
                tick: 0,
                kind: MidiEventKind.noteOn,
                channel: 0,
                note: key,
                velocity: 100),
            MidiEvent(
                tick: 480,
                kind: MidiEventKind.noteOff,
                channel: 0,
                note: key,
                velocity: 0),
          ]),
        ],
      ));
      s.notes[0].hand = hand;
      s.notes[0].finger = finger;
      IndexedHandTrack.build(s, config: cfg)
          .solveAtSeconds(tNow: 0.10, hand: hand, kbHeightWk: 8.5, out: pose);
      final tip = evalFingertipWorldXY(pose: pose, finger: finger, scaleY: sy);
      expect(
        tip.$2,
        greaterThan(8.5 * 0.46),
        reason: '单音黑键 hand=$hand key=$key($finger指) Y=${tip.$2} 落到下方白键！',
      );
    }

    // 4) 确认弹八度时手指确实比窄跨度跑动明显伸直展开（flex 显著减小）
    final narrowPose = Float32List(kHand3dPoseFloats);
    final octPose = Float32List(kHand3dPoseFloats);
    final narrowSong = SongBuilder.build(MidiFile(
      format: 0,
      ppq: 480,
      tracks: <MidiTrack>[
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 60,
              velocity: 100),
          MidiEvent(
              tick: 480,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 60,
              velocity: 0),
        ]),
      ],
    ));
    narrowSong.notes[0].hand = Hand.right;
    narrowSong.notes[0].finger = 5;
    IndexedHandTrack.build(narrowSong, config: cfg).solveAtSeconds(
        tNow: 0.10, hand: Hand.right, kbHeightWk: 8.5, out: narrowPose);

    final octSong = SongBuilder.build(MidiFile(
      format: 0,
      ppq: 480,
      tracks: <MidiTrack>[
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 60,
              velocity: 100),
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 72,
              velocity: 100),
          MidiEvent(
              tick: 480,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 60,
              velocity: 0),
          MidiEvent(
              tick: 480,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 72,
              velocity: 0),
        ]),
      ],
    ));
    octSong.notes[0].hand = Hand.right;
    octSong.notes[0].finger = 1;
    octSong.notes[1].hand = Hand.right;
    octSong.notes[1].finger = 5;
    IndexedHandTrack.build(octSong, config: cfg).solveAtSeconds(
        tNow: 0.10, hand: Hand.right, kbHeightWk: 8.5, out: octPose);

    // 小指 MCP 弯曲角（slot 13, offset 8+13*3=47）：八度时明显比单音跑动更平展
    expect(octPose[8 + 13 * 3], lessThan(narrowPose[8 + 13 * 3] * 0.45));
  });

  test('拟人灵动特性：弹后姿态记忆保持、肌腱联动、力度驱动腕部吸震与乐句提腕', () {
    const cfg = WaterfallConfig();
    final sy = hand3dScaleY(8.5);

    // 1) 姿态记忆：弹完八度后 200ms，手仍保持一定张开度（不会瞬间缩成标准握拳），2.5s 后才逐渐放松
    final octEndMidi = MidiFile(
      format: 0,
      ppq: 480,
      tracks: <MidiTrack>[
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 60,
              velocity: 110),
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 72,
              velocity: 110),
          MidiEvent(
              tick: 240,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 60,
              velocity: 0),
          MidiEvent(
              tick: 240,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 72,
              velocity: 0),
        ]),
      ],
    );
    final octEndSong = SongBuilder.build(octEndMidi);
    octEndSong.notes[0].hand = Hand.right;
    octEndSong.notes[0].finger = 1;
    octEndSong.notes[1].hand = Hand.right;
    octEndSong.notes[1].finger = 5;
    final octTrack = IndexedHandTrack.build(octEndSong, config: cfg);

    final after200ms = Float32List(kHand3dPoseFloats);
    final after2500ms = Float32List(kHand3dPoseFloats);
    octTrack.solveAtSeconds(
        tNow: 0.45, hand: Hand.right, kbHeightWk: 8.5, out: after200ms);
    octTrack.solveAtSeconds(
        tNow: 2.75, hand: Hand.right, kbHeightWk: 8.5, out: after2500ms);
    final span200 =
        evalFingertipWorldX(pose: after200ms, finger: 5, scaleY: sy) -
            evalFingertipWorldX(pose: after200ms, finger: 1, scaleY: sy);
    final span2500 =
        evalFingertipWorldX(pose: after2500ms, finger: 5, scaleY: sy) -
            evalFingertipWorldX(pose: after2500ms, finger: 1, scaleY: sy);
    expect(span200, greaterThan(span2500 + 1.0),
        reason: '松键 200ms 后应保持八度余韵手型，不应瞬间回弹到默认标准手型');

    // 2) 力度驱动腕部吸震：强奏 (vel=120) 击键瞬间的手腕高度低于弱奏 (vel=25)
    Song makeSingle(int vel) {
      final s = SongBuilder.build(MidiFile(
        format: 0,
        ppq: 480,
        tracks: <MidiTrack>[
          MidiTrack(events: <MidiEvent>[
            MidiEvent(
                tick: 0,
                kind: MidiEventKind.noteOn,
                channel: 0,
                note: 64,
                velocity: vel),
            MidiEvent(
                tick: 480,
                kind: MidiEventKind.noteOff,
                channel: 0,
                note: 64,
                velocity: 0),
          ]),
        ],
      ));
      s.notes[0].hand = Hand.right;
      s.notes[0].finger = 3;
      return s;
    }

    final loudPose = Float32List(kHand3dPoseFloats);
    final softPose = Float32List(kHand3dPoseFloats);
    IndexedHandTrack.build(makeSingle(120), config: cfg).solveAtSeconds(
        tNow: 0.06, hand: Hand.right, kbHeightWk: 8.5, out: loudPose);
    IndexedHandTrack.build(makeSingle(25), config: cfg).solveAtSeconds(
        tNow: 0.06, hand: Hand.right, kbHeightWk: 8.5, out: softPose);
    expect(loudPose[2], lessThan(softPose[2] - 0.05), reason: '强奏应有明显的腕部下沉吸震');

    // 3) 肌腱联动：按下 4 指时，相邻闲置的 5 指会产生联动弯曲
    final press4Song = SongBuilder.build(MidiFile(
      format: 0,
      ppq: 480,
      tracks: <MidiTrack>[
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 65,
              velocity: 100),
          MidiEvent(
              tick: 480,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 65,
              velocity: 0),
        ]),
      ],
    ));
    press4Song.notes[0].hand = Hand.right;
    press4Song.notes[0].finger = 4;
    final p4 = Float32List(kHand3dPoseFloats);
    final pIdle = Float32List(kHand3dPoseFloats);
    final t4 = IndexedHandTrack.build(press4Song, config: cfg);
    t4.solveAtSeconds(tNow: 0.10, hand: Hand.right, kbHeightWk: 8.5, out: p4);
    t4.solveAtSeconds(
        tNow: 2.00, hand: Hand.right, kbHeightWk: 8.5, out: pIdle);
    expect(p4[8 + 13 * 3], greaterThan(pIdle[8 + 13 * 3] + 0.018),
        reason: '按下 4 指时相邻 5 指应有自然肌腱联动');
  });

  test('AppSettings 3D 双手字段默认关闭且 JSON 往返正确', () {
    const def = AppSettings();
    expect(def.showHands3d, isFalse);
    expect(def.hand3dStyle, Hand3dStyle.hologram.code);
    expect(def.hand3dOpacity, closeTo(0.78, 1e-6));
    expect(def.hand3dShowLeft, isTrue);
    expect(def.hand3dShowRight, isTrue);

    final edited = def.copyWith(
      showHands3d: true,
      hand3dStyle: Hand3dStyle.skin.code,
      hand3dOpacity: 0.65,
      hand3dShowLeft: false,
    );
    final round = AppSettings.fromJson(edited.toJson());
    expect(round.showHands3d, isTrue);
    expect(round.hand3dStyle, Hand3dStyle.skin.code);
    expect(round.hand3dOpacity, closeTo(0.65, 1e-6));
    expect(round.hand3dShowLeft, isFalse);
    expect(round.hand3dShowRight, isTrue);
  });

  testWidgets('关闭 3D 双手时不挂载 Hands3dOverlay（零开销）；开启时挂载', (tester) async {
    final settings = SettingsController();
    final song = buildDemoSong();

    await tester.pumpWidget(
      SettingsScope(
        notifier: settings,
        child: MaterialApp(
          theme: buildAppTheme(
            seed: kPaletteSeeds.first.seed,
            brightness: Brightness.light,
          ),
          home: PlayerScreen(song: song),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(Hands3dOverlay), findsNothing);

    await settings.update(settings.value.copyWith(showHands3d: true));
    await tester.pump();
    expect(find.byType(Hands3dOverlay), findsOneWidget);

    await settings.update(settings.value.copyWith(showHands3d: false));
    await tester.pump();
    expect(find.byType(Hands3dOverlay), findsNothing);
  });
}
