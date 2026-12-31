library;

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

/// 可连接的电钢琴 / MIDI 输入设备。
class MidiInputDevice {
  const MidiInputDevice({required this.id, required this.name});

  /// Windows: winmm 设备索引；Android: MidiDeviceInfo.id。
  final int id;
  final String name;
}

/// 从电钢琴收到的一条 MIDI 事件。
class MidiInputEvent {
  const MidiInputEvent({
    required this.type,
    required this.key,
    required this.velocity,
    required this.channel,
    this.time = 0,
  });

  /// 1 = note on，0 = note off，2 = CC（目前只透传 CC64 延音踏板）。
  final int type;
  final int key;
  final int velocity;
  final int channel;

  /// 平台单调时钟秒（仅作排序/调试用）。
  final double time;
}

typedef _CountNative = Int32 Function();
typedef _CountDart = int Function();

typedef _NameNative = Int32 Function(Int32 index, Pointer<Utf8> out, Int32 cap);
typedef _NameDart = int Function(int index, Pointer<Utf8> out, int cap);

typedef _OpenNative = Int32 Function(Int32 index);
typedef _OpenDart = int Function(int index);

typedef _CloseNative = Void Function();
typedef _CloseDart = void Function();

typedef _PollNative = Int32 Function(
    Pointer<Double> times,
    Pointer<Int32> types,
    Pointer<Int32> keys,
    Pointer<Int32> vels,
    Pointer<Int32> chans,
    Int32 max);
typedef _PollDart = int Function(Pointer<Double> times, Pointer<Int32> types,
    Pointer<Int32> keys, Pointer<Int32> vels, Pointer<Int32> chans, int max);

/// 电钢琴 MIDI 输入的统一入口（Windows winmm / Android android.media.midi）。
class MidiInput {
  static const MethodChannel _channel = MethodChannel('midi_waterfall/android');

  static bool get supported => Platform.isWindows || Platform.isAndroid;

  static DynamicLibrary? _lib;
  static _CountDart? _count;
  static _NameDart? _name;
  static _OpenDart? _open;
  static _CloseDart? _close;
  static _PollDart? _poll;

  static void _ensureWin() {
    if (_lib != null) return;
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final lib = DynamicLibrary.open(
        '$exeDir${Platform.pathSeparator}midi_waterfall_native.dll');
    _count = lib.lookupFunction<_CountNative, _CountDart>('mw_midi_in_count');
    _name = lib.lookupFunction<_NameNative, _NameDart>('mw_midi_in_name');
    _open = lib.lookupFunction<_OpenNative, _OpenDart>('mw_midi_in_open');
    _close = lib.lookupFunction<_CloseNative, _CloseDart>('mw_midi_in_close');
    _poll = lib.lookupFunction<_PollNative, _PollDart>('mw_midi_in_poll');
    _lib = lib;
  }

  static String _winName(int index) {
    final buf = calloc<Uint8>(256).cast<Utf8>();
    try {
      _name!(index, buf, 255);
      return buf.toDartString();
    } finally {
      calloc.free(buf);
    }
  }

  /// 列出可用 MIDI 输入设备。
  static Future<List<MidiInputDevice>> listDevices() async {
    if (Platform.isAndroid) {
      try {
        final raw = await _channel.invokeListMethod<dynamic>('midiInList') ??
            <dynamic>[];
        return <MidiInputDevice>[
          for (final e in raw)
            if (e is Map)
              MidiInputDevice(
                id: (e['id'] as num?)?.toInt() ?? -1,
                name: (e['name'] ?? '').toString(),
              ),
        ];
      } catch (_) {
        return <MidiInputDevice>[];
      }
    }
    if (Platform.isWindows) {
      try {
        _ensureWin();
        final n = _count!();
        return <MidiInputDevice>[
          for (var i = 0; i < n; i++) MidiInputDevice(id: i, name: _winName(i)),
        ];
      } catch (_) {
        return <MidiInputDevice>[];
      }
    }
    return <MidiInputDevice>[];
  }

  /// 打开设备；成功返回 true。会先关掉之前的连接。
  static Future<bool> open(int id) async {
    if (Platform.isAndroid) {
      try {
        return await _channel.invokeMethod<bool>('midiInOpen', id) ?? false;
      } catch (_) {
        return false;
      }
    }
    if (Platform.isWindows) {
      try {
        _ensureWin();
        return _open!(id) == 0;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  static Future<void> close() async {
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<void>('midiInClose');
      } catch (_) {}
      return;
    }
    if (Platform.isWindows) {
      try {
        _ensureWin();
        _close!();
      } catch (_) {}
    }
  }

  static const int _pollMax = 256;
  static Pointer<Double>? _times;
  static Pointer<Int32>? _types;
  static Pointer<Int32>? _keys;
  static Pointer<Int32>? _vels;
  static Pointer<Int32>? _chans;

  /// 取走自上次调用以来的事件。
  static Future<List<MidiInputEvent>> poll() async {
    if (Platform.isAndroid) {
      try {
        final raw = await _channel.invokeListMethod<dynamic>('midiInPoll') ??
            <dynamic>[];
        return <MidiInputEvent>[
          for (final e in raw)
            if (e is Map)
              MidiInputEvent(
                type: (e['type'] as num?)?.toInt() ?? -1,
                key: (e['key'] as num?)?.toInt() ?? 0,
                velocity: (e['velocity'] as num?)?.toInt() ?? 0,
                channel: (e['channel'] as num?)?.toInt() ?? 0,
              ),
        ];
      } catch (_) {
        return <MidiInputEvent>[];
      }
    }
    if (Platform.isWindows) {
      try {
        _ensureWin();
        _times ??= calloc<Double>(_pollMax);
        _types ??= calloc<Int32>(_pollMax);
        _keys ??= calloc<Int32>(_pollMax);
        _vels ??= calloc<Int32>(_pollMax);
        _chans ??= calloc<Int32>(_pollMax);
        final n = _poll!(_times!, _types!, _keys!, _vels!, _chans!, _pollMax);
        return <MidiInputEvent>[
          for (var i = 0; i < n; i++)
            MidiInputEvent(
              type: _types![i],
              key: _keys![i],
              velocity: _vels![i],
              channel: _chans![i],
              time: _times![i],
            ),
        ];
      } catch (_) {
        return <MidiInputEvent>[];
      }
    }
    return <MidiInputEvent>[];
  }
}
