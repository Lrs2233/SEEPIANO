import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:ffi/ffi.dart';

import '../core/document/song.dart';

/// SF2 中的一个 preset 信息。
class PresetInfo {
  const PresetInfo({
    required this.index,
    required this.name,
    required this.bank,
    required this.program,
  });

  final int index;
  final String name;
  final int bank;
  final int program;

  @override
  String toString() => '$name (bank $bank, program $program)';
}

typedef _InitNative = Int32 Function(Int32 sampleRate);
typedef _InitDart = int Function(int sampleRate);
typedef _VoidNative = Void Function();
typedef _VoidDart = void Function();
typedef _LoadSf2Native = Int32 Function(Pointer<Utf8> path);
typedef _LoadSf2Dart = int Function(Pointer<Utf8> path);
typedef _PresetInfoNative = Int32 Function(Int32 index, Pointer<Utf8> name,
    Int32 cap, Pointer<Int32> bank, Pointer<Int32> program);
typedef _PresetInfoDart = int Function(int index, Pointer<Utf8> name, int cap,
    Pointer<Int32> bank, Pointer<Int32> program);
typedef _SelectPresetNative = Int32 Function(Int32 index);
typedef _SelectPresetDart = int Function(int index);
typedef _SetSongNative = Int32 Function(
    Pointer<Double> tOn,
    Pointer<Double> tOff,
    Pointer<Int32> keys,
    Pointer<Int32> vels,
    Int32 count,
    Double duration);
typedef _SetSongDart = int Function(Pointer<Double> tOn, Pointer<Double> tOff,
    Pointer<Int32> keys, Pointer<Int32> vels, int count, double duration);
typedef _SeekNative = Void Function(Double seconds);
typedef _SeekDart = void Function(double seconds);
typedef _SetRateNative = Void Function(Double rate);
typedef _SetRateDart = void Function(double rate);
typedef _GetDoubleNative = Double Function();
typedef _GetDoubleDart = double Function();
typedef _MuteNative = Void Function(Int32 muted);
typedef _MuteDart = void Function(int muted);
typedef _GetIntNative = Int32 Function();
typedef _GetIntDart = int Function();
typedef _PreviewNoteNative = Void Function(Int32 key, Int32 vel);
typedef _PreviewNoteDart = void Function(int key, int vel);
typedef _LiveNoteOnNative = Void Function(Int32 key, Int32 vel);
typedef _LiveNoteOnDart = void Function(int key, int vel);
typedef _LiveNoteOffNative = Void Function(Int32 key);
typedef _LiveNoteOffDart = void Function(int key);

/// midi_waterfall_native.dll 的 FFI 封装。
///
/// 线程说明：这些 C 入口内部加锁；音频回调本身在 native 线程，不经过 Dart。
class NativeAudioEngine {
  NativeAudioEngine._(this._lib) {
    _init = _lib.lookupFunction<_InitNative, _InitDart>('mw_init');
    _shutdown = _lib.lookupFunction<_VoidNative, _VoidDart>('mw_shutdown');
    _loadSf2 = _lib.lookupFunction<_LoadSf2Native, _LoadSf2Dart>('mw_load_sf2');
    _unloadSf2 = _lib.lookupFunction<_VoidNative, _VoidDart>('mw_unload_sf2');
    _hasFont = _lib.lookupFunction<_GetIntNative, _GetIntDart>('mw_has_font');
    _presetCount =
        _lib.lookupFunction<_GetIntNative, _GetIntDart>('mw_preset_count');
    _presetInfo = _lib
        .lookupFunction<_PresetInfoNative, _PresetInfoDart>('mw_preset_info');
    _selectPreset = _lib.lookupFunction<_SelectPresetNative, _SelectPresetDart>(
        'mw_select_preset');
    _setSong = _lib.lookupFunction<_SetSongNative, _SetSongDart>('mw_set_song');
    _updateSongFn =
        _lib.lookupFunction<_SetSongNative, _SetSongDart>('mw_update_song');
    _play = _lib.lookupFunction<_VoidNative, _VoidDart>('mw_play');
    _pause = _lib.lookupFunction<_VoidNative, _VoidDart>('mw_pause');
    _seek = _lib.lookupFunction<_SeekNative, _SeekDart>('mw_seek');
    _setRateFn =
        _lib.lookupFunction<_SetRateNative, _SetRateDart>('mw_set_rate');
    _getPosition = _lib
        .lookupFunction<_GetDoubleNative, _GetDoubleDart>('mw_get_position');
    _getDuration = _lib
        .lookupFunction<_GetDoubleNative, _GetDoubleDart>('mw_get_duration');
    _isPlayingFn =
        _lib.lookupFunction<_GetIntNative, _GetIntDart>('mw_is_playing');
    _getSampleRate =
        _lib.lookupFunction<_GetIntNative, _GetIntDart>('mw_get_sample_rate');
    _previewNote = _lib.lookupFunction<_PreviewNoteNative, _PreviewNoteDart>(
        'mw_preview_note');
    _liveNoteOn = _lib
        .lookupFunction<_LiveNoteOnNative, _LiveNoteOnDart>('mw_live_note_on');
    _liveNoteOff = _lib.lookupFunction<_LiveNoteOffNative, _LiveNoteOffDart>(
        'mw_live_note_off');
    _setMutedFn = _lib.lookupFunction<_MuteNative, _MuteDart>('mw_set_muted');
  }

