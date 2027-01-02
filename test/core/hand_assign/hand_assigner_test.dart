import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/core/hand_assign/piano_geometry.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';
import 'package:test/test.dart';

import '../helpers.dart';

List<Note> _sorted(Song song) => List<Note>.of(song.notes)
  ..sort((a, b) {
    final c = a.tickOn.compareTo(b.tickOn);
    return c != 0 ? c : a.key.compareTo(b.key);
  });

Song _buildMultiTrackSong(List<List<List<int>>> tracksSpec) {
  final tracks = <MidiTrack>[];
  for (final spec in tracksSpec) {
    final ev = <MidiEvent>[];
    for (final n in spec) {
      ev.add(MidiEvent(
        tick: n[1],
        kind: MidiEventKind.noteOn,
        channel: 0,
        note: n[0],
        velocity: 90,
      ));
      ev.add(MidiEvent(
        tick: n[2],
        kind: MidiEventKind.noteOff,
        channel: 0,
        note: n[0],
        velocity: 0,
      ));
    }
    ev.sort((a, b) => a.tick.compareTo(b.tick));
    tracks.add(MidiTrack(events: ev));
  }
  return SongBuilder.build(MidiFile(format: 1, ppq: 480, tracks: tracks));
}

void main() {
  group('pianoKeyX 物理键盘几何', () {
    test('88 键横向坐标严格单调递增，跨八度绝不倒飞', () {
      for (var k = 21; k < 108; k++) {
        expect(pianoKeyX(k + 1), greaterThan(pianoKeyX(k)),
            reason: 'key $k -> ${k + 1}');
      }
      // 恰好 1 个八度 = 7.0 白键宽
      expect(pianoKeyX(72) - pianoKeyX(60), closeTo(7.0, 1e-9));
      // B4(71) 严格在 C5(72) 左侧 1.0 白键宽
      expect(pianoKeyX(72) - pianoKeyX(71), closeTo(1.0, 1e-9));
    });
  });

  group('全局 Viterbi 钢琴指法（学院派人体工学校验）', () {
    test('右手五指音阶 C4-G4 → 1-2-3-4-5', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 440],
        <int>[62, 480, 920],
        <int>[64, 960, 1400],
        <int>[65, 1440, 1880],
        <int>[67, 1920, 2360],
      ]);
      HandAssigner.assign(song);
      expect(song.notes.every((n) => n.hand == Hand.right), isTrue);
      expect(
          _sorted(song).map((n) => n.finger).toList(), <int?>[1, 2, 3, 4, 5]);
    });

    test('左手五指音阶 C3-G3 → 5-4-3-2-1', () {
      final song = buildSong(<List<int>>[
        <int>[48, 0, 440],
        <int>[50, 480, 920],
        <int>[52, 960, 1400],
        <int>[53, 1440, 1880],
        <int>[55, 1920, 2360],
      ]);
      HandAssigner.assign(song);
      expect(song.notes.every((n) => n.hand == Hand.left), isTrue);
      expect(
          _sorted(song).map((n) => n.finger).toList(), <int?>[5, 4, 3, 2, 1]);
    });

    test('右手一八度 C 大调上行音阶自然穿指 → 1-2-3-1-2-3-4-5（不再跳跳杆/不再 5→1）', () {
      const keys = <int>[60, 62, 64, 65, 67, 69, 71, 72];
      final song = buildSong(<List<int>>[
        for (var i = 0; i < keys.length; i++)
          <int>[keys[i], i * 240, i * 240 + 220],
      ]);
      HandAssigner.assign(song, splitKey: 60);
      expect(
        _sorted(song).map((n) => n.finger).toList(),
        <int?>[1, 2, 3, 1, 2, 3, 4, 5],
      );
    });

    test('右手两八度 C 大调音阶全程自然穿指，绝无单指连跳', () {
      const keys = <int>[
        60, 62, 64, 65, 67, 69, 71, 72, //
        74, 76, 77, 79, 81, 83, 84,
      ];
      final song = buildSong(<List<int>>[
        for (var i = 0; i < keys.length; i++)
          <int>[keys[i], i * 240, i * 240 + 220],
      ]);
      HandAssigner.assign(song, splitKey: 60);
      final fingers = _sorted(song).map((n) => n.finger!).toList();
      // 严禁任何相邻不同音用同一根手指连跳
      for (var i = 1; i < fingers.length; i++) {
        expect(fingers[i], isNot(fingers[i - 1]),
            reason: '第 $i 音出现同指连跳：$fingers');
      }
      // 结尾应自然落在 4-5 或 3-4-5，不允许 5→1 穿小指
      for (var i = 1; i < fingers.length; i++) {
        expect(fingers[i - 1] == 5 && fingers[i] == 1, isFalse,
            reason: '不应出现反人类 5→1 穿指：$fingers');
      }
    });

    test('右手降 D 大调/黑键段落：大拇指避开黑键、落白键', () {
      // Db4(61), Eb4(63), F4(65), Gb4(66), Ab4(68), Bb4(70), C5(72), Db5(73)
      const keys = <int>[61, 63, 65, 66, 68, 70, 72, 73];
      final song = buildSong(<List<int>>[
        for (var i = 0; i < keys.length; i++)
          <int>[keys[i], i * 240, i * 240 + 220],
      ]);
      HandAssigner.assign(song, splitKey: 60);
      final notes = _sorted(song);
      // 所有黑键均不应用拇指(1)
      for (final n in notes) {
        if (isBlackPianoKey(n.key)) {
          expect(n.finger, isNot(1),
              reason:
                  '黑键 ${n.key} 不应分配拇指 1：${notes.map((e) => e.finger).toList()}');
        }
      }
    });

    test('右手 C 大调三和弦自然分配 1-3-5；八度分配 1-5', () {
      final triad = buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[64, 0, 480],
        <int>[67, 0, 480],
      ]);
      HandAssigner.assign(triad);
      expect(_sorted(triad).map((n) => n.finger).toList(), <int?>[1, 3, 5]);

      final octave = buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[72, 0, 480],
      ]);
      HandAssigner.assign(octave, splitKey: 60);
      expect(_sorted(octave).map((n) => n.finger).toList(), <int?>[1, 5]);
    });

    test('所有八度（白键、黑键、连续半音八度、八度包音和弦、分解八度）一律 1-5，禁用 1-4 / 2-5', () {
      // 连续半音八度进行：C4-C5 → C#4-C#5 → D4-D5 → D#4-D#5 → E4-E5（含黑白键交替）
      final chromaticOctaves = buildSong(<List<int>>[
        for (var i = 0; i < 5; i++) ...[
          <int>[60 + i, i * 240, i * 240 + 200],
          <int>[72 + i, i * 240, i * 240 + 200],
        ],
      ]);
      HandAssigner.assign(chromaticOctaves, splitKey: 60);
      final notes = _sorted(chromaticOctaves);
      for (var i = 0; i < 5; i++) {
        expect(notes[i * 2].finger, 1, reason: '第 $i 个八度低音应为 1 指');
        expect(notes[i * 2 + 1].finger, 5, reason: '第 $i 个八度高音应为 5 指');
      }

      // 左手黑键八度 F#2-F#3 → 5-1
      final leftBlackOct = buildSong(<List<int>>[
        <int>[42, 0, 480],
        <int>[54, 0, 480],
      ]);
      HandAssigner.assign(leftBlackOct, splitKey: 60);
      expect(_sorted(leftBlackOct).map((n) => n.finger).toList(), <int?>[5, 1]);

      // 八度包音和弦 C#4-G#4-C#5 → 外侧必须 1 和 5
      final octChord = buildSong(<List<int>>[
        <int>[61, 0, 480],
        <int>[68, 0, 480],
        <int>[73, 0, 480],
      ]);
      HandAssigner.assign(octChord, splitKey: 60);
      final cs = _sorted(octChord);
      expect(cs.first.finger, 1);
      expect(cs.last.finger, 5);

      // 快速分解八度 C#4 → C#5 → C#4 → C#5 → 1-5-1-5
      final brokenOct = buildSong(<List<int>>[
        <int>[61, 0, 120],
        <int>[73, 120, 240],
        <int>[61, 240, 360],
        <int>[73, 360, 480],
      ]);
      HandAssigner.assign(brokenOct, splitKey: 60);
      expect(
        _sorted(brokenOct).map((n) => n.finger).toList(),
        <int?>[1, 5, 1, 5],
      );
    });

    test('左手 C 大调三和弦自然分配 5-3-1', () {
      final triad = buildSong(<List<int>>[
        <int>[48, 0, 480],
        <int>[52, 0, 480],
        <int>[55, 0, 480],
      ]);
      HandAssigner.assign(triad);
      expect(triad.notes.every((n) => n.hand == Hand.left), isTrue);
      expect(_sorted(triad).map((n) => n.finger).toList(), <int?>[5, 3, 1]);
    });

    test('双轨 MIDI 即使中音区音域重叠，也尊重原轨道左右手分工', () {
      final song = _buildMultiTrackSong(<List<List<int>>>[
        // 轨 0（高音右手）：主体在 C5，但中段下探到 A3(57)
        <List<int>>[
          <int>[72, 0, 400],
          <int>[69, 480, 880],
          <int>[57, 960, 1360],
          <int>[74, 1440, 1840],
        ],
        // 轨 1（低音左手）：主体在 C3，但中段上探到 E4(64) 与右手重叠！
        <List<int>>[
          <int>[48, 0, 400],
          <int>[55, 480, 880],
          <int>[64, 960, 1360],
          <int>[50, 1440, 1840],
        ],
      ]);
      HandAssigner.assign(song);
      for (final n in song.notes) {
        if (n.track == 0) {
          expect(n.hand, Hand.right);
        } else {
          expect(n.hand, Hand.left);
        }
      }
    });

    test('单轨双手宽跨度和弦正确分给左右手', () {
      final song = buildSong(<List<int>>[
        <int>[48, 0, 480],
        <int>[52, 0, 480],
        <int>[55, 0, 480],
        <int>[72, 0, 480],
        <int>[76, 0, 480],
        <int>[79, 0, 480],
      ]);
      final result = HandAssigner.assign(song);
      expect(song.notes.where((n) => n.hand == Hand.left).length, 3);
      expect(song.notes.where((n) => n.hand == Hand.right).length, 3);
      for (final n in song.notes) {
        expect(n.hand, n.key < result.splitKey ? Hand.left : Hand.right);
      }
    });

    test('anchorExisting = true 时严格保留用户手动指定的锚点手指', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 400],
        <int>[62, 480, 880],
        <int>[64, 960, 1360],
      ]);
      HandAssigner.assign(song, splitKey: 60);
      final notes = _sorted(song);
      notes[0].finger = 2; // 用户手动指定第一个音用 2 指
      notes[1].finger = null;
      notes[2].finger = null;
      HandAssigner.optimizeFingering(song, anchorExisting: true);
      expect(notes[0].finger, 2);
      expect(notes[1].finger, 3);
      expect(notes[2].finger, 4);
    });

    test('空音符列表 & 返回结果包含全部音符的手/指', () {
      final empty = buildSong(<List<int>>[]);
      final resEmpty = HandAssigner.assign(empty);
      expect(resEmpty.assignment, isEmpty);
      expect(resEmpty.splitKey, 60);

      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[48, 240, 720],
      ]);
      final res = HandAssigner.assign(song);
      expect(res.assignment.length, song.notes.length);
      for (final n in song.notes) {
        expect(res.assignment[n.id]!.hand, n.hand);
        expect(res.assignment[n.id]!.finger, n.finger);
      }
    });
  });
}
