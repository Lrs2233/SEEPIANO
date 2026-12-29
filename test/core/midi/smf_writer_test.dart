import 'package:midi_waterfall/core/midi/smf_parser.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';
import 'package:midi_waterfall/core/midi/smf_writer.dart';
import 'package:test/test.dart';

/// 过滤 EndOfTrack。
List<MidiEvent> nonEot(MidiTrack t) => t.events
    .where((e) => !(e.kind == MidiEventKind.meta && e.metaType == 0x2F))
    .toList();

void main() {
  group('encodeMidiFile', () {
    test('编码后重新解析得到等价事件', () {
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
            MidiEvent(
                tick: 0,
                kind: MidiEventKind.programChange,
                channel: 0,
                program: 5),
          ]),
          MidiTrack(events: <MidiEvent>[
            MidiEvent(
                tick: 0,
                kind: MidiEventKind.noteOn,
                channel: 0,
                note: 60,
                velocity: 96),
            MidiEvent(
                tick: 480,
                kind: MidiEventKind.noteOff,
                channel: 0,
                note: 60,
                velocity: 64),
            MidiEvent(
                tick: 480,
                kind: MidiEventKind.controlChange,
                channel: 0,
                controlNumber: 64,
                controlValue: 127),
          ]),
        ],
      );

      final parsed = parseMidiFile(encodeMidiFile(file));
      expect(parsed.format, 1);
      expect(parsed.ppq, 480);
      expect(parsed.trackCount, 2);

      final t0 = nonEot(parsed.tracks[0]);
      expect(t0.length, 3);
      expect(t0[0].metaType, 0x51);
      expect(t0[0].metaData, <int>[0x07, 0xA1, 0x20]);
      expect(t0[1].metaType, 0x58);
      expect(t0[2].kind, MidiEventKind.programChange);
      expect(t0[2].program, 5);

      final t1 = nonEot(parsed.tracks[1]);
      expect(t1.length, 3);
      expect(t1[0].kind, MidiEventKind.noteOn);
      expect(t1[0].tick, 0);
      expect(t1[0].note, 60);
      expect(t1[0].velocity, 96);
      expect(t1[1].kind, MidiEventKind.noteOff);
      expect(t1[1].tick, 480);
      expect(t1[1].velocity, 64);
      expect(t1[2].kind, MidiEventKind.controlChange);
      expect(t1[2].controlNumber, 64);
      expect(t1[2].controlValue, 127);
    });

    test('Format 0 合并为单轨道', () {
      final file = MidiFile(
        format: 0,
        ppq: 96,
        tracks: <MidiTrack>[
          MidiTrack(events: <MidiEvent>[
            MidiEvent(
                tick: 0,
                kind: MidiEventKind.noteOn,
                channel: 0,
                note: 60,
                velocity: 100),
          ]),
          MidiTrack(events: <MidiEvent>[
            MidiEvent(
                tick: 10,
                kind: MidiEventKind.noteOn,
                channel: 1,
                note: 62,
                velocity: 100),
          ]),
        ],
      );
      final parsed = parseMidiFile(encodeMidiFile(file));
      expect(parsed.format, 0);
      expect(parsed.trackCount, 1);
      final events = nonEot(parsed.tracks[0]);
      expect(events.length, 2);
      expect(events[0].tick, 0);
      expect(events[1].tick, 10);
    });
  });
}
