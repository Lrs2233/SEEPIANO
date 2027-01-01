/// Song 文档模型：由 MIDI 文件构建的音符集合与 Tempo Map（纯 Dart）。
library;

import '../midi/smf_types.dart';
import '../time_map/time_map.dart';

/// 手：左手 / 右手。
enum Hand { left, right }

/// 音符模型。tick 为绝对时间（PPQ 单位），key 为 MIDI 音高（0–127）。
class Note {
  Note({
    required this.id,
    required this.track,
    required this.channel,
    required this.key,
    required this.tickOn,
    required this.tickOff,
    required this.velocity,
    this.hand,
    this.finger,
  });

  final int id;

  /// 轨道（0 / 1 = 编辑模式 Q/E 分轨后的两种颜色）。
  int track;
  final int channel;

  int key;
  int tickOn;
  int tickOff;
  int velocity;

  /// 左右手分配（null = 未分配）。
  Hand? hand;

  /// 手指编号 1–5（1=拇指，5=小指；null = 未分配）。
  int? finger;

  double get durationTicks => (tickOff - tickOn).toDouble();

  Note copy() => Note(
        id: id,
        track: track,
        channel: channel,
        key: key,
        tickOn: tickOn,
        tickOff: tickOff,
        velocity: velocity,
        hand: hand,
        finger: finger,
      );
}

/// 延音踏板（CC64）事件：tick 时刻 down=true 踩下 / false 松开（按通道）。
class SustainPedalEvent {
  const SustainPedalEvent(this.tick, this.channel, this.down);

  final int tick;
  final int channel;
  final bool down;
}

/// 从解析出的 [MidiFile] 构建的歌曲模型。
class Song {
  Song({
    required this.ppq,
    required this.tempoMap,
    required this.notes,
    required this.midiFile,
    this.pedals = const <SustainPedalEvent>[],
  });

  final int ppq;
  final TempoMap tempoMap;

  /// 音符列表，按 tickOn 升序。
  final List<Note> notes;

  /// 原始 MIDI 结构（用于导出）。
  final MidiFile midiFile;

  /// 延音踏板（CC64）事件，按 tick 升序。
  final List<SustainPedalEvent> pedals;

  // —— 延音踏板段（按通道）预计算：starts/ends 平行数组，二分查找 O(log S) ——
  Map<int, List<int>>? _pedalStarts;
  Map<int, List<int>>? _pedalEnds;
  double? _endTickCache;

  void _buildPedalSegments() {
    final starts = <int, List<int>>{};
    final ends = <int, List<int>>{};
    final open = <int, int>{};
    for (final p in pedals) {
      if (p.down) {
        open.putIfAbsent(p.channel, () => p.tick);
      } else {
        final s = open.remove(p.channel);
        if (s != null) {
          (starts[p.channel] ??= <int>[]).add(s);
          (ends[p.channel] ??= <int>[]).add(p.tick);
        }
      }
    }
    _pedalStarts = starts;
    _pedalEnds = ends;
  }

  // —— 延音踏板（CC64）整体状态段（合并所有通道）—— 供播放页踏板指示器查询 ——
  List<int>? _pedalDownStarts;
  List<int>? _pedalDownEnds;

  void _buildPedalDownIntervals() {
    final down = <int>{};
    final starts = <int>[];
    final ends = <int>[];
    int? since;
    for (final p in pedals) {
      if (p.down) {
        down.add(p.channel);
      } else {
        down.remove(p.channel);
      }
      if (down.isNotEmpty && since == null) since = p.tick;
      if (down.isEmpty && since != null) {
        starts.add(since);
        ends.add(p.tick);
        since = null;
      }
    }
    if (since != null) {
      // 踏板最后没松开 → 一直算踩下
      starts.add(since);
      ends.add(1 << 30);
    }
    _pedalDownStarts = starts;
    _pedalDownEnds = ends;
  }

  /// 某 tick 时是否有任意通道的延音踏板（CC64）踩下 —— 播放页踏板指示器用。
  bool pedalDownAtTick(int tick) {
    if (pedals.isEmpty) return false;
    if (_pedalDownStarts == null) _buildPedalDownIntervals();
    final starts = _pedalDownStarts!;
    if (starts.isEmpty) return false;
    var lo = 0;
    var hi = starts.length - 1;
    var ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (starts[mid] <= tick) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return ans >= 0 && tick < _pedalDownEnds![ans];
  }

