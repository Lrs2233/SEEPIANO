// ignore_for_file: avoid_print
/// 导出 bench 事件（t_on/t_off 秒，keys/vels）→ build/bench_events.bin
/// 格式: int32 count; 然后 count 组 [double t_on, double t_off, int32 key, int32 vel]
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/midi/smf_parser.dart';

void main(List<String> args) {
  final song =
      SongBuilder.build(parseMidiFile(File(args[0]).readAsBytesSync()));
  final tempo = song.tempoMap;
  final notes = song.notes;
  final b = BytesBuilder();
  final head = ByteData(4)..setInt32(0, notes.length, Endian.little);
  b.add(head.buffer.asUint8List());
  final rec = ByteData(24);
  for (final n in notes) {
    rec.setFloat64(0, tempo.tickToSeconds(n.tickOn), Endian.little);
    rec.setFloat64(
        8, tempo.tickToSeconds(song.soundingEndTick(n)), Endian.little);
    rec.setInt32(16, n.key, Endian.little);
    rec.setInt32(20, n.velocity, Endian.little);
    b.add(rec.buffer.asUint8List());
  }
  final out = args.length > 1 ? args[1] : 'build/bench_events.bin';
  File(out).writeAsBytesSync(b.toBytes());
  print('wrote $out  notes=${notes.length}');
}
