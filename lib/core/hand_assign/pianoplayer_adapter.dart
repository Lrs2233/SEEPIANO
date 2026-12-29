/// Song → pianoplayer PpNote 适配层 + 全曲指法优化入口。
library;

import '../document/song.dart';
import 'hand_assigner.dart';
import 'pianoplayer_hand.dart' as pp;

/// MIDI 音高 → 钢琴键盘横向位置（cm），与 pianoplayer `keypos_midi` 一致。
double keyposMidi(int pitch) =>
    16.5 * (pitch ~/ 12) + (pitch % 12) * (16.5 / 7.0);

const Set<int> _blackPitchClasses = <int>{1, 3, 6, 8, 10};

bool isBlackKey(int pitch) => _blackPitchClasses.contains(pitch % 12);

/// 把一手音符（同一 hand）转换为 pianoplayer 的时序输入：
/// - time/duration 用秒（来自 TempoMap）；
/// - 同 tickOn 的音符视为和弦：按音高升序、以 0.05s stagger 错开 onset
///   （与原版 reader_pretty_midi 的 chord_note_stagger_s 行为一致）；
/// - noteID 用原 Song 的 Note.id，便于写回。
List<pp.PpNote> buildPpNotes(Song song, List<Note> handNotes,
    {bool anchorExisting = false}) {
  final tempo = song.tempoMap;
  final sorted = List<Note>.of(handNotes)
    ..sort((a, b) {
      final byTick = a.tickOn.compareTo(b.tickOn);
      if (byTick != 0) return byTick;
      final byKey = a.key.compareTo(b.key);
      if (byKey != 0) return byKey;
      return a.id.compareTo(b.id);
    });

  const stagger = 0.05;
  final out = <pp.PpNote>[];
  var chordId = 0;
  var i = 0;
  while (i < sorted.length) {
    final onsetTick = sorted[i].tickOn;
    var j = i;
    while (j < sorted.length && sorted[j].tickOn == onsetTick) {
      j++;
    }
    final group = sorted.sublist(i, j);
    final m = group.length;

    if (m == 1) {
      final n = group.first;
      final onSec = tempo.tickToSeconds(n.tickOn);
      final offSec = tempo.tickToSeconds(n.tickOff);
      out.add(pp.PpNote(
        noteID: n.id,
        pitch: n.key,
        x: keyposMidi(n.key),
        time: onSec,
        duration: offSec - onSec,
        isChord: false,
        isBlack: isBlackKey(n.key),
        fingering: anchorExisting ? (n.finger ?? 0) : 0,
      ));
    } else {
      for (var k = 0; k < m; k++) {
        final n = group[k];
        final onSec = tempo.tickToSeconds(n.tickOn);
        final offSec = tempo.tickToSeconds(n.tickOff);
        out.add(pp.PpNote(
          noteID: n.id,
          pitch: n.key,
          x: keyposMidi(n.key),
          time: onSec - stagger * (m - k - 1),
          duration: (offSec - onSec) + stagger * (m - 1),
          isChord: true,
          isBlack: isBlackKey(n.key),
          chordID: chordId,
          chordnr: k,
          NinChord: m,
          fingering: anchorExisting ? (n.finger ?? 0) : 0,
        ));
      }
      chordId++;
    }
    i = j;
  }
  return out;
}

/// 全曲指法优化入口：先保证左右手已分配（没有则用 [HandAssigner] 分裂），
/// 然后对每只手运行 pianoplayer [Hand] 优化并写回 [Note.finger]。
///
/// [anchorExisting] = true 时，把 Note.finger 的现有值当锚点（用户手动指定）。
/// [onProgress] 可选：每处理一个音符回调一次（processed, total）。
void applyPianoplayerFingering(
  Song song, {
  int? splitKey,
  bool anchorExisting = false,
  String handSize = 'M',
  bool left = true,
  bool right = true,
  void Function(int processed, int total)? onProgress,
}) {
  final missingHands = song.notes.any((n) => n.hand == null);
  if (missingHands) {
    HandAssigner.assign(song, splitKey: splitKey);
  }

  final total = song.notes.length;
  var processed = 0;
  for (final hand in Hand.values) {
    if (hand == Hand.left && !left) continue;
    if (hand == Hand.right && !right) continue;
    final handNotes = song.notes.where((n) => n.hand == hand).toList();
    if (handNotes.isEmpty) continue;
    final ppNotes =
        buildPpNotes(song, handNotes, anchorExisting: anchorExisting);
    final h = pp.Hand(
        noteseq: ppNotes,
        LR: hand == Hand.left ? 'left' : 'right',
        size: handSize);
    h.verbose = false;
    h.generate(
      showProgress: (p, t, m) {
        processed++;
        onProgress?.call(processed, total);
      },
    );
    final byId = <int, Note>{for (final n in handNotes) n.id: n};
    for (final p in ppNotes) {
      final note = byId[p.noteID];
      if (note != null) note.finger = p.fingering;
    }
    if (onProgress != null) {
      // 对没有参与计算的音符（另一只手/空）保持 processed 单调即可
      if (processed > total) processed = total;
    }
  }
}
