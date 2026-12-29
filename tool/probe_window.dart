// ignore_for_file: avoid_print
/// 诊断：某时间窗内"延音后实际发声"的活跃音符数 / 峰值。
library;

import 'dart:io';

import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/midi/smf_parser.dart';

void main(List<String> args) {
  final bytes = File(args[0]).readAsBytesSync();
  final song = SongBuilder.build(parseMidiFile(bytes));
  final tempo = song.tempoMap;
  print(
      'notes=${song.notes.length} ppq=${song.ppq} dur=${song.durationSeconds}');

  // 每秒的活跃音符数（含延音）
  var peak = 0;
  var peakSec = 0;
  final active = <int, int>{};
  for (var s = 0; s < song.durationSeconds.ceil(); s++) {
    final tick = tempo.secondsToTick(s.toDouble());
    var c = 0;
    var newOn = 0;
    for (final n in song.notes) {
      if (n.tickOn <= tick && tick < song.soundingEndTick(n)) c++;
      if (n.tickOn > tick - song.ppq && n.tickOn <= tick) newOn++;
    }
    active[s] = c;
    if (c > peak) {
      peak = c;
      peakSec = s;
    }
    if (s >= 635 && s <= 665) {
      print('t=$s active=$c newOn=$newOn');
    }
  }
  print('PEAK active=$peak at ${peakSec}s');
  // 峰值附近 top
  final top = active.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  print('top: ${top.take(20).map((e) => '${e.key}s=${e.value}').join(', ')}');

  // 10:43–10:53 内被脚踩住而延长的音符
  var ext = 0;
  for (final n in song.notes) {
    final e = song.soundingEndTick(n);
    if (e != n.tickOff) {
      final onS = tempo.tickToSeconds(n.tickOn);
      if (onS >= 620 && onS <= 670) ext++;
    }
  }
  print('sustained-extended notes starting 620-670s: $ext');
}
