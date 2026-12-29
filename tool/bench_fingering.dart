// ignore_for_file: avoid_print
/// 指法算法性能测试：对演示曲跑一遍完整（自动分左右手 + pianoplayer 指法）。
///   dart run tool/bench_fingering.dart
library;

import 'package:midi_waterfall/core/demo/demo_song.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/core/hand_assign/pianoplayer_adapter.dart';

void main() {
  final song = buildDemoSong();
  HandAssigner.assign(song);
  final sw = Stopwatch()..start();
  applyPianoplayerFingering(song);
  sw.stop();
  print(
      'notes=${song.notes.length}  pianoplayer elapsed=${sw.elapsedMilliseconds} ms');
  final left = song.notes.where((n) => n.hand == Hand.left).length;
  final right = song.notes.where((n) => n.hand == Hand.right).length;
  print('left=$left right=$right');
  print(song.notes.take(16).map((n) => '${n.key}:${n.finger}').join(' '));
}
