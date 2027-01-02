/// 诊断：全局 Viterbi 指法优化在真实 MIDI 文件上的耗时与输出。
library;

import 'dart:io';

import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/core/song_loader.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('用法: dart run tool/inspect_fingering.dart <file.mid>');
    exit(1);
  }
  final bytes = await File(args.first).readAsBytes();
  final song = await loadSongAsync(bytes);
  stdout.writeln('notes=${song.notes.length}');
  final sw = Stopwatch()..start();
  final res = HandAssigner.assign(song);
  sw.stop();
  stdout.writeln(
    'HandAssigner.assign (Viterbi): ${sw.elapsedMilliseconds}ms, '
    'splitKey=${res.splitKey}',
  );
}
