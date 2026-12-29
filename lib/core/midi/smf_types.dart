/// SMF（Standard MIDI File）基础类型定义。
library;

/// MIDI 文件非法或损坏时抛出的异常，携带可读的错误信息与字节偏移。
class MidiFormatException implements Exception {
  const MidiFormatException(this.message, {this.offset});

  /// 错误描述。
  final String message;

  /// 出错的字节偏移（可能为 null）。
  final int? offset;

  @override
  String toString() {
    final where = offset == null ? '' : '（偏移 0x${offset!.toRadixString(16)}）';
    return 'MidiFormatException: $message$where';
  }
}

/// MIDI 事件种类。
enum MidiEventKind {
  noteOn,
  noteOff,
  controlChange,
  programChange,
  pitchBend,
  meta,
  sysex,
  unknown,
}

/// 单个 MIDI 事件（轨道中的一条消息，tick 为绝对时间）。
class MidiEvent {
  MidiEvent({
    required this.tick,
    required this.kind,
    this.channel = 0,
    this.note = 0,
    this.velocity = 0,
    this.controlNumber = 0,
    this.controlValue = 0,
    this.program = 0,
    this.pitchBend = 0,
    this.metaType = -1,
    this.metaData = const <int>[],
    this.track = 0,
  });

  final int tick;
  final MidiEventKind kind;

  /// 通道 0–15（仅通道事件有意义）。
  final int channel;
  final int note;
  final int velocity;

  /// 控制器号 / 值（controlChange）。
  final int controlNumber;
  final int controlValue;

  /// 音色号（programChange）。
  final int program;

  /// 弯音值 -8192..8191（pitchBend）。
  final int pitchBend;

  /// Meta 类型（仅 meta 有效；-1 表示无）。
  final int metaType;

  /// Meta / sysex 原始数据。
  final List<int> metaData;

  /// 所属轨道号。
  final int track;

  @override
  String toString() {
    final sb = StringBuffer('MidiEvent(tick: $tick, kind: $kind, ch: $channel');
    if (kind == MidiEventKind.noteOn || kind == MidiEventKind.noteOff) {
      sb.write(', note: $note, vel: $velocity');
    }
    if (kind == MidiEventKind.meta) {
      sb.write(', meta: 0x${metaType.toRadixString(16)}');
    }
    sb.write(')');
    return sb.toString();
  }
}

/// 一条轨道。
class MidiTrack {
  MidiTrack({List<MidiEvent>? events}) : events = events ?? <MidiEvent>[];

  final List<MidiEvent> events;
}

/// 解析后的 MIDI 文件。
class MidiFile {
  MidiFile({
    required this.format,
    required this.ppq,
    required this.tracks,
    this.smpte = false,
  });

  /// SMF 格式（0/1/2）。P0 完整支持 0/1；2 按多轨处理并在 README 标注。
  final int format;

  /// 每四分音符 tick 数（PPQ）。SMPTE 时间格式时为 0。
  final int ppq;

  /// 是否使用 SMPTE 时间格式（P0 不支持时间换算与导出，仅可解析）。
  final bool smpte;

  final List<MidiTrack> tracks;

  int get trackCount => tracks.length;

  Iterable<MidiEvent> get allEvents sync* {
    for (final t in tracks) {
      yield* t.events;
    }
  }
}
