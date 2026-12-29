import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';

/// 由 [key, tickOn, tickOff, velocity?] 规格构建单轨歌曲（PPQ=480，默认 120BPM）。
Song buildSong(List<List<int>> noteSpecs) {
  final events = <MidiEvent>[];
  for (final spec in noteSpecs) {
    final key = spec[0];
    final on = spec[1];
    final off = spec[2];
    final vel = spec.length > 3 ? spec[3] : 100;
    events.add(MidiEvent(
      tick: on,
      kind: MidiEventKind.noteOn,
      channel: 0,
      note: key,
      velocity: vel,
      track: 0,
    ));
    events.add(MidiEvent(
      tick: off,
      kind: MidiEventKind.noteOff,
      channel: 0,
      note: key,
      track: 0,
    ));
  }
  events.sort((a, b) => a.tick.compareTo(b.tick));
  final file = MidiFile(
      format: 1, ppq: 480, tracks: <MidiTrack>[MidiTrack(events: events)]);
  return SongBuilder.build(file);
}
