/// 指法算法性能测试：演示曲 + 12,000 音符长曲全局 Viterbi 指法耗时。
library;

import 'dart:io';

import 'package:midi_waterfall/core/demo/demo_song.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';
import 'package:midi_waterfall/core/time_map/time_map.dart';

void main() {
  final song = buildDemoSong();
  final sw = Stopwatch()..start();
  HandAssigner.assign(song);
  sw.stop();
  stdout.writeln(
    '演示曲 notes=${song.notes.length} elapsed=${sw.elapsedMilliseconds} ms',
  );

  // 合成 12,000 音符长曲（模拟 19 分钟连弹）压测
  final events = <MidiEvent>[];
  const scale = <int>[60, 62, 64, 65, 67, 69, 71, 72, 74, 76, 77, 79];
  for (var i = 0; i < 6000; i++) {
    final t = i * 120;
    final rk = scale[i % scale.length];
    final lk = 48 + (i % 8);
    events.add(MidiEvent(
        tick: t,
        kind: MidiEventKind.noteOn,
        channel: 0,
        note: rk,
        velocity: 90));
    events.add(MidiEvent(
        tick: t + 100,
        kind: MidiEventKind.noteOff,
        channel: 0,
        note: rk,
        velocity: 0));
    events.add(MidiEvent(
        tick: t,
        kind: MidiEventKind.noteOn,
        channel: 1,
        note: lk,
        velocity: 80));
    events.add(MidiEvent(
        tick: t + 100,
        kind: MidiEventKind.noteOff,
        channel: 1,
        note: lk,
        velocity: 0));
  }
  final midi = MidiFile(
    format: 1,
    ppq: 480,
    tracks: <MidiTrack>[MidiTrack(events: events)],
  );
  final big = SongBuilder.build(midi);
  final sw2 = Stopwatch()..start();
  HandAssigner.assign(big);
  sw2.stop();
  stdout.writeln(
    '长曲压测 notes=${big.notes.length} elapsed=${sw2.elapsedMilliseconds} ms '
    '(tempo=${TempoMap.fromMidi(midi).bpmAtTick(0).round()} BPM)',
  );
}
