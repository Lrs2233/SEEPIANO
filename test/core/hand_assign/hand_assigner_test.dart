import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:test/test.dart';

import '../helpers.dart';

void main() {
  group('HandAssigner', () {
    test('右手音阶分配 1-2-3-4-5', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480], // C4
        <int>[62, 480, 960], // D4
        <int>[64, 960, 1440], // E4
        <int>[65, 1440, 1920], // F4
        <int>[67, 1920, 2400], // G4
      ]);
      HandAssigner.assign(song);
      expect(song.notes.map((n) => n.finger).toList(), <int?>[1, 2, 3, 4, 5]);
      expect(song.notes.every((n) => n.hand == Hand.right), isTrue);
    });

    test('左手音阶分配 5-4-3-2-1', () {
      final song = buildSong(<List<int>>[
        <int>[48, 0, 480], // C3
        <int>[50, 480, 960], // D3
        <int>[52, 960, 1440], // E3
        <int>[53, 1440, 1920], // F3
        <int>[55, 1920, 2400], // G3
      ]);
      HandAssigner.assign(song);
      expect(song.notes.map((n) => n.finger).toList(), <int?>[5, 4, 3, 2, 1]);
      expect(song.notes.every((n) => n.hand == Hand.left), isTrue);
    });

    test('右手和弦 1-2-3', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[64, 0, 480],
        <int>[67, 0, 480],
      ]);
      HandAssigner.assign(song);
      final byKey = <int, int?>{};
      for (final n in song.notes) {
        byKey[n.key] = n.finger;
      }
      expect(byKey[60], 1);
      expect(byKey[64], 2);
      expect(byKey[67], 3);
      expect(song.notes.every((n) => n.hand == Hand.right), isTrue);
    });

    test('左手和弦 5-4-3', () {
      final song = buildSong(<List<int>>[
        <int>[48, 0, 480],
        <int>[52, 0, 480],
        <int>[55, 0, 480],
      ]);
      HandAssigner.assign(song);
      final byKey = <int, int?>{};
      for (final n in song.notes) {
        byKey[n.key] = n.finger;
      }
      expect(byKey[48], 5);
      expect(byKey[52], 4);
      expect(byKey[55], 3);
      expect(song.notes.every((n) => n.hand == Hand.left), isTrue);
    });

    test('分裂点切分左右手', () {
      final song = buildSong(<List<int>>[
        <int>[48, 0, 480],
        <int>[52, 0, 480],
        <int>[55, 0, 480],
        <int>[72, 0, 480],
        <int>[76, 0, 480],
        <int>[79, 0, 480],
      ]);
      final result = HandAssigner.assign(song);
      for (final n in song.notes) {
        expect(n.hand, n.key < result.splitKey ? Hand.left : Hand.right,
            reason: 'key=${n.key} split=${result.splitKey}');
      }
      expect(song.notes.where((n) => n.hand == Hand.left).length, 3);
      expect(song.notes.where((n) => n.hand == Hand.right).length, 3);
    });

    test('空音符列表', () {
      final song = buildSong(<List<int>>[]);
      final result = HandAssigner.assign(song);
      expect(result.assignment, isEmpty);
      expect(result.splitKey, 60);
    });

    test('返回结果包含全部音符的手/指', () {
      final song = buildSong(<List<int>>[
        <int>[60, 0, 480],
        <int>[48, 240, 720],
      ]);
      final result = HandAssigner.assign(song);
      expect(result.assignment.length, song.notes.length);
      for (final n in song.notes) {
        expect(result.assignment[n.id]!.hand, n.hand);
        expect(result.assignment[n.id]!.finger, n.finger);
      }
    });
  });
}
