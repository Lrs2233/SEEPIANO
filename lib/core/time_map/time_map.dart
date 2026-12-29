/// Tempo Map：基于 Tempo / Time Signature 事件的 tick ↔ 秒 换算（纯 Dart）。
///
/// 所有时间换算必须经由本模块，禁止直接使用"固定 BPM"近似。
library;

import '../midi/smf_types.dart';

/// 一个速度事件（tick, 每四分音符秒数）。
class TempoEvent {
  const TempoEvent(this.tick, this.secondsPerQuarter);

  final int tick;

  /// 每四分音符的秒数（60 / BPM）。
  final double secondsPerQuarter;
}

/// 一个拍号事件。
class TimeSigEvent {
  const TimeSigEvent(this.tick, this.numerator, this.denominator);

  final int tick;

  /// 每小节拍数。
  final int numerator;

  /// 以几分音符为一拍（2 的幂，如 4、8）。
  final int denominator;

  /// 一拍的时长（以四分音符计）。
  double get beatLengthInQuarters => 4.0 / denominator;
}

/// Tempo Map：分段线性积分换算。
class TempoMap {
  TempoMap({
    required this.ppq,
    List<TempoEvent>? tempoList,
    List<TimeSigEvent>? timeSigList,
  })  : assert(ppq > 0, 'PPQ 必须大于 0（SMPTE 时间格式不受支持）'),
        tempos = [...?tempoList]..sort((a, b) => a.tick.compareTo(b.tick)),
        timeSigs = [...?timeSigList]..sort((a, b) => a.tick.compareTo(b.tick)) {
    // 归一化：tick 0 处必须有速度与拍号，否则补默认值。
    if (tempos.isEmpty) {
      tempos.add(const TempoEvent(0, 0.5)); // 120 BPM
    } else if (tempos.first.tick > 0) {
      tempos.insert(0, const TempoEvent(0, 0.5));
    }
    if (timeSigs.isEmpty) {
      timeSigs.add(const TimeSigEvent(0, 4, 4));
    } else if (timeSigs.first.tick > 0) {
      timeSigs.insert(0, const TimeSigEvent(0, 4, 4));
    }
  }

  /// 从解析出的 MIDI 文件构建。
  factory TempoMap.fromMidi(MidiFile file) {
    final tempos = <TempoEvent>[];
    final timeSigs = <TimeSigEvent>[];
    for (final e in file.allEvents) {
      if (e.kind != MidiEventKind.meta) continue;
      if (e.metaType == 0x51 && e.metaData.length >= 3) {
        final us = (e.metaData[0] << 16) | (e.metaData[1] << 8) | e.metaData[2];
        if (us > 0) {
          tempos.add(TempoEvent(e.tick, us / 1000000.0));
        }
      } else if (e.metaType == 0x58 && e.metaData.length >= 2) {
        timeSigs.add(TimeSigEvent(e.tick, e.metaData[0], 1 << e.metaData[1]));
      }
    }
    return TempoMap(ppq: file.ppq, tempoList: tempos, timeSigList: timeSigs);
  }

  /// 每四分音符 tick 数。
  final int ppq;

  /// 速度事件（按 tick 升序，首项 tick 恒为 0）。
  final List<TempoEvent> tempos;

  /// 拍号事件（按 tick 升序）。
  final List<TimeSigEvent> timeSigs;

  /// tick → 秒（分段积分）。
  double tickToSeconds(int tick) {
    if (tick <= 0) return 0;
    var seconds = 0.0;
    var lastTick = 0;
    var spq = tempos.first.secondsPerQuarter;
    for (final t in tempos) {
      if (t.tick >= tick) break;
      seconds += (t.tick - lastTick) / ppq * spq;
      lastTick = t.tick;
      spq = t.secondsPerQuarter;
    }
    return seconds + (tick - lastTick) / ppq * spq;
  }

  /// 秒 → tick（分段逆积分，四舍五入）。
  int secondsToTick(double seconds) {
    if (seconds <= 0) return 0;
    var remaining = seconds;
    var lastTick = 0;
    var spq = tempos.first.secondsPerQuarter;
    for (final t in tempos) {
      final segSeconds = (t.tick - lastTick) / ppq * spq;
      if (remaining < segSeconds) break;
      remaining -= segSeconds;
      lastTick = t.tick;
      spq = t.secondsPerQuarter;
    }
    return lastTick + (remaining / spq * ppq).round();
  }

  /// 时间段 tickStart..tickEnd 的秒数。
  double tickRangeToSeconds(int tickStart, int tickEnd) =>
      tickToSeconds(tickEnd) - tickToSeconds(tickStart);

  /// tick 所在小节号（从 0 开始）。按当前拍号累计，支持中途变拍号。
  int barAtTick(int tick) {
    var bar = 0;
    var lastTick = 0;
    var beatsPerBar = 4.0; // 默认 4/4
    for (final ts in timeSigs) {
      if (ts.tick >= tick) break;
      bar += ((ts.tick - lastTick) / ppq / beatsPerBar).floor();
      beatsPerBar = ts.numerator * ts.beatLengthInQuarters;
      lastTick = ts.tick;
    }
    return bar + ((tick - lastTick) / ppq / beatsPerBar).floor();
  }

  /// 第 [bar] 小节的起始 tick（与 [barAtTick] 互逆）。
  int barStartTick(int bar) {
    var bars = 0;
    var lastTick = 0;
    var beatsPerBar = 4.0;
    for (final ts in timeSigs) {
      final barsInSeg = ((ts.tick - lastTick) / ppq / beatsPerBar).floor();
      if (bars + barsInSeg > bar) break;
      bars += barsInSeg;
      beatsPerBar = ts.numerator * ts.beatLengthInQuarters;
      lastTick = ts.tick;
    }
    return lastTick + ((bar - bars) * beatsPerBar * ppq).round();
  }

  /// [tick] 处生效的拍号。
  TimeSigEvent timeSigAt(int tick) {
    var current = timeSigs.first;
    for (final ts in timeSigs) {
      if (ts.tick > tick) break;
      current = ts;
    }
    return current;
  }

  /// [tick] 处生效的速度事件。
  TempoEvent tempoAtTick(int tick) {
    var current = tempos.first;
    for (final t in tempos) {
      if (t.tick > tick) break;
      current = t;
    }
    return current;
  }

  /// [tick] 处的绝对 BPM（原谱 tempo，不含用户速度百分比）。
  double bpmAtTick(int tick) => 60.0 / tempoAtTick(tick).secondsPerQuarter;
}
