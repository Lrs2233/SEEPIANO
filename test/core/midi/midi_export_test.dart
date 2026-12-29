import 'package:midi_waterfall/core/document/edit_commands.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/midi/midi_export.dart';
import 'package:midi_waterfall/core/midi/smf_parser.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';
import 'package:test/test.dart';

import '../helpers.dart';

void main() {
  test('导出编辑结果：移动/改时值后重新解析得到新音符', () {
    final song = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 240, 720],
    ]);
    final n0 = song.notes.firstWhere((n) => n.key == 60);
    final n1 = song.notes.firstWhere((n) => n.key == 64);

    final doc = SongDocument(song);
    doc.apply(MoveNoteCommand(n0, 240, 2)); // → key 62, 240..720
    doc.apply(ResizeNoteCommand(n1, 960)); // → tickOff 960

    final parsed = parseMidiFile(exportEditedMidiBytes(song));
    final song2 = SongBuilder.build(parsed);
    expect(song2.notes.length, 2);

    final byKey = <int, Note>{for (final n in song2.notes) n.key: n};
    expect(byKey.containsKey(62), isTrue);
    expect(byKey[62]!.tickOn, 240);
    expect(byKey[62]!.tickOff, 720);
    expect(byKey[64]!.tickOn, 240);
    expect(byKey[64]!.tickOff, 960);
  });

  test('导出保留 Tempo Map 与拍号 meta', () {
    final file = MidiFile(
      format: 1,
      ppq: 480,
      tracks: <MidiTrack>[
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.meta,
              metaType: 0x51,
              metaData: <int>[0x07, 0xA1, 0x20]),
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.meta,
              metaType: 0x58,
              metaData: <int>[4, 2, 24, 8]),
        ]),
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 60,
              velocity: 100,
              track: 1),
          MidiEvent(
              tick: 480,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 60,
              velocity: 0,
              track: 1),
        ]),
      ],
    );
    final song = SongBuilder.build(file);
    final parsed = parseMidiFile(exportEditedMidiBytes(song));

    final tempos = parsed.allEvents
        .where((e) => e.kind == MidiEventKind.meta && e.metaType == 0x51)
        .toList();
    expect(tempos, isNotEmpty);
    expect(tempos.first.metaData, <int>[0x07, 0xA1, 0x20]);

    final ts = parsed.allEvents
        .where((e) => e.kind == MidiEventKind.meta && e.metaType == 0x58)
        .toList();
    expect(ts, isNotEmpty);
  });

  test('suggestedExportPath', () {
    expect(suggestedExportPath(r'D:\a\song.mid'), r'D:\a\song.edited.mid');
    expect(suggestedExportPath(r'D:\a\song.MIDI'), r'D:\a\song.edited.midi');
    expect(suggestedExportPath(null), contains('midi_waterfall_export.mid'));
  });

  test('Q/E 分轨后导出：恰好 2 轨，音符按 track 分组', () {
    final song = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 240, 720],
      <int>[67, 480, 960],
    ]);
    final doc = SongDocument(song);
    doc.apply(AssignTrackCommand(song.notes[0], 1));
    doc.apply(AssignTrackCommand(song.notes[2], 1));
    expect(song.notes.map((n) => n.track).toList(), <int>[1, 0, 1]);

    final file = buildEditedMidiFile(song);
    expect(file.tracks.length, 2);
    final counts = <int>[0, 0];
    for (var t = 0; t < file.tracks.length; t++) {
      for (final e in file.tracks[t].events) {
        if (e.kind == MidiEventKind.noteOn && e.velocity > 0) counts[t]++;
      }
    }
    expect(counts, <int>[1, 2]);

    final reparsed =
        SongBuilder.build(parseMidiFile(exportEditedMidiBytes(song)));
    expect(reparsed.notes.length, 3);
    final keys1 = reparsed.notes
        .where((n) => n.track == 1)
        .map((n) => n.key)
        .toList()
      ..sort();
    expect(keys1, <int>[60, 67]);
  });

  test('原文件恰好 2 轨：沿用现有两轨，非音符事件各自保留', () {
    final file = MidiFile(
      format: 1,
      ppq: 480,
      tracks: <MidiTrack>[
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.meta,
              metaType: 0x51,
              metaData: <int>[0x07, 0xA1, 0x20]),
        ]),
        MidiTrack(events: <MidiEvent>[
          MidiEvent(
              tick: 0,
              kind: MidiEventKind.noteOn,
              channel: 0,
              note: 60,
              velocity: 100,
              track: 1),
          MidiEvent(
              tick: 480,
              kind: MidiEventKind.noteOff,
              channel: 0,
              note: 60,
              velocity: 0,
              track: 1),
        ]),
      ],
    );
    final song = SongBuilder.build(file);
    final out = buildEditedMidiFile(song);
    expect(out.tracks.length, 2);
    expect(
        out.tracks[0].events
            .any((e) => e.kind == MidiEventKind.meta && e.metaType == 0x51),
        isTrue);
    expect(out.tracks[1].events.any((e) => e.kind == MidiEventKind.noteOn),
        isTrue);
  });
}