  final DynamicLibrary _lib;
  String? _dllPath;

  late final _InitDart _init;
  late final _VoidDart _shutdown;
  late final _LoadSf2Dart _loadSf2;
  late final _VoidDart _unloadSf2;
  late final _GetIntDart _hasFont;
  late final _GetIntDart _presetCount;
  late final _PresetInfoDart _presetInfo;
  late final _SelectPresetDart _selectPreset;
  late final _SetSongDart _setSong;
  late final _SetSongDart _updateSongFn;
  late final _VoidDart _play;
  late final _VoidDart _pause;
  late final _SeekDart _seek;
  late final _SetRateDart _setRateFn;
  late final _GetDoubleDart _getPosition;
  late final _GetDoubleDart _getDuration;
  late final _GetIntDart _isPlayingFn;
  late final _GetIntDart _getSampleRate;
  late final _PreviewNoteDart _previewNote;
  late final _LiveNoteOnDart _liveNoteOn;
  late final _LiveNoteOffDart _liveNoteOff;
  late final _MuteDart _setMutedFn;

  /// 从 exe 同目录加载 native DLL；失败返回 null（调用方回退到模拟时钟）。
  static NativeAudioEngine? tryOpen() {
    if (Platform.isAndroid) {
      try {
        final lib = DynamicLibrary.open('libmidi_waterfall_native.so');
        final engine = NativeAudioEngine._(lib)
          .._dllPath = 'libmidi_waterfall_native.so';
        if (engine._init(48000) != 0) return null;
        return engine;
      } catch (_) {
        return null;
      }
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final sep = Platform.pathSeparator;
    return openFromPath('$exeDir${sep}midi_waterfall_native.dll');
  }

  /// 从指定路径打开并初始化（供工具/测试用）。
  static NativeAudioEngine? openFromPath(String dllPath) {
    try {
      if (!File(dllPath).existsSync()) return null;
      final lib = DynamicLibrary.open(dllPath);
      final engine = NativeAudioEngine._(lib).._dllPath = dllPath;
      if (engine._init(48000) != 0) return null;
      return engine;
    } catch (_) {
      return null;
    }
  }

  bool get hasFont => _hasFont() != 0;
  double get positionSeconds => _getPosition();
  double get durationSeconds => _getDuration();
  bool get isPlaying => _isPlayingFn() != 0;
  int get sampleRate => _getSampleRate();

  /// 加载 SF2。返回 preset 数量（>0）；<0 表示失败。
  int loadSf2(String path) {
    final p = path.toNativeUtf8();
    try {
      return _loadSf2(p);
    } finally {
      calloc.free(p);
    }
  }

  /// 在后台 isolate 中加载 SF2（大文件不阻塞 UI）；返回 preset 数或错误码。
  /// 注意：C 侧全局状态同进程共享，所以 isolate 里调用同一个 DLL 的入口即可。
  Future<int> loadSf2InBackground(String path) {
    final dll = _dllPath;
    if (dll == null) return Future<int>.value(-20);
    return Isolate.run(() => _loadSf2Isolated(dll, path));
  }

  void unloadSf2() => _unloadSf2();

  int presetCount() => _presetCount();

  List<PresetInfo> presets() {
    final n = _presetCount();
    final out = <PresetInfo>[];
    if (n <= 0) return out;
    final nameBuf = calloc<Uint8>(64).cast<Utf8>();
    final bankPtr = calloc<Int32>();
    final progPtr = calloc<Int32>();
    try {
      for (var i = 0; i < n; i++) {
        final rc = _presetInfo(i, nameBuf, 64, bankPtr, progPtr);
        if (rc != 0) continue;
        out.add(PresetInfo(
          index: i,
          name: nameBuf.toDartString(),
          bank: bankPtr.value,
          program: progPtr.value,
        ));
      }
    } finally {
      calloc.free(nameBuf);
      calloc.free(bankPtr);
      calloc.free(progPtr);
    }
    return out;
  }

  int selectPreset(int index) => _selectPreset(index);

  /// 把 Song 的音符（按 tempo map 折算成原始秒）交给 native 调度。
  /// 会重置播放位置到 0。
  void setSong(Song song) => _sendSong(_setSong, song);

  /// 用编辑后的音符更新 native 事件表，**保持当前播放位置**（编辑即时生效）。
  void updateSong(Song song) => _sendSong(_updateSongFn, song);

  void _sendSong(_SetSongDart fn, Song song) {
    final notes = song.notes;
    final n = notes.length;
    final tempo = song.tempoMap;
    final cap = math.max(n, 1);
    final tOn = calloc<Double>(cap);
    final tOff = calloc<Double>(cap);
    final keys = calloc<Int32>(cap);
    final vels = calloc<Int32>(cap);
    try {
      for (var i = 0; i < n; i++) {
        final note = notes[i];
        tOn[i] = tempo.tickToSeconds(note.tickOn);
        tOff[i] = tempo.tickToSeconds(song.soundingEndTick(note));
        keys[i] = note.key;
        vels[i] = note.velocity;
      }
      final rc = fn(tOn, tOff, keys, vels, n, song.durationSeconds);
      if (rc != 0) {
        throw StateError('mw_set_song/mw_update_song 失败: $rc');
      }
    } finally {
      calloc.free(tOn);
      calloc.free(tOff);
      calloc.free(keys);
      calloc.free(vels);
    }
  }

  void play() => _play();
  void pause() => _pause();
  void seek(double seconds) => _seek(seconds);
  void setRate(double rate) => _setRateFn(rate);

  /// 静音输出（位置仍照常推进）——练习模式用。
  void setMuted(bool muted) {
    try {
      _setMutedFn(muted ? 1 : 0);
    } catch (_) {}
  }

  /// 预览单个音符（单击选中 / 悬浮放下时）—— 暂停时也可发声，不改变播放位置。
  void previewNote(int key, {int velocity = 100}) {
    try {
      _previewNote(key, velocity);
    } catch (_) {}
  }

  /// 电钢琴实时弹奏：按下（暂停时也会出声）。
  void liveNoteOn(int key, {int velocity = 100}) {
    try {
      _liveNoteOn(key, velocity);
    } catch (_) {}
  }

  /// 电钢琴实时弹奏：松开。
  void liveNoteOff(int key) {
    try {
      _liveNoteOff(key);
    } catch (_) {}
  }

  void shutdown() => _shutdown();
}

/// 后台 isolate 入口：打开同一 DLL 并调用 mw_load_sf2。
int _loadSf2Isolated(String dllPath, String path) {
  final lib = DynamicLibrary.open(dllPath);
  final fn = lib.lookupFunction<_LoadSf2Native, _LoadSf2Dart>('mw_load_sf2');
  final p = path.toNativeUtf8();
  try {
    return fn(p);
  } finally {
    calloc.free(p);
  }
}
