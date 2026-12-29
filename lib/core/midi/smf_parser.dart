/// SMF 解析器（纯 Dart，无 Flutter 依赖）。
///
/// 支持 Format 0/1/2、多轨、running status、Note On（vel=0 视为 Note Off）、
/// Meta 事件（tempo / time signature / track name 等）与 sysex 跳过。
/// 非法文件抛出 [MidiFormatException]（带可读信息与字节偏移）。
library;

import 'smf_types.dart';

const int _kHeaderId = 0x4D546864; // 'MThd'
const int _kTrackId = 0x4D54726B; // 'MTrk'

/// 解析 SMF 字节流。
MidiFile parseMidiFile(List<int> bytes) {
  final r = _Reader(bytes);
  final headerId = r.readU32();
  if (headerId != _kHeaderId) {
    throw const MidiFormatException(
      '不是合法的 MIDI 文件：缺少 MThd 头（前 4 字节应为 4D 54 68 64）',
      offset: 0,
    );
  }
  final headerLen = r.readU32();
  if (headerLen < 6) {
    throw MidiFormatException('MThd 头长度异常：$headerLen（应 ≥ 6）',
        offset: r.pos - 4);
  }
  final format = r.readU16();
  final trackCount = r.readU16();
  final division = r.readU16();
  r.skip(headerLen - 6);

  if (format > 2) {
    throw MidiFormatException('不支持的 SMF 格式：$format（仅支持 0/1/2）');
  }
  final smpte = (division & 0x8000) != 0;
  final ppq = smpte ? 0 : division;
  if (!smpte && ppq <= 0) {
    throw MidiFormatException('非法的 PPQ 值：$division');
  }

  final tracks = <MidiTrack>[];
  for (var t = 0; t < trackCount; t++) {
    final id = r.readU32();
    if (id != _kTrackId) {
      throw MidiFormatException('第 $t 条轨道缺少 MTrk 标记', offset: r.pos - 4);
    }
    final len = r.readU32();
    final end = r.pos + len;
    if (end > r.length) {
      throw MidiFormatException(
        '轨道 $t 数据越界（声明 $len 字节，仅剩 ${r.length - r.pos}）',
        offset: r.pos,
      );
    }
    tracks.add(_parseTrack(r, end, t));
    if (r.pos != end) {
      throw MidiFormatException('轨道 $t 事件长度与实际不符', offset: r.pos);
    }
  }
  return MidiFile(format: format, ppq: ppq, tracks: tracks, smpte: smpte);
}

MidiTrack _parseTrack(_Reader r, int end, int trackIndex) {
  final events = <MidiEvent>[];
  var tick = 0;
  int? runningStatus;
  while (r.pos < end) {
    tick += r.readVarLen();
    var status = r.peek();
    if (status < 0x80) {
      if (runningStatus == null) {
        throw MidiFormatException(
          '数据字节出现在状态字节之前（缺少 running status 目标）',
          offset: r.pos,
        );
      }
      status = runningStatus;
    } else {
      status = r.readU8();
    }

    if (status >= 0x80 && status < 0xF0) {
      runningStatus = status;
      final kindByte = status & 0xF0;
      final channel = status & 0x0F;
      switch (kindByte) {
        case 0x80:
        case 0x90:
          final note = r.readU8();
          final vel = r.readU8();
          final isOff = kindByte == 0x80 || vel == 0;
          events.add(MidiEvent(
            tick: tick,
            kind: isOff ? MidiEventKind.noteOff : MidiEventKind.noteOn,
            channel: channel,
            note: note,
            velocity: vel,
            track: trackIndex,
          ));
          break;
        case 0xB0:
          events.add(MidiEvent(
            tick: tick,
            kind: MidiEventKind.controlChange,
            channel: channel,
            controlNumber: r.readU8(),
            controlValue: r.readU8(),
            track: trackIndex,
          ));
          break;
        case 0xC0:
          events.add(MidiEvent(
            tick: tick,
            kind: MidiEventKind.programChange,
            channel: channel,
            program: r.readU8(),
            track: trackIndex,
          ));
          break;
        case 0xE0:
          final lo = r.readU8();
          final hi = r.readU8();
          events.add(MidiEvent(
            tick: tick,
            kind: MidiEventKind.pitchBend,
            channel: channel,
            pitchBend: ((hi << 7) | lo) - 8192,
            track: trackIndex,
          ));
          break;
        case 0xD0:
          // 通道触后（P0 不渲染，仅记录）。
          events.add(MidiEvent(
            tick: tick,
            kind: MidiEventKind.unknown,
            channel: channel,
            note: r.readU8(),
            track: trackIndex,
          ));
          break;
      }
    } else if (status == 0xFF) {
      final metaType = r.readU8();
      final len = r.readVarLen();
      final data = r.readBytes(len);
      events.add(MidiEvent(
        tick: tick,
        kind: MidiEventKind.meta,
        metaType: metaType,
        metaData: data,
        track: trackIndex,
      ));
    } else if (status == 0xF0 || status == 0xF7) {
      final len = r.readVarLen();
      final data = r.readBytes(len);
      events.add(MidiEvent(
        tick: tick,
        kind: MidiEventKind.sysex,
        metaData: data,
        track: trackIndex,
      ));
    } else {
      // 其他系统消息（0xF1–0xF6 等）：跳过固定长度数据。
      events.add(MidiEvent(
        tick: tick,
        kind: MidiEventKind.unknown,
        track: trackIndex,
      ));
      if (status == 0xF1 || status == 0xF3) {
        r.readU8();
      } else if (status == 0xF2) {
        r.readU16();
      }
    }
  }
  return MidiTrack(events: events);
}

class _Reader {
  _Reader(this.data) : length = data.length;

  final List<int> data;
  final int length;
  int pos = 0;

  int readU8() {
    if (pos >= length) {
      throw MidiFormatException('文件在偏移 0x${pos.toRadixString(16)} 处被截断');
    }
    return data[pos++];
  }

  int peek() {
    if (pos >= length) {
      throw MidiFormatException('文件在偏移 0x${pos.toRadixString(16)} 处被截断');
    }
    return data[pos];
  }

  int readU16() => (readU8() << 8) | readU8();

  int readU32() =>
      (readU8() << 24) | (readU8() << 16) | (readU8() << 8) | readU8();

  void skip(int n) {
    if (pos + n > length) {
      throw MidiFormatException('文件在偏移 0x${pos.toRadixString(16)} 处被截断');
    }
    pos += n;
  }

  List<int> readBytes(int n) {
    if (pos + n > length) {
      throw MidiFormatException('文件在偏移 0x${pos.toRadixString(16)} 处被截断');
    }
    final out = data.sublist(pos, pos + n);
    pos += n;
    return out;
  }

  /// 变长数值（最多 4 字节）。
  int readVarLen() {
    var value = 0;
    for (var i = 0; i < 4; i++) {
      final b = readU8();
      value = (value << 7) | (b & 0x7F);
      if ((b & 0x80) == 0) return value;
    }
    throw MidiFormatException('变长数值超过 4 字节', offset: pos - 4);
  }
}
