// ignore_for_file: avoid_print
/// MIDI 文件检查工具：验证解析、时间换算与音符合并是否正确。
///
/// 用法：dart run tool/dump_midi.dart <file.mid>
library;

import 'dart:io';

import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/midi/smf_parser.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';

void main(List<String> args) {
  if (args.isEmpty) {
    stderr.writeln('用法: dart run tool/dump_midi.dart <file.mid>');
    exitCode = 2;
    return;
  }
  final path = args.first;
  final bytes = File(path).readAsBytesSync();
  try {
    final f = parseMidiFile(bytes);
    if (f.smpte) {
      stderr.writeln('警告: SMPTE 时间格式，暂不支持时间换算与导出');
    }
    final song = SongBuilder.build(f);
    stdout.writeln('文件: $path');
    stdout.writeln(
        '格式: ${f.format}  PPQ: ${f.ppq}  轨道: ${f.trackCount}  音符: ${song.notes.length}');
    stdout.writeln(
        '时长: ${song.durationSeconds.toStringAsFixed(2)} 秒 (${song.tempoMap.barAtTick(song.endTick.round())} 小节)');
    stdout.writeln('前 10 个音符:');
    for (final n in song.notes.take(10)) {
      stdout.writeln(
          '  tick=${n.tickOn}..${n.tickOff} key=${n.key} vel=${n.velocity} ch=${n.channel} track=${n.track}');
    }
  } on MidiFormatException catch (e) {
    stderr.writeln('解析失败: $e');
    exitCode = 1;
  }
}
