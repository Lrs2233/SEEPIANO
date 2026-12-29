// ignore_for_file: avoid_print
/// 诊断：解析耗时 / 音符与踏板数量 / soundingEndTick 开销。
library;

import 'dart:io';

import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/midi/smf_parser.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';

void main(List<String> args) {
  final bytes = File(args[0]).readAsBytesSync();
  final sw = Stopwatch()..start();
  final file = parseMidiFile(bytes);
  print('parse: ${sw.elapsedMilliseconds}ms');
  print('tracks=${file.tracks.length} format=${file.format} ppq=${file.ppq}');
  sw.reset();
  final song = SongBuilder.build(file);
  print('build: ${sw.elapsedMilliseconds}ms');
  print('notes=${song.notes.length}');
  var cc = 0, cc64 = 0, notesOn = 0;
  for (final t in file.tracks) {
    for (final e in t.events) {
      if (e.kind == MidiEventKind.controlChange) {
        cc++;
        if (e.controlNumber == 64) cc64++;
      }
      if (e.kind == MidiEventKind.noteOn && e.velocity > 0) notesOn++;
    }
  }
  print('cc=$cc cc64=$cc64 noteOn=$notesOn pedals=${song.pedals.length}');
  print('duration=${song.durationSeconds}s endTick=${song.endTick}');
  sw.reset();
  var s = 0;
  for (final n in song.notes) {
    s += song.soundingEndTick(n);
  }
  print('soundingEndTick(all notes): ${sw.elapsedMilliseconds}ms  sum=$s');
  sw.reset();
  for (var i = 0; i < 5; i++) {
    s = 0;
    for (final n in song.notes) {
      s += song.soundingEndTick(n);
    }
  }
  print('x5: ${sw.elapsedMilliseconds}ms');
  sw.reset();
  for (var i = 0; i < 5; i++) {
    s += activeCheck(song);
  }
  print('x5 activeCheck: ${sw.elapsedMilliseconds}ms sum=$s');
}

int activeCheck(Song song) {
  var c = 0;
  const now = 1000;
  for (final n in song.notes) {
    if (n.tickOn <= now && song.soundingEndTick(n) > now) c++;
  }
  return c;
}
