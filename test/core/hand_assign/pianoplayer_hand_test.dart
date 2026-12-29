import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/core/hand_assign/pianoplayer_adapter.dart';
import 'package:test/test.dart';

import '../helpers.dart';

List<Note> sortedNotes(Song song) {
  return List<Note>.of(song.notes)
    ..sort((a, b) {
      final byTick = a.tickOn.compareTo(b.tickOn);
      if (byTick != 0) return byTick;
      return a.key.compareTo(b.key);
    });
}

void main() {
  group('pianoplayer 移植（Python 原版 golden 对照）', () {
    test('右手 C 大调音阶 → [1,2,3,1,2,3,5,1]', () {
      const keys = <int>[60, 62, 64, 65, 67, 69, 71, 72];
      final song = buildSong(<List<int>>[
        for (var i = 0; i < keys.length; i++)
          <int>[keys[i], i * 480, i * 480 + 400],
      ]);
      HandAssigner.assign(song, splitKey: 60);
      expect(song.notes.every((n) => n.hand == Hand.right), isTrue);

      applyPianoplayerFingering(song);
      expect(sortedNotes(song).map((n) => n.finger).toList(),
          <int?>[1, 2, 3, 1, 2, 3, 5, 1]);
    });

    test('右手和弦 → [1,2,5,1,2,5,1,2,3,4]', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 400],
        <int>[64, 0, 400],
        <int>[67, 0, 400],
        <int>[62, 960, 1360],
        <int>[65, 960, 1360],
        <int>[69, 960, 1360],
        <int>[72, 1920, 2320],
        <int>[71, 2400, 2800],
        <int>[74, 2400, 2800],
        <int>[77, 2400, 2800],
      ]);
      HandAssigner.assign(song, splitKey: 60);
      applyPianoplayerFingering(song);
      final sorted = sortedNotes(song);
      expect(sorted.map((n) => n.key).toList(),
          <int>[60, 64, 67, 62, 65, 69, 72, 71, 74, 77]);
      expect(sorted.map((n) => n.finger).toList(),
          <int?>[1, 2, 5, 1, 2, 5, 1, 2, 3, 4]);
    });

    test('左手 C 大调音阶 → [5,4,3,2,1]', () {
      const keys = <int>[48, 50, 52, 53, 55];
      final song = buildSong(<List<int>>[
        for (var i = 0; i < keys.length; i++)
          <int>[keys[i], i * 480, i * 480 + 400],
      ]);
      HandAssigner.assign(song, splitKey: 60);
      expect(song.notes.every((n) => n.hand == Hand.left), isTrue);

      applyPianoplayerFingering(song);
      expect(sortedNotes(song).map((n) => n.finger).toList(),
          <int?>[5, 4, 3, 2, 1]);
    });

    test('anchorExisting = true 时保留全部既有 finger', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 400],
        <int>[62, 480, 880],
        <int>[64, 960, 1360],
      ]);
      HandAssigner.assign(song, splitKey: 60);
      final before = song.notes.map((n) => n.finger).toList();
      applyPianoplayerFingering(song, anchorExisting: true);
      expect(song.notes.map((n) => n.finger).toList(), before);
    });
  });

  group('buildPpNotes 适配', () {
    test('和弦 stagger 与时长扩展', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 400],
        <int>[64, 0, 400],
        <int>[67, 0, 400],
        <int>[72, 1920, 2320],
      ]);
      final pp = buildPpNotes(song, song.notes);

      expect(pp.length, 4);
      expect([for (final p in pp) p.pitch], <int>[60, 64, 67, 72]);
      expect([for (final p in pp) p.isChord], <bool>[true, true, true, false]);

      // 和弦内时间：onset - 0.05*(3-k-1) → -0.1, -0.05, 0
      expect(pp[0].time, closeTo(-0.1, 1e-9));
      expect(pp[1].time, closeTo(-0.05, 1e-9));
      expect(pp[2].time, closeTo(0.0, 1e-9));
      // 时长：400tick→0.41666..s + 0.05*2
      expect(pp[0].duration, closeTo(400 / 480 * 0.5 + 0.1, 1e-9));
      expect(pp[3].time, closeTo(1920 / 480 * 0.5, 1e-9));
      expect(pp[3].duration, closeTo(400 / 480 * 0.5, 1e-9));
      // 和弦编号
      expect(pp[0].chordID, pp[2].chordID);
      // 单音符不参与和弦约束（其 chordID 默认 0 与原版一致，但不影响算法）
      expect(pp[3].isChord, isFalse);
      expect([for (final p in pp) p.NinChord], <int>[3, 3, 3, 0]);
    });

    test('noteID 与原 Note.id 对应，finger 能写回', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 400],
        <int>[64, 0, 400],
      ]);
      final pp = buildPpNotes(song, song.notes);
      expect(
          pp.map((p) => p.noteID).toSet(), song.notes.map((n) => n.id).toSet());
    });
  });
}
