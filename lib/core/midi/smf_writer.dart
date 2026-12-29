/// SMF 写入器：将 [MidiFile] 序列化为字节流（用于导出编辑结果）。
library;

import 'dart:typed_data';

import 'smf_types.dart';

/// 编码为 SMF 字节。Format 0 时合并为单轨道；保留原 tempo map 事件。
Uint8List encodeMidiFile(MidiFile file) {
  if (file.smpte) {
    throw const MidiFormatException('SMPTE 时间格式暂不支持导出');
  }
  final out = BytesBuilder();

  void u16(int v) {
    out.addByte((v >> 8) & 0xFF);
    out.addByte(v & 0xFF);
  }

  void u32(int v) {
    out.addByte((v >> 24) & 0xFF);
    out.addByte((v >> 16) & 0xFF);
    out.addByte((v >> 8) & 0xFF);
    out.addByte(v & 0xFF);
  }

  List<List<MidiEvent>> trackEvents;
  if (file.format == 0) {
    final merged = <MidiEvent>[];
    for (final t in file.tracks) {
      merged.addAll(t.events);
    }
    merged.sort((a, b) => a.tick.compareTo(b.tick));
    trackEvents = [merged];
  } else {
    trackEvents = file.tracks.map((t) => t.events).toList();
  }

  u32(0x4D546864); // MThd
  u32(6);
  u16(file.format);
  u16(trackEvents.length);
  u16(file.ppq);

  for (final events in trackEvents) {
    final body = BytesBuilder();
    var lastTick = 0;
    for (final e in events) {
      final delta = e.tick < lastTick ? 0 : e.tick - lastTick;
      lastTick = e.tick;
      _varLen(body, delta);
      _writeEvent(body, e);
    }
    // EndOfTrack
    _varLen(body, 0);
    body.addByte(0xFF);
    body.addByte(0x2F);
    body.addByte(0x00);

    u32(0x4D54726B);
    final trackBytes = body.takeBytes();
    u32(trackBytes.length);
    out.add(trackBytes);
  }
  return out.takeBytes();
}

void _varLen(BytesBuilder out, int v) {
  final bytes = <int>[v & 0x7F];
  v >>= 7;
  while (v > 0) {
    bytes.add(0x80 | (v & 0x7F));
    v >>= 7;
  }
  for (final b in bytes.reversed) {
    out.addByte(b);
  }
}

void _writeEvent(BytesBuilder out, MidiEvent e) {
  switch (e.kind) {
    case MidiEventKind.noteOn:
      out.addByte(0x90 | e.channel);
      out.addByte(e.note);
      out.addByte(e.velocity);
      break;
    case MidiEventKind.noteOff:
      out.addByte(0x80 | e.channel);
      out.addByte(e.note);
      out.addByte(e.velocity);
      break;
    case MidiEventKind.controlChange:
      out.addByte(0xB0 | e.channel);
      out.addByte(e.controlNumber);
      out.addByte(e.controlValue);
      break;
    case MidiEventKind.programChange:
      out.addByte(0xC0 | e.channel);
      out.addByte(e.program);
      break;
    case MidiEventKind.pitchBend:
      final v = (e.pitchBend + 8192).clamp(0, 16383).toInt();
      out.addByte(0xE0 | e.channel);
      out.addByte(v & 0x7F);
      out.addByte((v >> 7) & 0x7F);
      break;
    case MidiEventKind.meta:
      out.addByte(0xFF);
      out.addByte(e.metaType);
      _varLen(out, e.metaData.length);
      out.add(e.metaData);
      break;
    case MidiEventKind.sysex:
      out.addByte(0xF0);
      _varLen(out, e.metaData.length);
      out.add(e.metaData);
      break;
    case MidiEventKind.unknown:
      break; // 不支持的事件不导出
  }
}
