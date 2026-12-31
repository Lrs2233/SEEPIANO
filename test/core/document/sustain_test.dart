import 'package:midi_waterfall/core/document/edit_commands.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/midi/midi_export.dart';
import 'package:midi_waterfall/core/midi/smf_parser.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';
import 'package:midi_waterfall/render/note_window.dart';
import 'package:test/test.dart';

MidiEvent _noteOn(int tick, int note, [int ch = 0, int vel = 100]) => MidiEvent(
    tick: tick,
    kind: MidiEventKind.noteOn,
    channel: ch,
    note: note,
    velocity: vel);
MidiEvent _noteOff(int tick, int note, [int ch = 0]) =>
    MidiEvent(tick: tick, kind: MidiEventKind.noteOff, channel: ch, note: note);
MidiEvent _cc64(int tick, int value, [int ch = 0]) => MidiEvent(
    tick: tick,
    kind: MidiEventKind.controlChange,
    channel: ch,
    controlNumber: 64,
    controlValue: value);

Song _song(List<MidiEvent> events) {
  final file = MidiFile(
      format: 1, ppq: 480, tracks: <MidiTrack>[MidiTrack(events: events)]);
  return SongBuilder.build(file);
}

void main() {
  test('CC64 延音：noteOff 时踏板踩下 → 收音延到踏板松开', () {
    final song = _song(<MidiEvent>[
      _noteOn(0, 60),
      _noteOff(480, 60),
      _cc64(0, 127),
      _cc64(960, 0),
    ]);
    final n = song.notes.single;
    expect(n.tickOff, 480);
    expect(song.soundingEndTick(n), 960);
    expect(song.endTick, 960); // 整曲时长也延到踏板松开
  });

  test('没有踏板 / 不同通道 / 踏板松开后无延音', () {
    final noPedal = _song(<MidiEvent>[_noteOn(0, 60), _noteOff(480, 60)]);
    expect(noPedal.soundingEndTick(noPedal.notes.single), 480);

    final otherChannel = _song(<MidiEvent>[
      _noteOn(0, 60),
      _noteOff(480, 60),
      _cc64(0, 127, 1),
      _cc64(960, 0, 1),
    ]);
    expect(otherChannel.soundingEndTick(otherChannel.notes.single), 480);

    final afterRelease = _song(<MidiEvent>[
      _cc64(0, 127),
      _cc64(300, 0),
      _noteOn(400, 60),
      _noteOff(480, 60),
    ]);
    expect(afterRelease.soundingEndTick(afterRelease.notes.single), 480);
  });

  test('activeKeysAt：踏板期间键保持高亮（超过原 tickOff）', () {
    final song = _song(<MidiEvent>[
      _noteOn(0, 60),
      _noteOff(480, 60),
      _cc64(0, 127),
      _cc64(960, 0),
    ]);
    expect(activeKeysAt(song, 400), contains(60));
    expect(activeKeysAt(song, 700), contains(60)); // 已过 tickOff 但踏板还踩着
    expect(activeKeysAt(song, 1000), isNot(contains(60)));
    expect(activeNotesAt(song, 700).length, 1);
  });

  test('编辑后 endTick 缓存失效（改时值 → 时长变）', () {
    final song = _song(<MidiEvent>[_noteOn(0, 60), _noteOff(480, 60)]);
    expect(song.endTick, 480);
    final doc = SongDocument(song);
    doc.apply(ResizeNoteCommand(song.notes.single, 960));
    expect(song.endTick, 960);
  });
  test('CC64 解析 & 导出保留', () {
    // 用 Song 已有的 midiFile 往返：带 CC64 的文件 → 解析 → 导出仍有 CC64
    final song = _song(<MidiEvent>[
      _noteOn(0, 60),
      _noteOff(480, 60),
      _cc64(0, 127),
      _cc64(960, 0),
    ]);
    expect(
        song.midiFile.tracks.first.events.any((e) =>
            e.kind == MidiEventKind.controlChange && e.controlNumber == 64),
        isTrue);

    final out = parseMidiFile(exportEditedMidiBytes(song));
    final cc = out.allEvents
        .where((e) => e.kind == MidiEventKind.controlChange)
        .where((e) => e.controlNumber == 64)
        .toList();
    expect(cc.length, 2);
    final resong = SongBuilder.build(out);
    expect(resong.pedals.length, 2);
    expect(resong.soundingEndTick(resong.notes.single), 960);
  });

  test('pedalDownAtTick：合并多通道，踩下区间内为 true', () {
    final song = _song(<MidiEvent>[
      _cc64(0, 127), // ch0 踩下
      _cc64(100, 127, 1), // ch1 也踩下（仍在踩）
      _cc64(200, 0), // ch0 松开，但 ch1 还踩着
      _cc64(300, 0, 1), // ch1 松开 → 全松开
      _cc64(500, 127), // 再踩下
      _cc64(700, 0),
    ]);
    expect(song.pedalDownAtTick(-1), isFalse);
    expect(song.pedalDownAtTick(0), isTrue);
    expect(song.pedalDownAtTick(150), isTrue);
    expect(song.pedalDownAtTick(250), isTrue); // ch1 仍踩
    expect(song.pedalDownAtTick(300), isFalse);
    expect(song.pedalDownAtTick(499), isFalse);
    expect(song.pedalDownAtTick(500), isTrue);
    expect(song.pedalDownAtTick(700), isFalse);
    expect(song.pedalDownAtTick(9999), isFalse);
  });

  test('pedalDownAtTick：没有踏板 false；最后未松开视为一直踩下', () {
    final none = _song(<MidiEvent>[_noteOn(0, 60), _noteOff(480, 60)]);
    expect(none.pedalDownAtTick(0), isFalse);

    final held = _song(<MidiEvent>[_cc64(100, 127)]);
    expect(held.pedalDownAtTick(99), isFalse);
    expect(held.pedalDownAtTick(100), isTrue);
    expect(held.pedalDownAtTick(100000), isTrue);
  });
}