  /// 含延音踏板效果后的实际收音 tick：
  /// 若音符 tickOff 时踏板踩下 → 收音延到该踏板松开的 tick。
  /// （踏板段已预计算，二分查找 O(log S)；不再每次遍历全部踏板。）
  int soundingEndTick(Note note) {
    final t = note.tickOff;
    if (pedals.isEmpty) return t;
    if (_pedalStarts == null) _buildPedalSegments();
    final starts = _pedalStarts![note.channel];
    if (starts == null) return t;
    final ends = _pedalEnds![note.channel]!;
    var lo = 0;
    var hi = starts.length - 1;
    var ans = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (starts[mid] <= t) {
        ans = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    if (ans >= 0 && t < ends[ans]) return ends[ans];
    return t;
  }

  /// 乐曲结束 tick（考虑延音踏板：最后一个音符实际收音）。带缓存。
  double get endTick {
    final cached = _endTickCache;
    if (cached != null) return cached;
    if (notes.isEmpty) return _endTickCache = 0;
    var m = 0;
    for (final n in notes) {
      final e = soundingEndTick(n);
      if (e > m) m = e;
    }
    return _endTickCache = m.toDouble();
  }

  /// 按 tickOff 升序的索引表（惰性缓存，供 visibleNotes 二分用）。
  List<int>? _tickOffOrder;
  List<int> get tickOffOrder {
    final cached = _tickOffOrder;
    if (cached != null) return cached;
    final idx = List<int>.generate(notes.length, (i) => i);
    idx.sort((a, b) => notes[a].tickOff.compareTo(notes[b].tickOff));
    return _tickOffOrder = idx;
  }

  /// 音符被编辑（移动 / 改时值 / 增删）后清掉时长缓存。
  void invalidateTimingCache() {
    _endTickCache = null;
    _tickOffOrder = null;
  }

  double get durationSeconds => tempoMap.tickToSeconds(endTick.round());

  // —— 力度可视化：曲内归一化（p10 → 0%，p90 → 100%） ——
  int? _velLow;
  int? _velHigh;

  void _ensureVelocityRange() {
    if (_velLow != null) return;
    final v = notes.map((n) => n.velocity).toList()..sort();
    if (v.isEmpty) {
      _velLow = 0;
      _velHigh = 127;
      return;
    }
    int q(double f) => v[((v.length - 1) * f).round()];
    _velLow = q(0.10);
    _velHigh = q(0.90);
  }

  /// 力度归一化百分比（0–100）：以本曲音符力度的 p10 → 0%、p90 → 100% 线性映射，
  /// 比 1–127 的绝对值更能拉开一首曲子里力度的差别。
  /// 退化情况（全曲力度相同）退回按 1–127 的原始比例。
  /// 力度被编辑后清掉归一化缓存（下次显示时重新统计 p10/p90）。
  void invalidateVelocityRange() {
    _velLow = null;
    _velHigh = null;
  }

  int velocityPercent(Note note) {
    _ensureVelocityRange();
    final lo = _velLow!;
    final hi = _velHigh!;
    if (hi <= lo) {
      final p = (note.velocity / 127 * 100).round();
      return p < 0 ? 0 : (p > 100 ? 100 : p);
    }
    final t = (note.velocity - lo) / (hi - lo);
    return (t.clamp(0.0, 1.0) * 100).round();
  }
}

class _OpenNote {
  _OpenNote(this.id, this.track, this.event);

  final int id;
  final int track;
  final MidiEvent event;
}

/// 将 [MidiFile] 的事件合并为音符列表。
class SongBuilder {
  static Song build(MidiFile file) {
    final tempoMap = TempoMap.fromMidi(file);
    final open = <int, List<_OpenNote>>{};
    final notes = <Note>[];
    var nextId = 0;

    for (var t = 0; t < file.tracks.length; t++) {
      final track = file.tracks[t];
      for (final e in track.events) {
        final k = (e.channel << 8) | e.note;
        if (e.kind == MidiEventKind.noteOn && e.velocity > 0) {
          open
              .putIfAbsent(k, () => <_OpenNote>[])
              .add(_OpenNote(nextId++, t, e));
        } else if (e.kind == MidiEventKind.noteOff) {
          final list = open[k];
          if (list != null && list.isNotEmpty) {
            final o = list.removeAt(0);
            notes.add(Note(
              id: o.id,
              track: o.track,
              channel: e.channel,
              key: e.note,
              tickOn: o.event.tick,
              tickOff: e.tick,
              velocity: o.event.velocity,
            ));
          }
        }
      }
      // 轨道结束时闭合未闭合音符（宽容处理，README 说明）。
      final lastTick = track.events.isEmpty ? 0 : track.events.last.tick;
      for (final list in open.values) {
        final toClose = list.where((o) => o.track == t).toList();
        for (final o in toClose) {
          notes.add(Note(
            id: o.id,
            track: o.track,
            channel: o.event.channel,
            key: o.event.note,
            tickOn: o.event.tick,
            tickOff: lastTick,
            velocity: o.event.velocity,
          ));
          list.remove(o);
        }
      }
    }

    notes.sort((a, b) {
      final byTick = a.tickOn.compareTo(b.tickOn);
      return byTick != 0 ? byTick : a.id.compareTo(b.id);
    });

    // 收集延音踏板（CC64）事件（所有轨道/通道）。
    final pedals = <SustainPedalEvent>[];
    for (final track in file.tracks) {
      for (final e in track.events) {
        if (e.kind == MidiEventKind.controlChange && e.controlNumber == 64) {
          pedals
              .add(SustainPedalEvent(e.tick, e.channel, e.controlValue >= 64));
        }
      }
    }
    pedals.sort((a, b) => a.tick.compareTo(b.tick));

    return Song(
        ppq: file.ppq,
        tempoMap: tempoMap,
        notes: notes,
        midiFile: file,
        pedals: pedals);
  }
}
