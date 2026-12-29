/// 导出编辑后的 MIDI：以 Song.notes 为准重建 note on/off 事件，
/// 保留原 midiFile 的其它事件（Tempo Map / 拍号 / 轨道名 / 控制器等）。
///
/// **导出始终恰好 2 个轨道**（Format 1）：
///  - 音符按 `note.track` 分入轨道 0 / 1（编辑模式 Q / E 的两种颜色）；
///  - 原文件若本来就是恰好 2 轨：各轨原有非音符事件保留在各自轨道；
///  - 否则：所有非音符事件（Tempo Map / 拍号 / 控制器…）统一放轨道 0。
library;

import 'dart:io';
import 'dart:typed_data';

import '../document/song.dart';
import 'smf_types.dart';
import 'smf_writer.dart';

MidiFile buildEditedMidiFile(Song song) {
  final original = song.midiFile;
  final out = <List<MidiEvent>>[<MidiEvent>[], <MidiEvent>[]];

  final keepPerTrack = original.tracks.length == 2;
  for (var t = 0; t < original.tracks.length; t++) {
    final dest = keepPerTrack ? t : 0;
    for (final e in original.tracks[t].events) {
      if (e.kind == MidiEventKind.noteOn || e.kind == MidiEventKind.noteOff) {
        continue;
      }
      if (e.kind == MidiEventKind.meta && e.metaType == 0x2F) continue;
      out[dest].add(e);
    }
  }

  for (final n in song.notes) {
    final t = n.track == 1 ? 1 : 0;
    out[t].add(MidiEvent(
      tick: n.tickOn,
      kind: MidiEventKind.noteOn,
      channel: n.channel,
      note: n.key,
      velocity: n.velocity,
      track: t,
    ));
    out[t].add(MidiEvent(
      tick: n.tickOff,
      kind: MidiEventKind.noteOff,
      channel: n.channel,
      note: n.key,
      velocity: 0,
      track: t,
    ));
  }

  for (var t = 0; t < 2; t++) {
    out[t] = _sortedEvents(out[t]);
  }

  return MidiFile(
    format: 1,
    ppq: original.ppq,
    tracks: <MidiTrack>[for (final evs in out) MidiTrack(events: evs)],
  );
}

/// 排序：tick 升序；同 tick 时 noteOff 先于其它、noteOn 最后（避免同音粘连），其余保持稳定。
List<MidiEvent> _sortedEvents(List<MidiEvent> events) {
  final indexed = <(int, MidiEvent)>[
    for (var i = 0; i < events.length; i++) (i, events[i]),
  ];
  int rank(MidiEvent e) => e.kind == MidiEventKind.noteOff
      ? 0
      : (e.kind == MidiEventKind.noteOn ? 2 : 1);
  indexed.sort((a, b) {
    final byTick = a.$2.tick.compareTo(b.$2.tick);
    if (byTick != 0) return byTick;
    final byRank = rank(a.$2).compareTo(rank(b.$2));
    if (byRank != 0) return byRank;
    return a.$1.compareTo(b.$1);
  });
  return <MidiEvent>[for (final e in indexed) e.$2];
}

/// 导出为 SMF 字节。
Uint8List exportEditedMidiBytes(Song song) =>
    encodeMidiFile(buildEditedMidiFile(song));

/// 建议的导出路径：源文件旁的 `*.edited.mid`；无源文件时落到当前目录。
String suggestedExportPath(String? sourcePath) {
  if (sourcePath != null && sourcePath.isNotEmpty) {
    final lower = sourcePath.toLowerCase();
    if (lower.endsWith('.midi')) {
      return '${sourcePath.substring(0, sourcePath.length - 5)}.edited.midi';
    }
    if (lower.endsWith('.mid')) {
      return '${sourcePath.substring(0, sourcePath.length - 4)}.edited.mid';
    }
    return '$sourcePath.edited.mid';
  }
  return '${Directory.current.path}${Platform.pathSeparator}midi_waterfall_export.mid';
}
