// ignore_for_file: avoid_print
/// 诊断：统计 meta 事件（tempo / timesig）数量。
library;

import 'dart:io';

import 'package:midi_waterfall/core/midi/smf_parser.dart';
import 'package:midi_waterfall/core/midi/smf_types.dart';

void main(List<String> args) {
  final file = parseMidiFile(File(args[0]).readAsBytesSync());
  var tempo = 0, ts = 0, otherMeta = 0, cc = 0, noteOn = 0;
  for (final t in file.tracks) {
    for (final e in t.events) {
      if (e.kind == MidiEventKind.meta) {
        if (e.metaType == 0x51) {
          tempo++;
        } else if (e.metaType == 0x58) {
          ts++;
        } else {
          otherMeta++;
        }
      } else if (e.kind == MidiEventKind.controlChange) {
        cc++;
      } else if (e.kind == MidiEventKind.noteOn && e.velocity > 0) {
        noteOn++;
      }
    }
  }
  print('tempo=$tempo timesig=$ts otherMeta=$otherMeta cc=$cc noteOn=$noteOn');
}
