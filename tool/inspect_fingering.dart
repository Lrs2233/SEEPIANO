// ignore_for_file: avoid_print
/// 诊断：pianoplayer 指法优化在大文件上的耗时。
library;

import 'dart:io';

import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/core/hand_assign/pianoplayer_adapter.dart';
import 'package:midi_waterfall/core/midi/smf_parser.dart';

void main(List<String> args) {
  final bytes = File(args[0]).readAsBytesSync();
  final song = SongBuilder.build(parseMidiFile(bytes));
  final sw = Stopwatch()..start();
  HandAssigner.assign(song);
  print('HandAssigner.assign: ${sw.elapsedMilliseconds}ms');
  sw.reset();
  applyPianoplayerFingering(song);
  print('applyPianoplayerFingering: ${sw.elapsedMilliseconds}ms');
}
