import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/settings.dart';
import '../audio/audio_clock.dart';
import '../audio/native_audio_engine.dart';
import '../core/document/song.dart';
import '../core/document/edit_commands.dart';
import '../core/hand_assign/fingering_isolate.dart';
import '../core/hand_assign/hand_assigner.dart';
import '../core/hand_assign/hand_data_store.dart';
import '../core/midi/midi_export.dart';
import '../core/midi/midi_input.dart';
import '../core/practice/practice_tolerance.dart';
import '../render/hand_kinematics.dart';
import '../render/transport_clock.dart';
import '../render/note_hit_test.dart';
import '../render/waterfall_config.dart';
import '../render/layout_strategy.dart';
import '../render/waterfall_painter.dart';
import '../render/wavy_progress_bar.dart';
import 'android_files.dart';
import 'backdrop_view.dart';
import 'hand3d_holo_controls.dart';
import 'fingering_hub_group.dart';
import 'hands3d_overlay.dart';
import 'motion.dart';
import 'note_action_menu.dart';
import 'pedal_indicator.dart';
import 'settings_page.dart';
import 'sound_font_sheet.dart';
import 'theme/app_theme.dart';

/// 播放页：顶部控制区（波浪进度条在最顶端）+ 下方整块瀑布流舞台。
class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.song, this.sourcePath});

  final Song song;
  final String? sourcePath;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with SingleTickerProviderStateMixin {
  late final TransportClock _clock;
  NativeAudioEngine? _engine;
  bool _sf2Initialized = false;
  bool _sf2Retrying = false;
  bool _fingeringPending = false;
  int _handsVersion = 0;
  late final SongDocument _doc;
  bool _noteAdjustMode = false;
  bool _editMode = false;
  Note? _selectedNote;
  Note? _dragNote;
  bool _dragResize = false;

  // —— 桌面编辑模式：框选批量编辑 ——
  bool _boxSelecting = false;
  Offset? _boxStart;
  Offset? _boxNow;
  Size _boxSize = Size.zero;
  WaterfallConfig? _boxConfig;
  final Set<int> _multiSelectedIds = <int>{};

  // —— 电钢琴 MIDI 输入 / 录制 ——
  String? _midiDeviceName;
  Timer? _midiPollTimer;
  bool _midiPollBusy = false;
  final Set<int> _midiPressedKeys = <int>{};

  // —— 练习模式（电钢琴等待输入）——
  bool _practiceMode = false;
  int _practiceHand = 0; // 0 双手, 1 左手(轨道A / track 0), 2 右手(轨道B / track 1)
  bool _practiceAwaiting = false;
  List<int> _practiceGateTicks = <int>[];
  int _practiceGateIdx = 0;
  final Map<int, int> _practiceGateExpected = <int, int>{};

  /// 当前和弦里已经按下的音符 id（expected 整组保留到全部完成才清）。
  final Set<int> _practiceGateMatchedIds = <int>{};

  /// 最近一次按键时刻（毫秒时间戳）——输入侧 30ms 容差用。
  final Map<int, int> _practiceLastKeyMs = <int, int>{};
  Timer? _practiceSettleTimer;
  bool _practiceSettling = false;

  int _dragOrigTickOn = 0;
  int _dragOrigTickOff = 0;
  int _dragOrigKey = 0;
  double _dragStartX = 0;
  double _dragStartY = 0;
  double _zoom = 1.0;
  double _scrollKeys = 0.0;
  bool _panning = false;
  double _panStartX = 0;
  double _panStartScroll = 0;
  double _panStartY = 0;
  double _panStartSeconds = 0;
  bool _panSeeking = false;
  bool _panWasPlaying = false;
  bool _seekWasPlaying = false;
  Offset _doubleTapPos = Offset.zero;
  bool _floatingDrag = false;
  final GlobalKey _stageKey = GlobalKey();
  ui.Image? _fillImage;
  String _fillImagePath = '';
  double _frameEma = 0;
  bool _degraded = false;
  bool _autoDegrade = true;

  @override
  void initState() {
    super.initState();
    if (Platform.isAndroid) {
      // 播放页强制横屏
      SystemChrome.setPreferredOrientations(<DeviceOrientation>[
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      // 播放页全面屏：沉浸式（隐藏状态栏/导航栏，边缘滑动可临时唤出），
      // 配合 Android 侧的 layoutInDisplayCutoutMode=ALWAYS，内容可铺进挖孔区域
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      ));
    }
    _doc = SongDocument(widget.song);
    _doc.addListener(_onDocChanged);
    _clock = _createClock();
    _clock.addListener(_onClockPlayState);
    _clock.addListener(_onPracticeTick);
    SchedulerBinding.instance.addTimingsCallback(_onFrameTimings);
    _noteFx = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 260));
    _noteFx.addListener(() {
      if (mounted) setState(() {});
    });
    _noteFx.addStatusListener((s) {
      if (s == AnimationStatus.completed && _fxNoteId != null) {
        setState(() {
          _fxNoteId = null;
          _fxFromColor = null;
          _fxDelete = false;
        });
      }
    });
    // 指法默认关闭：这里不预计算手/指分配（大曲会耗 CPU）。
    // 用户打开"开启指法"或进入"指法调整"时由 _ensureFingersLoaded() 懒加载。
  }

  bool _fingersLoadStarted = false;

  bool _serviceRunning = false;

  /// 播放状态（只随 play/pause 变化）——顶栏播放按钮用它驱动，避免每帧重建。
  final ValueNotifier<bool> _playingNotifier = ValueNotifier<bool>(false);

  // 编辑动画：染色（Color.lerp） / 删除（缩小）过渡
  late final AnimationController _noteFx;
  int? _fxNoteId;
  Color? _fxFromColor;
  bool _fxDelete = false;

  // 双指竖直捏合 → 调整选中音符时值
  final Map<int, Offset> _activePointers = <int, Offset>{};
  bool _pinchActive = false;
  double _pinchStartDist = 1;
  int _pinchOrigTickOn = 0;
  int _pinchOrigTickOff = 0;
  Note? _pinchNote;

  final GlobalKey _settingsBtnKey = GlobalKey();

  /// Android 后台播放：播放 → 启动前台服务（通知常驻）；暂停 / 播完 → 停止服务。
  /// 后台时 Flutter 不再产帧（界面不渲染），原生音频线程继续出声。
  void _onClockPlayState() {
    final playing = _clock.isPlaying;
    if (_playingNotifier.value != playing) _playingNotifier.value = playing;
    if (playing) _retryRestoreSf2OnPlay();
    if (!Platform.isAndroid) return;
    // 练习模式是静音的（不出声）——不需要后台播放前台服务。
    // 练习中 play/pause 反复 startForegroundService / stopService 在 Android 上
    // 可能触发前台服务契约崩溃（did not then call startForeground / 不允许启动）。
    final wantService = playing && !_practiceMode;
    if (wantService == _serviceRunning) return;
    _serviceRunning = wantService;
    if (wantService) {
      unawaited(AndroidFileChannel.startPlaybackService());
    } else {
      unawaited(AndroidFileChannel.stopPlaybackService());
    }
  }

  /// 指法懒加载：默认关闭时完全不计算手/指；打开指法 / 3D 双手 / 指法调整时才加载。
  void _ensureFingersLoaded() {
    if (_fingersLoadStarted) return;
    _fingersLoadStarted = true;
    unawaited(_initHands());
  }

  /// 读取 handData（名字 → 哈希匹配；编辑过的按 note id 尽力套用）；
  /// 没有命中（或为空）则在后台 isolate 运行全局最优 Viterbi 指法，算完存为 auto。
  Future<void> _initHands() async {
    Map<int, HandFinger>? saved;
    try {
      final store = await HandDataStore.forApp();
      saved = await store.load(widget.song, widget.sourcePath);
    } catch (_) {}
    if (!mounted) return;
    if (saved != null && saved.isNotEmpty) {
      setState(() {
        for (final n in widget.song.notes) {
          final hf = saved![n.id];
          if (hf != null) {
            n.hand = hf.hand;
            n.finger = hf.finger;
          }
        }
        _handsVersion++;
      });
      return; // 命中已存指法（user / auto），不再跑自动优化
    }
    _startFingeringOptimization();
  }

  Future<void> _saveHandData(String origin) async {
    try {
      final store = await HandDataStore.forApp();
      await store.save(widget.song, widget.sourcePath, origin: origin);
    } catch (_) {}
  }

  /// 后台 isolate 运行全局最优指法（O(N) 极速，无音符数量上限），完成后回写并重绘、存 auto。
  void _startFingeringOptimization() {
    setState(() => _fingeringPending = true);
    unawaited(_runFingeringOptimization());
  }

  Future<void> _runFingeringOptimization() async {
    try {
      final assigned = await computeOptimalFingering(widget.song);
      if (!mounted) return;
      setState(() {
        for (final n in widget.song.notes) {
          final hf = assigned[n.id];
          if (hf != null) {
            n.hand = hf.hand;
            n.finger = hf.finger;
          }
        }
        _fingeringPending = false;
        _handsVersion++;
      });
      // Viterbi 结果也落 handData（origin: auto）——下次打开直接命中，不用重算
      unawaited(_saveHandData('auto'));
    } catch (_) {
      if (!mounted) return;
      setState(() => _fingeringPending = false);
    }
  }

  /// 「重置为自动指法」：删除本曲 handData 记录 → 清空手/指 → 重新跑 Viterbi → 存 auto。
  Future<void> _resetFingeringToAuto() async {
    try {
      final store = await HandDataStore.forApp();
      await store.deleteForSong(widget.song, widget.sourcePath);
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      for (final n in widget.song.notes) {
        n.hand = null;
        n.finger = null;
      }
      _handsVersion++;
    });
    _startFingeringOptimization();
  }

  TransportClock _createClock() {
    final engine = NativeAudioEngine.tryOpen();
    if (engine != null) {
      try {
        engine.setSong(widget.song);
        _engine = engine;
        return AudioClock(
            engine: engine, durationSeconds: widget.song.durationSeconds);
      } catch (_) {
        engine.shutdown();
      }
    }
    // 无原生 DLL / 音频设备不可用时回退到模拟时钟（仍可看瀑布流）
    return SimulatedClock(durationSeconds: widget.song.durationSeconds);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final settings = SettingsScope.of(context);
    final rate = settings.value.speedPercent / 100.0;
    if ((_clock.rate - rate).abs() > 1e-9) {
      _clock.setRate(rate);
    }
    if (!_sf2Initialized) {
      _sf2Initialized = true;
      _applyInitialSf2(settings.value);
    }
    if (settings.value.showFingering || settings.value.showHands3d) {
      _ensureFingersLoaded();
    }
    _autoDegrade = settings.value.appearance.autoDegrade;
    final imagePath = settings.value.appearance.imagePath;
    if (imagePath != _fillImagePath) {
      _fillImagePath = imagePath;
      unawaited(_loadFillImage(imagePath));
    }
  }

  /// 保险：若按播放时音色仍未恢复（启动加载失败等），自动按上次选的 SF2 再加载一次。
  void _retryRestoreSf2OnPlay() {
    final engine = _engine;
    if (engine == null || engine.hasFont || _sf2Retrying) return;
    final settings = SettingsScope.of(context);
    final path = settings.value.sf2Path;
    if (path.isEmpty) return;
    _sf2Retrying = true;
    unawaited(() async {
      try {
        final rc = await engine.loadSf2InBackground(path);
        if (rc > 0) {
          engine.selectPreset(settings.value.sf2Preset.clamp(0, rc - 1));
          if (mounted) setState(() {});
        }
      } catch (_) {
      } finally {
        _sf2Retrying = false;
      }
    }());
  }

  /// 启动时恢复音色：上次保存的 SF2；没有保存 → 使用内置钢琴音色。
  void _applyInitialSf2(AppSettings v) {
    final engine = _engine;
    if (engine == null) return;
    if (v.sf2Path.isEmpty) {
      // 默认音色 = 极小的合成占位音源（不加载任何 SF2 资源）
      try {
        engine.unloadSf2();
      } catch (_) {}
      setState(() {});
    } else {
      // 延后到当前帧结束后再启动后台 isolate：首帧构建期 spawn isolate 在部分 Android 机型上可能失败，
      // 导致启动时自定义 SF2 没被加载 → 落回刺耳的占位音源。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_loadInitialSf2(engine, v));
      });
    }
  }

  Future<void> _loadInitialSf2(NativeAudioEngine engine, AppSettings v) async {
    var rc = -1;
    try {
      rc = await engine.loadSf2InBackground(v.sf2Path);
    } catch (_) {}
    if (!mounted) return;
    if (rc <= 0) {
      // 兜底：后台 isolate 加载失败 → 在主 isolate 同步再试一次（Android 上偶发）
      try {
        rc = engine.loadSf2(v.sf2Path);
      } catch (_) {}
      if (!mounted) return;
    }
    if (rc > 0) {
      engine.selectPreset(v.sf2Preset.clamp(0, rc - 1));
      setState(() {});
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('SF2 音色加载失败：${v.sf2Path}')),
      );
    }
  }

  @override
  void dispose() {
    if (Platform.isAndroid) {
      SystemChrome.setPreferredOrientations(DeviceOrientation.values);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    _clock.removeListener(_onClockPlayState);
    _clock.removeListener(_onPracticeTick);
    if (Platform.isAndroid && _serviceRunning) {
      _serviceRunning = false;
      unawaited(AndroidFileChannel.stopPlaybackService());
    }
    _midiPollTimer?.cancel();
    _practiceSettleTimer?.cancel();
    _engine?.setMuted(false);
    unawaited(MidiInput.close());
    _doc.removeListener(_onDocChanged);
    SchedulerBinding.instance.removeTimingsCallback(_onFrameTimings);
    _fillImage?.dispose();
    _noteFx.dispose();
    _playingNotifier.dispose();
    _clock.dispose();
    super.dispose();
  }

  /// 帧耗时 EMA → 触发/解除特效降级（仅当 appearance.autoDegrade 开启）。
  void _onFrameTimings(List<FrameTiming> timings) {
    if (!mounted) return;
    for (final t in timings) {
      final ms = t.totalSpan.inMicroseconds / 1000.0;
      _frameEma = _frameEma == 0 ? ms : _frameEma * 0.9 + ms * 0.1;
    }
    if (!_autoDegrade) {
      if (_degraded) setState(() => _degraded = false);
      return;
    }
    final bad = _frameEma > 33.0; // 掉到 ~30fps 以下
    if (bad && !_degraded) {
      setState(() => _degraded = true);
    } else if (!bad && _degraded && _frameEma < 22.0) {
      setState(() => _degraded = false);
    }
  }

  Future<void> _loadFillImage(String path) async {
    if (path.isEmpty) {
      if (mounted) setState(() => _fillImage = null);
      return;
    }
    try {
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      if (!mounted || _fillImagePath != path) return;
      setState(() => _fillImage = frame.image);
    } catch (_) {
      if (mounted && _fillImagePath == path) {
        setState(() => _fillImage = null);
      }
    }
  }

  /// 文档变更：音频排程立即更新（保持当前位置）+ 触发重绘。
  void _onDocChanged() {
    if (!mounted) return;
    widget.song.invalidateVelocityRange();
    final engine = _engine;
    if (engine != null) {
      try {
        engine.updateSong(widget.song);
      } catch (_) {}
    }
    setState(() {
      _handsVersion++;
    });
  }

  void _undo() {
    if (_doc.history.canUndo) _doc.undo();
  }

  void _redo() {
    if (_doc.history.canRedo) _doc.redo();
  }

  int _snapTick(int tick, int grid) => (tick / grid).round() * grid;

  void _beginPan(DragStartDetails d) {
    _practiceSettleTimer?.cancel();
    _practiceSettling = false;
    _panning = true;
    _panStartX = d.localPosition.dx;
    _panStartScroll = _scrollKeys;
    _panStartY = d.localPosition.dy;
    _panStartSeconds = _clock.positionSeconds;
    _panSeeking = false;
    _panWasPlaying = false;
  }

  void _updatePan(DragUpdateDetails d, Size size) {
    if (_pinchActive) return;
    if (!_panning) return;
    final dx = d.localPosition.dx - _panStartX;
    final dy = d.localPosition.dy - _panStartY;
    // 上下拖动 → 快进 / 快退（编辑模式下不启用：那时拖动是挪音符/平移）。
    if (!_editMode && !_panSeeking && dy.abs() > dx.abs() && dy.abs() > 6) {
      _panSeeking = true;
      _panWasPlaying = _clock.isPlaying;
      if (_panWasPlaying) _clock.pause();
    }
    if (_panSeeking) {
      // 1:1 跟随鼠标：音符移动的像素 = 鼠标移动的像素（dy / pixelsPerSecond 秒）。
      final pps =
          math.max(1.0, SettingsScope.of(context).value.pixelsPerSecond);
      final target = _panStartSeconds + dy / pps;
      _clock.seek(target.clamp(0.0, widget.song.durationSeconds).toDouble());
      return;
    }
    if (dx.abs() < 1) return;
    const cfg = WaterfallConfig();
    final whiteCount = cfg.whiteKeyCount;
    final whiteW = size.width / whiteCount * _zoom;
    final maxScroll = math.max(0.0, whiteCount - whiteCount / _zoom);
    var newScroll = _panStartScroll - dx / whiteW;
    newScroll = newScroll.clamp(0.0, maxScroll);
    setState(() => _scrollKeys = newScroll);
  }

  void _endPan() {
    if (_panSeeking) {
      if (_practiceMode) {
        _practiceAfterSeek(); // 松手后先定住 0.5s 重新计算卡点，再继续下落
      } else if (_panWasPlaying) {
        _clock.play();
      }
    }
    _panning = false;
    _panSeeking = false;
    _panWasPlaying = false;
  }

  /// 拖动进度条开始：暂停（静音，避免 seek 噪声）；结束后恢复播放。
  void _onSeekDragStart() {
    _seekWasPlaying = _clock.isPlaying;
    if (_seekWasPlaying) _clock.pause();
  }

  void _onSeekDragEnd() {
    if (_practiceMode) {
      _practiceAfterSeek();
    } else if (_seekWasPlaying) {
      _clock.play();
    }
    _seekWasPlaying = false;
  }

  /// 鼠标滚轮：横向缩放（音高轴），以光标所在键为锚点。
  void _onScrollZoom(PointerScrollEvent e, Size size, WaterfallConfig config) {
    final factor = e.scrollDelta.dy < 0 ? 1.12 : 1 / 1.12;
    final oldZoom = _zoom;
    final newZoom = (oldZoom * factor).clamp(1.0, 8.0);
    if ((newZoom - oldZoom).abs() < 1e-9) return;
    // 白键单位坐标（scrollKeys 单位 = 白键宽度）。
    final oldWhiteW = size.width / config.whiteKeyCount * oldZoom;
    final unit = e.localPosition.dx / oldWhiteW + _scrollKeys;
    final newWhiteW = size.width / config.whiteKeyCount * newZoom;
    var newScroll = unit - e.localPosition.dx / newWhiteW;
    final maxScroll = config.whiteKeyCount - config.whiteKeyCount / newZoom;
    newScroll = newScroll.clamp(0.0, math.max(0.0, maxScroll));
    setState(() {
      _zoom = newZoom;
      _scrollKeys = newZoom <= 1.0001 ? 0.0 : newScroll;
    });
  }

  void _beginDrag(DragStartDetails d, Size size, WaterfallConfig config) {
    final note = hitTestNote(
        widget.song, config, size, _clock.positionSeconds, d.localPosition);
    if (note == null) {
      _dragNote = null;
      if (!Platform.isAndroid && _editMode) {
        // 桌面编辑模式：空白处按住拖动 → 框选（批量编辑）
        setState(() {
          _boxSelecting = true;
          _boxStart = d.localPosition;
          _boxNow = d.localPosition;
          _boxSize = size;
          _boxConfig = config;
        });
      } else {
        _beginPan(d);
      }
      return;
    }
    _dragNote = note;
    _selectedNote = note;
    _dragOrigTickOn = note.tickOn;
    _dragOrigTickOff = note.tickOff;
    _dragOrigKey = note.key;
    _dragStartX = d.localPosition.dx;
    _dragStartY = d.localPosition.dy;
    if (Platform.isAndroid) {
      // 安卓：上边缘拖拽改时值已取消（手指太难），时值改用双指竖直捏合。
      // 普通拖拽不移动音符（长按 → 悬浮拖动）。这里退化为平移/上下 seek。
      _dragResize = false;
      _dragNote = null;
      _beginPan(d);
      return;
    }
    // 桌面端：上边缘 25%（至少 8px）→ 改时值；其余 → 移动。
    final tempo = widget.song.tempoMap;
    final rect = const VerticalLayout().noteRect(
      note,
      tempo.tickToSeconds(note.tickOn),
      tempo.tickToSeconds(note.tickOff),
      _clock.positionSeconds,
      size,
      config,
    );
    _dragResize = rect != null &&
        d.localPosition.dy < rect.top + math.max(8.0, rect.height * 0.25);
  }

  void _updateDrag(DragUpdateDetails d, Size size, WaterfallConfig config) {
    if (_boxSelecting) {
      setState(() => _boxNow = d.localPosition);
      return;
    }
    if (_dragNote == null) {
      _updatePan(d, size);
      return;
    }
    _applyDragAt(d.localPosition, size, config);
  }

  /// 按局部坐标更新被拖动音符（pan 拖动 / 长按悬浮拖动 共用）。
  /// 桌面端：_dragResize 时改时值，否则移动。安卓端只移动（时值走双指捏合）。
  void _applyDragAt(Offset local, Size size, WaterfallConfig config) {
    final n = _dragNote;
    if (n == null) return;
    final tempo = widget.song.tempoMap;
    final grid = math.max(1, widget.song.ppq ~/ 4);
    final dx = local.dx - _dragStartX;
    final dy = local.dy - _dragStartY;
    if (_dragResize) {
      final newSec =
          tempo.tickToSeconds(_dragOrigTickOff) - dy / config.pixelsPerSecond;
      var off = _snapTick(tempo.secondsToTick(newSec), grid);
      if (off < n.tickOn + grid) off = n.tickOn + grid;
      n.tickOff = off;
    } else {
      final newSec =
          tempo.tickToSeconds(_dragOrigTickOn) - dy / config.pixelsPerSecond;
      var t = _snapTick(tempo.secondsToTick(newSec), grid);
      if (t < 0) t = 0;
      final keyW = size.width / config.keyCount;
      var k = _dragOrigKey + (dx / keyW).round();
      if (k < 0) k = 0;
      if (k > 127) k = 127;
      n.tickOn = t;
      n.tickOff = _dragOrigTickOff + (t - _dragOrigTickOn);
      n.key = k;
    }
    setState(() {});
  }

  void _endDrag() {
    if (_boxSelecting) {
      _finishBoxSelect();
      return;
    }
    final n = _dragNote;
    if (n == null) {
      _endPan();
      return;
    }
    final newOn = n.tickOn;
    final newOff = n.tickOff;
    final newKey = n.key;
    n.tickOn = _dragOrigTickOn;
    n.tickOff = _dragOrigTickOff;
    n.key = _dragOrigKey;
    if (_dragResize) {
      if (newOff != _dragOrigTickOff) {
        try {
          _doc.apply(ResizeNoteCommand(n, newOff));
        } on ArgumentError {
          // 非法目标（理论上已 clamp）→ 保持原样
        }
      }
    } else {
      final dTick = newOn - _dragOrigTickOn;
      final dKey = newKey - _dragOrigKey;
      if (dTick != 0 || dKey != 0) {
        try {
          _doc.apply(MoveNoteCommand(n, dTick, dKey));
        } on ArgumentError {
          // 非法目标（理论上已 clamp）→ 保持原样
        }
      }
    }
    _dragNote = null;
    _dragResize = false;
    setState(() {});
  }

  // ---------- 桌面编辑模式：框选批量编辑 ----------

  /// 结束框选：把矩形覆盖到的音符加入多选。
  void _finishBoxSelect() {
    final a = _boxStart;
    final b = _boxNow;
    final cfg = _boxConfig;
    final size = _boxSize;
    if (a == null || b == null || cfg == null || size.isEmpty) {
      setState(() => _boxSelecting = false);
      return;
    }
    final sel = Rect.fromPoints(a, b);
    final tempo = widget.song.tempoMap;
    final now = _clock.positionSeconds;
    final ids = <int>{};
    if (sel.width > 3 || sel.height > 3) {
      for (final n in widget.song.notes) {
        final r = const VerticalLayout().noteRect(
          n,
          tempo.tickToSeconds(n.tickOn),
          tempo.tickToSeconds(n.tickOff),
          now,
          size,
          cfg,
        );
        if (r != null && r.overlaps(sel)) ids.add(n.id);
      }
    }
    setState(() {
      _boxSelecting = false;
      _boxStart = null;
      _boxNow = null;
      _multiSelectedIds
        ..clear()
        ..addAll(ids);
      _selectedNote = null;
    });
  }

  List<Note> _multiSelectedNotes() =>
      widget.song.notes.where((n) => _multiSelectedIds.contains(n.id)).toList();

  void _batchAssignTrack(int track) {
    final notes = _multiSelectedNotes().where((n) => n.track != track).toList();
    if (notes.isEmpty) return;
    _doc.apply(CompositeCommand(
      <EditCommand>[for (final n in notes) AssignTrackCommand(n, track)],
      label: '批量切换轨道',
    ));
    setState(() {});
  }

  void _batchDelete() {
    final notes = _multiSelectedNotes();
    if (notes.isEmpty) return;
    _doc.apply(CompositeCommand(
      <EditCommand>[for (final n in notes) DeleteNoteCommand(widget.song, n)],
      label: '批量删除音符',
    ));
    setState(() {
      _multiSelectedIds.clear();
      _selectedNote = null;
    });
  }

  Future<bool> _exportEditedMidiDialog() async {
    final controller =
        TextEditingController(text: suggestedExportPath(widget.sourcePath));
    final path = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('导出编辑后的 MIDI'),
        content: SizedBox(
          width: 520,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('按当前编辑结果写出标准 MIDI（保留原 Tempo Map / 拍号 / 其它事件）。'),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                decoration: const InputDecoration(labelText: '保存路径'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: const Text('导出'),
          ),
        ],
      ),
    );
    if (path == null || path.isEmpty) return false;
    try {
      final bytes = exportEditedMidiBytes(widget.song);
      final f = File(path);
      await f.parent.create(recursive: true);
      await f.writeAsBytes(bytes);
      if (!mounted) return true;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('已导出：$path')));
      return true;
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出失败：$e')));
      }
      return false;
    }
  }

  void _popAfterClean() {
    _doc.markClean();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> _handleExitRequest() async {
    if (!_doc.dirty) {
      Navigator.of(context).pop();
      return;
    }
    final hasSource =
        widget.sourcePath != null && widget.sourcePath!.isNotEmpty;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('保存编辑结果？'),
        content: const Text('编辑尚未保存。原 MIDI 文件没有被修改。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('cancel'),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('discard'),
            child: const Text('丢弃'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('saveAs'),
            child: const Text('另存标准 MIDI'),
          ),
          if (hasSource)
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop('overwrite'),
              child: const Text('覆盖原文件'),
            ),
        ],
      ),
    );
    if (!mounted || choice == null || choice == 'cancel') return;
    if (choice == 'discard') {
      _popAfterClean();
      return;
    }
    if (choice == 'saveAs') {
      final ok = await _exportEditedMidiDialog();
      if (ok && mounted) _popAfterClean();
      return;
    }
    if (choice == 'overwrite') {
      final path = widget.sourcePath!;
      final confirm = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('覆盖原 MIDI？'),
          content: Text('将把编辑结果写回原文件：\n$path\n\n此操作不可撤销。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('覆盖'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
      try {
        await File(path).writeAsBytes(exportEditedMidiBytes(widget.song));
        if (!mounted) return;
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('已覆盖原 MIDI 文件')));
        _popAfterClean();
      } catch (e) {
        if (!mounted) return;
        // 覆盖失败（被占用 / 只读 / 权限不足）→ 提供另存兜底
        final fallback = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('无法覆盖原文件'),
            content: Text('原文件可能被其他程序占用、只读或没有写权限。\n\n$e\n\n要改为另存一份吗？'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('另存为…'),
              ),
            ],
          ),
        );
        if (fallback == true && mounted) {
          final ok = await _exportEditedMidiDialog();
          if (ok && mounted) _popAfterClean();
        }
      }
    }
  }

  String _fmt(double seconds) {
    final total = seconds.floor();
    final m = total ~/ 60;
    final s = total % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  void _onWaterfallTap(Offset p, Size size, WaterfallConfig config) {
    final note =
        hitTestNote(widget.song, config, size, _clock.positionSeconds, p);
    if (note != null) {
      unawaited(_showNoteAssignDialog(note));
    }
  }

  void _togglePlay() {
    if (_clock.isPlaying) {
      _clock.pause();
    } else {
      _clock.play();
    }
  }

  /// C：在播放头位置添加一个"初始音符"（C4、1 拍、1/16 吸附），并选中它。
  void _addInitialNote() {
    if (!_editMode) return;
    final song = widget.song;
    final grid = math.max(1, song.ppq ~/ 4);
    final tick =
        _snapTick(song.tempoMap.secondsToTick(_clock.positionSeconds), grid);
    var maxId = 0;
    for (final n in song.notes) {
      if (n.id > maxId) maxId = n.id;
    }
    final note = Note(
      id: maxId + 1,
      track: 0,
      channel: 0,
      key: 60,
      tickOn: tick,
      tickOff: tick + song.ppq,
      velocity: 100,
    );
    _doc.apply(AddNoteCommand(song, note));
    setState(() => _selectedNote = note);
  }

  /// Delete：删除当前选中的音符（可撤销）。
  void _deleteSelectedNote() {
    if (!_editMode) return;
    if (_multiSelectedIds.isNotEmpty) {
      _batchDelete();
      return;
    }
    final n = _selectedNote;
    if (n == null) return;
    _doc.apply(DeleteNoteCommand(widget.song, n));
    setState(() => _selectedNote = null);
  }

  void _onNoteLongPressStart(
      LongPressStartDetails d, Size size, WaterfallConfig config) {
    if (!_editMode) return;
    final note = hitTestNote(
        widget.song, config, size, _clock.positionSeconds, d.localPosition);
    if (note == null) return;
    _dragNote = note;
    _selectedNote = note;
    _dragOrigTickOn = note.tickOn;
    _dragOrigTickOff = note.tickOff;
    _dragOrigKey = note.key;
    _dragStartX = d.localPosition.dx;
    _dragStartY = d.localPosition.dy;
    _floatingDrag = true;
    setState(() {});
  }

  void _onNoteLongPressMove(
      LongPressMoveUpdateDetails d, Size size, WaterfallConfig config) {
    if (_dragNote == null) return;
    _applyDragAt(d.localPosition, size, config);
  }

  void _onNoteLongPressEnd(LongPressEndDetails d) {
    if (_dragNote == null) return;
    final key = _dragNote!.key;
    _endDrag();
    setState(() => _floatingDrag = false);
    // 放下时播放这个音符当前的声音，方便耳朵确认调整效果
    _engine?.previewNote(key);
  }

  /// 双击音符：在音符处"旋转弹出"环形菜单（轨道A / 轨道B / 删除）。
  Future<void> _onEditDoubleTap(Size size, WaterfallConfig config) async {
    if (!_editMode) return;
    final note = hitTestNote(
        widget.song, config, size, _clock.positionSeconds, _doubleTapPos);
    if (note == null) return;
    final box = _stageKey.currentContext?.findRenderObject() as RenderBox?;
    final global = box?.localToGlobal(_doubleTapPos) ?? _doubleTapPos;
    _selectedNote = note;
    setState(() {});
    final action = await showNoteActionMenu(context, center: global);
    if (action == null || !mounted) return;
    if (action == 'trackA' || action == 'trackB') {
      final track = action == 'trackA' ? 0 : 1;
      if (note.track == track) return;
      final from = _noteDisplayColor(note);
      _doc.apply(AssignTrackCommand(note, track));
      setState(() {
        _fxNoteId = note.id;
        _fxFromColor = from;
        _fxDelete = false;
      });
      _noteFx
        ..value = 0
        ..forward();
    } else if (action == 'delete') {
      setState(() {
        _fxNoteId = note.id;
        _fxFromColor = null;
        _fxDelete = true;
      });
      _noteFx.value = 0;
      await _noteFx.forward();
      if (!mounted) return;
      setState(() {
        _fxNoteId = null;
        _fxDelete = false;
      });
      _deleteSelectedNote();
    } else if (action == 'velocity') {
      await _editVelocityDialog(<Note>[note]);
    }
  }

  /// 编辑模式：输入 0–127 的绝对力度数值（不归一化）。
  Future<void> _editVelocityDialog(List<Note> notes) async {
    if (notes.isEmpty) return;
    final ctrl = TextEditingController(text: '${notes.first.velocity}');
    final value = await showDialog<int>(
      context: context,
      builder: (dialogContext) {
        String? error;
        return StatefulBuilder(builder: (dialogContext, setDialogState) {
          void submit() {
            final t = int.tryParse(ctrl.text.trim());
            if (t == null || t < 0 || t > 127) {
              setDialogState(() => error = '请输入 0–127 之间的整数');
              return;
            }
            Navigator.of(dialogContext).pop(t);
          }

          return AlertDialog(
            title:
                Text(notes.length == 1 ? '修改力度' : '修改 ${notes.length} 个音符的力度'),
            content: SizedBox(
              width: 340,
              child: TextField(
                key: const Key('velocityField'),
                controller: ctrl,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.digitsOnly,
                ],
                decoration: InputDecoration(
                  labelText: '力度（0–127）',
                  helperText: 'MIDI 力度绝对值：0 最轻，127 最响',
                  helperMaxLines: 2,
                  errorText: error,
                ),
                onSubmitted: (_) => submit(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                key: const Key('velocityConfirm'),
                onPressed: submit,
                child: const Text('确定'),
              ),
            ],
          );
        });
      },
    );
    ctrl.dispose();
    if (value == null || !mounted) return;
    if (notes.length == 1) {
      final n = notes.first;
      if (n.velocity == value) return;
      _doc.apply(SetVelocityCommand(n, value));
    } else {
      final cmds = <EditCommand>[
        for (final n in notes)
          if (n.velocity != value) SetVelocityCommand(n, value),
      ];
      if (cmds.isEmpty) return;
      _doc.apply(CompositeCommand(cmds, label: '批量修改力度'));
    }
    setState(() {});
  }

  Color _noteDisplayColor(Note n) {
    final appearance = SettingsScope.of(context).value.appearance;
    final c = appearance.colorFor(n);
    if (c != null) return Color(c);
    final scheme = Theme.of(context).colorScheme;
    final colors = <Color>[
      scheme.primary,
      scheme.tertiary,
      scheme.secondary,
      scheme.primary.withValues(alpha: 0.75),
      scheme.tertiary.withValues(alpha: 0.75),
      scheme.secondary.withValues(alpha: 0.75),
    ];
    return colors[n.track % colors.length];
  }

  // ---- 双指竖直捏合：选中音符时值加长/缩短 ----

  void _onPointerDown(PointerDownEvent e) {
    _activePointers[e.pointer] = e.localPosition;
    if (Platform.isAndroid &&
        _editMode &&
        _selectedNote != null &&
        _activePointers.length == 2 &&
        !_pinchActive) {
      final pts = _activePointers.values.toList();
      _pinchStartDist = (pts[0].dy - pts[1].dy).abs();
      if (_pinchStartDist < 12) _pinchStartDist = 12;
      _pinchNote = _selectedNote;
      _pinchOrigTickOn = _selectedNote!.tickOn;
      _pinchOrigTickOff = _selectedNote!.tickOff;
      _pinchActive = true;
      _dragNote = null;
      _dragResize = false;
      _floatingDrag = false;
      _panning = false;
      _panSeeking = false;
    }
  }

  void _onPointerMove(PointerMoveEvent e) {
    if (!_activePointers.containsKey(e.pointer)) return;
    _activePointers[e.pointer] = e.localPosition;
    if (!_pinchActive) return;
    final n = _pinchNote;
    if (n == null || _activePointers.length < 2) return;
    final pts = _activePointers.values.toList();
    final dist = (pts[0].dy - pts[1].dy).abs();
    final ratio = (dist / _pinchStartDist).clamp(0.2, 5.0);
    final grid = math.max(1, widget.song.ppq ~/ 4);
    final origDur = math.max(1, _pinchOrigTickOff - _pinchOrigTickOn);
    var newOff = _snapTick(_pinchOrigTickOn + (origDur * ratio).round(), grid);
    if (newOff < _pinchOrigTickOn + grid) newOff = _pinchOrigTickOn + grid;
    if (newOff != n.tickOff) setState(() => n.tickOff = newOff);
  }

  void _onPointerUp(PointerUpEvent e) => _endPointer(e.pointer);
  void _onPointerCancel(PointerCancelEvent e) => _endPointer(e.pointer);

  void _endPointer(int pointer) {
    _activePointers.remove(pointer);
    if (_pinchActive && _activePointers.length < 2) {
      _pinchActive = false;
      final n = _pinchNote;
      _pinchNote = null;
      if (n != null && n.tickOff != _pinchOrigTickOff) {
        final newOff = n.tickOff;
        n.tickOff = _pinchOrigTickOff;
        _doc.apply(ResizeNoteCommand(n, newOff));
        _engine?.previewNote(n.key);
      }
    }
  }

  void _openSettingsPage() {
    if (_clock.isPlaying) _clock.pause();
    final box =
        _settingsBtnKey.currentContext?.findRenderObject() as RenderBox?;
    final rect = (box != null && box.hasSize)
        ? box.localToGlobal(Offset.zero) & box.size
        : null;
    Navigator.of(context).push(rect == null
        ? sharedAxisRoute<void>(builder: (_) => const SettingsPage())
        : expandFromButtonRoute<void>(
            buttonRect: rect, builder: (_) => const SettingsPage()));
  }

  void _onEditTap(Offset p, Size size, WaterfallConfig config) {
    final note =
        hitTestNote(widget.song, config, size, _clock.positionSeconds, p);
    setState(() {
      _selectedNote = note;
      _multiSelectedIds.clear();
    });
    // 单击选中音符 → 播放该音符的声音
    if (note != null) _engine?.previewNote(note.key);
  }

  /// Q → 轨道 0，E → 轨道 1（编辑模式 + 已选音符）。
  void _assignTrack(int track) {
    if (!_editMode) return;
    final n = _selectedNote;
    if (n == null || n.track == track) return;
    _doc.apply(AssignTrackCommand(n, track));
    setState(() {});
  }

  /// 逐音符手/指分配弹窗（手 + 手指 1..5）。修改走 AssignHandFingerCommand 并保存 sidecar。
  Future<void> _showNoteAssignDialog(Note note) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void apply(Hand hand, int finger) {
              _doc.apply(AssignHandFingerCommand(note, hand, finger));
              setDialogState(() {});
              setState(() {});
              unawaited(_saveHandData('user'));
            }

            final hand = note.hand ?? Hand.right;
            final finger = note.finger ?? 1;
            return AlertDialog(
              title: Text('手 / 指分配 · ${_noteName(note.key)}'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('手'),
                  const SizedBox(height: 6),
                  SegmentedButton<Hand>(
                    segments: const <ButtonSegment<Hand>>[
                      ButtonSegment<Hand>(value: Hand.left, label: Text('左手')),
                      ButtonSegment<Hand>(value: Hand.right, label: Text('右手')),
                    ],
                    selected: <Hand>{hand},
                    onSelectionChanged: (s) => apply(s.first, finger),
                  ),
                  const SizedBox(height: 16),
                  const Text('手指（1 = 拇指 … 5 = 小指）'),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (var f = 1; f <= 5; f++)
                        ChoiceChip(
                          label: Text('$f'),
                          selected: finger == f,
                          onSelected: (_) => apply(hand, f),
                        ),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('完成'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  String _noteName(int key) {
    const names = <String>[
      'C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B', //
    ];
    return '${names[key % 12]}${key ~/ 12 - 1}';
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final v = settings.value;
    final config = WaterfallConfig(
      pixelsPerSecond: v.pixelsPerSecond,
      zoom: _zoom,
      scrollKeys: _scrollKeys,
    );
    final scheme = Theme.of(context).colorScheme;

    final scaffold = Scaffold(
      backgroundColor: scheme.surface,
      body: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildTopBar(context, settings),
                Divider(
                    height: 1,
                    color: scheme.outlineVariant.withValues(alpha: 0.5)),
                AnimatedSize(
                  duration: AppMotion.medium2,
                  alignment: Alignment.topCenter,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_editMode)
                        Container(
                          width: double.infinity,
                          color: scheme.tertiaryContainer,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 2),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  Platform.isAndroid
                                      ? '编辑模式：长按音符悬浮拖动 · 双击音符打开菜单（轨道A/B · 删除 · 力度）· 右上角 ＋ 添加音符 · 选中后双指上下扩/收滑动改时值'
                                      : '编辑模式：拖音符块移动 · 拖上边缘把手改时值 · 点选音符后 Q/E 分轨换色 · C 添加音符 · Delete 删除选中 · 顶部「力度」按钮改力度 · 网格吸附 1/16 拍（Ctrl+Z 撤销）',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                          color: scheme.onTertiaryContainer),
                                ),
                              ),
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 2,
                                children: [
                                  IconButton(
                                    key: const Key('undoButton'),
                                    tooltip: '撤销 (Ctrl+Z)',
                                    icon: const Icon(Icons.undo_rounded),
                                    onPressed:
                                        _doc.history.canUndo ? _undo : null,
                                  ),
                                  IconButton(
                                    key: const Key('redoButton'),
                                    tooltip: '重做 (Ctrl+Shift+Z)',
                                    icon: const Icon(Icons.redo_rounded),
                                    onPressed:
                                        _doc.history.canRedo ? _redo : null,
                                  ),
                                  const SizedBox(width: 4),
                                  FilledButton.tonal(
                                    key: const Key('editVelocityButton'),
                                    onPressed: _selectedNote == null
                                        ? null
                                        : () => _editVelocityDialog(
                                            <Note>[_selectedNote!]),
                                    child: Text(_selectedNote == null
                                        ? '力度…'
                                        : '力度：${_selectedNote!.velocity}'),
                                  ),
                                  const SizedBox(width: 4),
                                  FilledButton.tonal(
                                    key: const Key('exitEditButton'),
                                    onPressed: () => setState(() {
                                      _editMode = false;
                                      _selectedNote = null;
                                      _multiSelectedIds.clear();
                                    }),
                                    child: const Text('退出编辑'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      if (_noteAdjustMode)
                        Container(
                          width: double.infinity,
                          color: scheme.secondaryContainer,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 6),
                          child: Text(
                            '指法调整模式：点击音符块 → 选择手 / 手指',
                            style: Theme.of(context)
                                .textTheme
                                .bodySmall
                                ?.copyWith(color: scheme.onSecondaryContainer),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final viewSize =
                    Size(constraints.maxWidth, constraints.maxHeight);
                return Listener(
                  onPointerDown: _onPointerDown,
                  onPointerMove: _onPointerMove,
                  onPointerUp: _onPointerUp,
                  onPointerCancel: _onPointerCancel,
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent) {
                      _onScrollZoom(event, viewSize, config);
                    }
                  },
                  child: GestureDetector(
                    key: _stageKey,
                    behavior: HitTestBehavior.opaque,
                    onTapUp: _noteAdjustMode
                        ? (d) =>
                            _onWaterfallTap(d.localPosition, viewSize, config)
                        : (_editMode
                            ? (d) =>
                                _onEditTap(d.localPosition, viewSize, config)
                            : null),
                    onDoubleTapDown: _editMode
                        ? (d) => _doubleTapPos = d.localPosition
                        : null,
                    onDoubleTap: _editMode
                        ? () => _onEditDoubleTap(viewSize, config)
                        : ((_noteAdjustMode || _practiceMode)
                            ? null
                            : _togglePlay),
                    onLongPressStart: _editMode
                        ? (d) => _onNoteLongPressStart(d, viewSize, config)
                        : null,
                    onLongPressMoveUpdate: _editMode
                        ? (d) => _onNoteLongPressMove(d, viewSize, config)
                        : null,
                    onLongPressEnd:
                        _editMode ? (d) => _onNoteLongPressEnd(d) : null,
                    onPanStart: _editMode
                        ? (d) => _beginDrag(d, viewSize, config)
                        : (d) => _beginPan(d),
                    onPanUpdate: _editMode
                        ? (d) => _updateDrag(d, viewSize, config)
                        : (d) => _updatePan(d, viewSize),
                    onPanEnd: _editMode ? (_) => _endDrag() : (_) => _endPan(),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (v.playerBackdrop.enabled)
                          BackdropView(config: v.playerBackdrop),
                        RepaintBoundary(
                          child: CustomPaint(
                            painter: WaterfallPainter(
                              song: widget.song,
                              config: config,
                              repaint: _clock,
                              positionProvider: () => _clock.positionSeconds,
                              showFingering: v.showFingering,
                              velocityMode: v.velocityMode,
                              inputPressedKeys: _midiPressedKeys,
                              practiceHintKeys:
                                  _practiceMode && _practiceAwaiting
                                      ? _practiceGateExpected.values.toSet()
                                      : null,
                              fingerBadgeColor: scheme.primary,
                              fingerTextColor: scheme.onPrimary,
                              selectedNoteId:
                                  _editMode ? _selectedNote?.id : null,
                              multiSelectedIds:
                                  _editMode ? _multiSelectedIds : null,
                              liftedNoteId:
                                  _floatingDrag ? _dragNote?.id : null,
                              fxNoteId: _fxNoteId,
                              fxFromColor: _fxFromColor,
                              fxProgress: _noteFx.value,
                              fxDelete: _fxDelete,
                              editMode: _editMode,
                              showResizeHandle:
                                  _editMode && !Platform.isAndroid,
                              appearance: v.appearance,
                              fillImage: _fillImage,
                              degraded: _degraded,
                              backgroundColor: v.playerBackdrop.enabled
                                  ? const Color(0x00000000)
                                  : scheme.surfaceContainerLow,
                              gridColor:
                                  scheme.onSurface.withValues(alpha: 0.08),
                              barColor:
                                  scheme.onSurface.withValues(alpha: 0.18),
                              hitLineColor:
                                  scheme.outline.withValues(alpha: 0.8),
                              defaultNoteColors: <Color>[
                                scheme.primary,
                                scheme.tertiary,
                                scheme.secondary,
                                scheme.primary.withValues(alpha: 0.75),
                                scheme.tertiary.withValues(alpha: 0.75),
                                scheme.secondary.withValues(alpha: 0.75),
                              ],
                            ),
                            child: const SizedBox.expand(),
                          ),
                        ),
                        if (v.showHands3d)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: Hands3dOverlay(
                                song: widget.song,
                                songVersion: _handsVersion,
                                clock: _clock,
                                positionProvider: () => _clock.positionSeconds,
                                config: config,
                                stageSize: viewSize,
                                style: Hand3dStyle.fromCode(v.hand3dStyle),
                                opacity: v.hand3dOpacity,
                                showLeft: v.hand3dShowLeft,
                                showRight: v.hand3dShowRight,
                                leftColor: scheme.tertiary,
                                rightColor: scheme.primary,
                                diagMode: kHand3dHoloDiagMode,
                                diagStrength: kHand3dHoloDiagStrength,
                                diagWidth: kHand3dHoloDiagWidth,
                                diagDensity: v.hand3dDiagDensity,
                              ),
                            ),
                          ),
                        if (Platform.isAndroid && _editMode)
                          Positioned(
                            right: 16,
                            top: 12,
                            child: FloatingActionButton.small(
                              key: const Key('addNoteFab'),
                              tooltip: '添加音符',
                              onPressed: _addInitialNote,
                              child: const Icon(Icons.add_rounded),
                            ),
                          ),
                        if (_practiceMode)
                          Positioned(
                            top: 8,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Material(
                                elevation: 4,
                                borderRadius: BorderRadius.circular(24),
                                color: scheme.surfaceContainerHigh,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 8),
                                  child: Text(_practiceAwaiting
                                      ? '练习 · $_practiceHandLabel · 请弹：${_practiceExpectedNames()}'
                                      : (_practiceSettling
                                          ? '练习 · $_practiceHandLabel · …'
                                          : '练习 · $_practiceHandLabel')),
                                ),
                              ),
                            ),
                          ),
                        if (widget.song.pedals.isNotEmpty && !_editMode)
                          Positioned(
                            top: 8,
                            right: 8,
                            child: PedalIndicator(
                              song: widget.song,
                              clock: _clock,
                            ),
                          ),
                        if (_boxSelecting &&
                            _boxStart != null &&
                            _boxNow != null)
                          Positioned.fromRect(
                            rect: Rect.fromPoints(_boxStart!, _boxNow!),
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.18),
                                  border: Border.all(
                                      color: scheme.primary, width: 1.5),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                          ),
                        if (!Platform.isAndroid &&
                            _editMode &&
                            _multiSelectedIds.isNotEmpty)
                          Positioned(
                            top: 8,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Material(
                                elevation: 4,
                                borderRadius: BorderRadius.circular(24),
                                color: scheme.surfaceContainerHigh,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 2),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text('已选 ${_multiSelectedIds.length} 个',
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelLarge),
                                      TextButton(
                                        key: const Key('batchTrackA'),
                                        onPressed: () => _batchAssignTrack(0),
                                        child: const Text('轨道A'),
                                      ),
                                      TextButton(
                                        key: const Key('batchTrackB'),
                                        onPressed: () => _batchAssignTrack(1),
                                        child: const Text('轨道B'),
                                      ),
                                      TextButton(
                                        key: const Key('batchVelocity'),
                                        onPressed: () => _editVelocityDialog(
                                            _multiSelectedNotes()),
                                        child: const Text('力度…'),
                                      ),
                                      TextButton(
                                        key: const Key('batchDelete'),
                                        onPressed: _batchDelete,
                                        child: const Text('删除'),
                                      ),
                                      TextButton(
                                        key: const Key('batchCancel'),
                                        onPressed: () => setState(
                                            () => _multiSelectedIds.clear()),
                                        child: const Text('取消'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );

    return PopScope(
      canPop: !_doc.dirty,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _handleExitRequest();
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
          const SingleActivator(LogicalKeyboardKey.keyZ,
              control: true, shift: true): _redo,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redo,
          const SingleActivator(LogicalKeyboardKey.keyQ): () => _assignTrack(0),
          const SingleActivator(LogicalKeyboardKey.keyE): () => _assignTrack(1),
          const SingleActivator(LogicalKeyboardKey.keyC): _addInitialNote,
          const SingleActivator(LogicalKeyboardKey.delete): _deleteSelectedNote,
          const SingleActivator(LogicalKeyboardKey.space): _togglePlay,
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.of(context).maybePop(),
        },
        child: Focus(autofocus: true, child: scaffold),
      ),
    );
  }

  /// 顶部控制区（全部控件在最上方；下面整块留给瀑布流）。
  // ---------------- 电钢琴 MIDI 输入 / 录制 ----------------

  // ---------------- 练习模式（电钢琴等待输入） ----------------

  bool _practiceGateFor(Note n) {
    if (_practiceHand == 1) return n.track == 0; // 左手 = 轨道A
    if (_practiceHand == 2) return n.track == 1; // 右手 = 轨道B
    return true;
  }

  String get _practiceHandLabel =>
      _practiceHand == 1 ? '左手' : (_practiceHand == 2 ? '右手' : '双手');

  String _practiceExpectedNames() {
    final keys = _practiceGateExpected.values.toSet().toList()..sort();
    return keys.map(_noteName).join(' / ');
  }

  Future<void> _togglePracticeDialog() async {
    if (_practiceMode) {
      _stopPractice();
      return;
    }
    if (_midiDeviceName == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('请先连接电钢琴（⋮ → 连接电钢琴…）')));
      return;
    }
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('练习模式：练哪只手？'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(0),
            child: const Text('双手'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(1),
            child: const Text('左手（轨道A）'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(2),
            child: const Text('右手（轨道B）'),
          ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    _startPractice(choice);
  }

  void _startPractice(int hand) {
    _practiceSettleTimer?.cancel();
    _practiceSettleTimer = null;
    if (_clock.isPlaying) _clock.pause();
    setState(() {
      _practiceMode = true;
      _practiceSettling = false;
      _practiceHand = hand;
      _practiceAwaiting = false;
      _practiceGateExpected.clear();
      _practiceGateMatchedIds.clear();
      _practiceLastKeyMs.clear();
    });
    _rebuildPracticeGates();
    if (_practiceGateIdx >= _practiceGateTicks.length) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前位置之后没有可练习的音符了')));
      return;
    }
    _engine?.setMuted(true);
    _clock.play();
  }

  void _stopPractice() {
    _practiceSettleTimer?.cancel();
    _practiceSettleTimer = null;
    setState(() {
      _practiceMode = false;
      _practiceAwaiting = false;
      _practiceSettling = false;
      _practiceGateExpected.clear();
      _practiceGateMatchedIds.clear();
      _practiceGateTicks = <int>[];
      _practiceGateIdx = 0;
      _practiceLastKeyMs.clear();
    });
    _engine?.setMuted(false);
    // 退出练习后如果还在播放，恢复此前台服务状态
    _onClockPlayState();
  }

  void _rebuildPracticeGates() {
    final ticks = <int>{};
    for (final n in widget.song.notes) {
      if (!_practiceGateFor(n)) continue;
      ticks.add(n.tickOn);
    }
    final sorted = ticks.toList()..sort();
    final tempo = widget.song.tempoMap;
    // 30ms 内的音符合并成同一个卡点（和弦），取组内最早 tick 作为卡点时刻
    final gates = groupPracticeGateTicks(sorted, tempo.tickToSeconds);
    _practiceGateTicks = gates;
    final nowTick = tempo.secondsToTick(_clock.positionSeconds);
    var i = gates.indexWhere((t) => t >= nowTick - 1);
    if (i < 0) i = gates.length;
    _practiceGateIdx = i;
  }

  /// 拖拽/seek 松手后：定住 500ms 重新计算当前位置的卡点，然后再继续下落。
  /// （这半秒用户只会觉得是在等他可能的下一次拖动。）
  void _practiceAfterSeek() {
    _practiceSettleTimer?.cancel();
    setState(() {
      _practiceSettling = true;
      _practiceAwaiting = false;
      _practiceGateExpected.clear();
    });
    _practiceSettleTimer = Timer(const Duration(milliseconds: 500), () {
      _practiceSettleTimer = null;
      if (!mounted || !_practiceMode) return;
      setState(() => _practiceSettling = false);
      _rebuildPracticeGates();
      _clock.play();
    });
  }

  /// 每帧（时钟通知）检查：下一个"该练的"音符是否已经落到命中线 → 停住等按键。
  void _onPracticeTick() {
    if (!_practiceMode || _practiceAwaiting || _practiceSettling) return;
    if (!_clock.isPlaying) return;
    if (_practiceGateIdx >= _practiceGateTicks.length) return;
    final tempo = widget.song.tempoMap;
    final gateTick = _practiceGateTicks[_practiceGateIdx];
    final gateSec = tempo.tickToSeconds(gateTick);
    if (_clock.positionSeconds < gateSec - 0.015) return;
    _clock.pause();
    _clock.seek(gateSec);
    final expected = <int, int>{};
    for (final n in widget.song.notes) {
      // 30ms 容差：与卡点起始音相差 <=30ms 的音都归入同一个和弦
      if (_practiceGateFor(n) &&
          practiceTickInGate(n.tickOn, gateTick, tempo.tickToSeconds)) {
        expected[n.id] = n.key;
      }
    }
    // 输入侧 30ms 容差：卡点触发前 30ms 内已按下的键也算已经弹对
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final matched = <int>{};
    expected.forEach((id, key) {
      final at = _practiceLastKeyMs[key];
      if (at != null && nowMs - at <= kPracticeToleranceMs) matched.add(id);
    });
    setState(() {
      _practiceGateExpected
        ..clear()
        ..addAll(expected);
      _practiceGateMatchedIds
        ..clear()
        ..addAll(matched);
      _practiceAwaiting = true;
    });
    if (matched.length == expected.length) _practiceGateComplete();
  }

  void _practiceOnKey(int key) {
    // 和弦要一起按：expected 整组保留（提示高亮不灭），只把按对的加入 matched。
    final ids = <int>[];
    _practiceGateExpected.forEach((id, k) {
      if (k == key && !_practiceGateMatchedIds.contains(id)) ids.add(id);
    });
    if (ids.isEmpty) return;
    setState(() {
      _practiceGateMatchedIds.addAll(ids);
    });
    if (_practiceGateMatchedIds.length == _practiceGateExpected.length) {
      _practiceGateComplete();
    }
  }

  void _practiceGateComplete() {
    setState(() {
      _practiceAwaiting = false;
      _practiceGateExpected.clear();
      _practiceGateMatchedIds.clear();
      _practiceGateIdx++;
      _practiceLastKeyMs.clear();
    });
    if (_practiceMode && !_clock.isPlaying) _clock.play();
  }

  // ---------------- ⋮ 菜单（分类 + 二级菜单） ----------------

  String _velocityModeLabel(int mode) =>
      mode == 1 ? '亮度' : (mode == 2 ? '数字' : '已关闭');

  String get _pianoMenuSubtitle {
    if (_practiceMode) return '练习中 · $_practiceHandLabel';
    if (_midiDeviceName != null) return '已连接 · $_midiDeviceName';
    return '未连接';
  }

  Widget _menuCategory(String title, String subtitle, IconData icon) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 20, color: scheme.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title),
              Text(subtitle,
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
        Icon(Icons.chevron_right_rounded,
            size: 20, color: scheme.onSurfaceVariant),
      ],
    );
  }

  String _fingeringMenuSubtitle(AppSettings v) {
    final parts = <String>[];
    if (v.showHands3d) parts.add('3D双手');
    if (v.showFingering) parts.add('数字指法');
    return parts.isEmpty ? '已关闭' : parts.join(' · ');
  }

  Future<void> _showCatFingering() async {
    final settings = SettingsScope.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: settings,
        builder: (ctx, _) {
          final v = settings.value;
          final style = Hand3dStyle.fromCode(v.hand3dStyle);
          return AlertDialog(
            title: const Text('指法与双手'),
            contentPadding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            content: SizedBox(
              width: 380,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    FingeringHubGroup(
                      key: const Key('fingeringHubHands3d'),
                      title: '3D 虚拟双手',
                      subtitle: v.showHands3d ? '已开启 · ${style.label}' : '已关闭',
                      icon: Icons.back_hand_rounded,
                      initiallyExpanded: v.showHands3d,
                      children: [
                        SwitchListTile(
                          key: const Key('fingeringHubHands3dSwitch'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('开启 3D 虚拟双手'),
                          subtitle: const Text('仅在播放/练习模式显示'),
                          value: v.showHands3d,
                          onChanged: (x) async {
                            await settings.update(v.copyWith(showHands3d: x));
                            if (x) _ensureFingersLoaded();
                          },
                        ),
                        if (v.showHands3d)
                          ListTile(
                            key: const Key('fingeringHubHands3dAppearance'),
                            contentPadding: EdgeInsets.zero,
                            title: const Text('外观与显示…'),
                            subtitle: Text(
                                '${style.label} · 不透明度 ${(v.hand3dOpacity * 100).round()}%'),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () {
                              Navigator.of(ctx).pop();
                              unawaited(_showHand3dAppearanceDialog());
                            },
                          ),
                      ],
                    ),
                    FingeringHubGroup(
                      key: const Key('fingeringHubNumbers'),
                      title: '数字指法',
                      subtitle: v.showFingering ? '已开启' : '已关闭',
                      icon: Icons.pan_tool_alt_rounded,
                      initiallyExpanded: v.showFingering || _noteAdjustMode,
                      children: [
                        SwitchListTile(
                          key: const Key('fingeringHubNumbersSwitch'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('显示手指序号'),
                          value: v.showFingering,
                          onChanged: (x) =>
                              settings.update(v.copyWith(showFingering: x)),
                        ),
                        ListTile(
                          key: const Key('fingeringHubAdjust'),
                          contentPadding: EdgeInsets.zero,
                          title: Text(_noteAdjustMode ? '退出指法调整' : '指法调整…'),
                          subtitle: const Text('点击音符块，逐音选择手 / 手指'),
                          trailing: const Icon(Icons.chevron_right_rounded),
                          onTap: () {
                            Navigator.of(ctx).pop();
                            setState(() {
                              _noteAdjustMode = !_noteAdjustMode;
                              if (_noteAdjustMode) _clock.pause();
                            });
                            if (_noteAdjustMode) _ensureFingersLoaded();
                          },
                        ),
                        ListTile(
                          key: const Key('fingeringHubResetAuto'),
                          contentPadding: EdgeInsets.zero,
                          title: const Text('重置为自动指法'),
                          subtitle: const Text('删除本曲已存指法，重新运行 Viterbi'),
                          trailing: const Icon(Icons.restart_alt_rounded),
                          onTap: () {
                            Navigator.of(ctx).pop();
                            unawaited(_resetFingeringToAuto());
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('完成'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showHand3dAppearanceDialog() async {
    final settings = SettingsScope.of(context);
    await showDialog<void>(
      context: context,
      builder: (ctx) => ListenableBuilder(
        listenable: settings,
        builder: (ctx, _) {
          final v = settings.value;
          return AlertDialog(
            title: const Text('3D 虚拟双手外观'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SegmentedButton<int>(
                    segments: [
                      for (final s in Hand3dStyle.values)
                        ButtonSegment<int>(value: s.code, label: Text(s.label)),
                    ],
                    selected: <int>{v.hand3dStyle.clamp(0, 1)},
                    onSelectionChanged: (sel) =>
                        settings.update(v.copyWith(hand3dStyle: sel.first)),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      const Text('不透明度'),
                      Expanded(
                        child: Slider(
                          value: v.hand3dOpacity.clamp(0.20, 1.0),
                          min: 0.20,
                          max: 1.0,
                          divisions: 16,
                          label: '${(v.hand3dOpacity * 100).round()}%',
                          onChanged: (x) =>
                              settings.update(v.copyWith(hand3dOpacity: x)),
                        ),
                      ),
                      SizedBox(
                        width: 40,
                        child: Text(
                          '${(v.hand3dOpacity * 100).round()}%',
                          textAlign: TextAlign.end,
                        ),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('显示左手'),
                    value: v.hand3dShowLeft,
                    onChanged: (x) =>
                        settings.update(v.copyWith(hand3dShowLeft: x)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('显示右手'),
                    value: v.hand3dShowRight,
                    onChanged: (x) =>
                        settings.update(v.copyWith(hand3dShowRight: x)),
                  ),
                  if (v.hand3dStyle == 1)
                    Hand3dHoloControls(settings: settings),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('完成'),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _showCatVelocity() async {
    final settings = SettingsScope.of(context);
    final cur = settings.value.velocityMode;
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('力度显示'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(0),
            child: Text(cur == 0 ? '关闭（当前）' : '关闭'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(1),
            child: Text(cur == 1 ? '亮度（当前）' : '亮度'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop(2),
            child: Text(cur == 2 ? '数字（当前）' : '数字'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    settings.update(settings.value.copyWith(velocityMode: choice));
  }

  Future<void> _showCatPiano() async {
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('电钢琴'),
        children: [
          if (_midiDeviceName != null)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop('disconnect'),
              child: Text('断开：$_midiDeviceName'),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('connect'),
            child: Text(_midiDeviceName == null ? '连接电钢琴…' : '更换电钢琴…'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('practice'),
            child: Text(_practiceMode ? '退出练习模式' : '练习模式（双手 / 左手 / 右手）…'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'disconnect') {
      await _disconnectMidi();
    } else if (action == 'connect') {
      await _showMidiConnectDialog();
    } else if (action == 'practice') {
      await _togglePracticeDialog();
    }
  }

  Future<void> _showCatEdit() async {
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('编辑'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('edit'),
            child: Text(_editMode ? '退出编辑模式' : '进入编辑模式'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(ctx).pop('export'),
            child: const Text('导出编辑后的 MIDI…'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'edit') {
      setState(() {
        _editMode = !_editMode;
        if (_editMode) {
          _clock.pause();
        } else {
          _selectedNote = null;
          _multiSelectedIds.clear();
        }
      });
    } else if (action == 'export') {
      unawaited(_exportEditedMidiDialog());
    }
  }

  Future<void> _showMidiConnectDialog() async {
    if (!MidiInput.supported) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前平台不支持 MIDI 输入')));
      return;
    }
    List<MidiInputDevice> devices = const <MidiInputDevice>[];
    try {
      devices = await MidiInput.listDevices();
    } catch (_) {}
    if (!mounted) return;
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('电钢琴（MIDI 输入）'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_midiDeviceName != null)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.piano_rounded),
                  title: Text('已连接：$_midiDeviceName'),
                  trailing: TextButton(
                    onPressed: () => Navigator.of(ctx).pop('disconnect'),
                    child: const Text('断开'),
                  ),
                ),
              if (devices.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                      '没有找到 MIDI 输入设备。\n请用 USB 线连接电钢琴，并确认电钢琴的 MIDI/USB 输出已开启。'),
                ),
              if (devices.isNotEmpty && Platform.isAndroid)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text('首次连接会弹出「允许访问 USB 设备」的授权窗，请点允许。'),
                ),
              if (devices.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final d in devices)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(d.name),
                          subtitle: Text('#${d.id}'),
                          onTap: () => Navigator.of(ctx).pop('open:${d.id}'),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (action == null || !mounted) return;
    if (action == 'disconnect') {
      await _disconnectMidi();
      return;
    }
    if (action.startsWith('open:')) {
      final id = int.tryParse(action.substring(5));
      if (id == null) return;
      final ok = await MidiInput.open(id);
      if (!mounted) return;
      if (ok) {
        String name = 'MIDI 设备';
        for (final d in devices) {
          if (d.id == id) name = d.name;
        }
        setState(() => _midiDeviceName = name);
        _startMidiPolling();
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('已连接：$name')));
      } else {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('连接 MIDI 设备失败')));
      }
    }
  }

  void _startMidiPolling() {
    _midiPollTimer?.cancel();
    _midiPollTimer = Timer.periodic(
        const Duration(milliseconds: 15), (_) => unawaited(_pollMidi()));
  }

  Future<void> _pollMidi() async {
    if (_midiPollBusy) return;
    _midiPollBusy = true;
    try {
      final events = await MidiInput.poll();
      if (events.isEmpty || !mounted) return;
      _handleMidiEvents(events);
    } finally {
      _midiPollBusy = false;
    }
  }

  void _handleMidiEvents(List<MidiInputEvent> events) {
    var changed = false;
    for (final e in events) {
      if (e.type == 1) {
        // 电钢的 MIDI 只用于练习判定 / 录制 —— 绝不让软件代替电钢发声
        _midiPressedKeys.add(e.key);
        changed = true;
        if (_practiceMode) {
          _practiceLastKeyMs[e.key] = DateTime.now().millisecondsSinceEpoch;
        }
        if (_practiceMode && _practiceAwaiting) _practiceOnKey(e.key);
      } else if (e.type == 0) {
        _midiPressedKeys.remove(e.key);
        changed = true;
      }
    }
    if (changed && mounted) setState(() {});
  }

  Future<void> _disconnectMidi() async {
    _midiPollTimer?.cancel();
    _midiPollTimer = null;
    await MidiInput.close();
    if (!mounted) return;
    setState(() {
      _midiDeviceName = null;
      _midiPressedKeys.clear();
    });
  }

  Widget _buildTopBar(BuildContext context, SettingsController settings) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final song = widget.song;
    final dur = math.max(song.durationSeconds, 0.001);
    final percent = settings.value.speedPercent;
    final numStyle =
        textTheme.bodyMedium!.copyWith(fontFeatures: kTabularFigures);

    final exitBtn = IconButton(
      key: const Key('exitButton'),
      tooltip: '退出播放（返回）',
      icon: const Icon(Icons.arrow_back_rounded),
      onPressed: () => Navigator.of(context).maybePop(),
    );
    // 播放按钮只跟播放状态变（不是每帧重建）
    final playBtn = ValueListenableBuilder<bool>(
      valueListenable: _playingNotifier,
      builder: (context, playing, _) => _PlayMorphButton(
        playing: playing,
        onPressed: () => _clock.isPlaying ? _clock.pause() : _clock.play(),
      ),
    );
    final stopBtn = IconButton(
      key: const Key('stopButton'),
      tooltip: '停止',
      icon: const Icon(Icons.stop_rounded),
      onPressed: () {
        _clock.pause();
        _clock.seek(0);
      },
    );
    // —— 下面 4 块是每帧随播放位置变化的：各自小范围 AnimatedBuilder，
    //    顶栏其余按钮 / 滑杆 / 菜单不再每帧重建（手机端掉帧的主因之一）。
    final timeText = AnimatedBuilder(
      animation: _clock,
      builder: (context, _) => Text(
        '${_fmt(_clock.positionSeconds)} / ${_fmt(dur)}',
        style: numStyle,
      ),
    );
    final wavy = AnimatedBuilder(
      animation: _clock,
      builder: (context, _) {
        final pos = _clock.positionSeconds;
        return WavyProgressBar(
          key: const Key('seekSlider'),
          progress: (pos / dur).clamp(0.0, 1.0),
          phase: pos * 5.0,
          bubbleText: _fmt(pos),
          onSeek: (f) => _clock.seek(f * dur),
          onSeekStart: _onSeekDragStart,
          onSeekEnd: _onSeekDragEnd,
        );
      },
    );
    final slider = Slider(
      key: const Key('percentSlider'),
      value: percent.clamp(25.0, 200.0).toDouble(),
      min: 25,
      max: 200,
      divisions: 35,
      label: '${percent.round()}%',
      onChanged: (x) {
        settings.update(
          settings.value.copyWith(
            speedPercent: (x / 5).roundToDouble() * 5,
          ),
        );
      },
    );
    final bpmBlock = AnimatedBuilder(
      animation: _clock,
      builder: (context, _) {
        final tick = song.tempoMap.secondsToTick(_clock.positionSeconds);
        final baseBpm = song.tempoMap.bpmAtTick(tick);
        final effBpm = baseBpm * percent / 100.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${percent.round()}%',
              style: textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFeatures: kTabularFigures,
              ),
            ),
            Text(
              '♩=${effBpm.round()}',
              style: textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
                fontFeatures: kTabularFigures,
              ),
            ),
          ],
        );
      },
    );
    final sfBtn = IconButton(
      key: const Key('soundFontButton'),
      tooltip: '音色（SF2）',
      icon: const Icon(Icons.library_music_rounded),
      onPressed: () {
        if (_clock.isPlaying) _clock.pause(); // 进音色选择先暂停
        showSoundFontSheet(context, engine: _engine, settings: settings);
      },
    );
    final settingsBtn = KeyedSubtree(
      key: _settingsBtnKey,
      child: IconButton(
        key: const Key('settingsButton'),
        tooltip: '设置',
        icon: const Icon(Icons.tune_rounded),
        onPressed: _openSettingsPage,
      ),
    );
    final moreBtn = PopupMenuButton<String>(
      key: const Key('moreMenuButton'),
      tooltip: '更多',
      icon: const Icon(Icons.more_vert_rounded),
      onSelected: (value) {
        if (value == 'cat_fingering') {
          unawaited(_showCatFingering());
        } else if (value == 'cat_velocity') {
          unawaited(_showCatVelocity());
        } else if (value == 'cat_piano') {
          unawaited(_showCatPiano());
        } else if (value == 'cat_edit') {
          unawaited(_showCatEdit());
        }
      },
      itemBuilder: (context) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'cat_fingering',
          height: 56,
          child: _menuCategory('指法与双手', _fingeringMenuSubtitle(settings.value),
              Icons.pan_tool_alt_rounded),
        ),
        PopupMenuItem<String>(
          value: 'cat_velocity',
          height: 56,
          child: _menuCategory(
              '力度显示',
              _velocityModeLabel(settings.value.velocityMode),
              Icons.opacity_rounded),
        ),
        PopupMenuItem<String>(
          value: 'cat_piano',
          height: 56,
          child: _menuCategory('电钢琴', _pianoMenuSubtitle, Icons.piano_rounded),
        ),
        PopupMenuItem<String>(
          value: 'cat_edit',
          height: 56,
          child: _menuCategory(
              '编辑', _editMode ? '编辑模式' : '普通', Icons.edit_rounded),
        ),
      ],
    );
    final pending = _fingeringPending
        ? const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : null;

    return LayoutBuilder(builder: (context, constraints) {
      // 宽屏（桌面）：单行；窄屏（手机）：三行自适应。
      if (constraints.maxWidth >= 700) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 12, 4),
          child: Row(
            children: [
              exitBtn,
              const SizedBox(width: 2),
              playBtn,
              stopBtn,
              const SizedBox(width: 4),
              timeText,
              if (pending != null) ...[
                const SizedBox(width: 8),
                pending,
              ],
              const SizedBox(width: 8),
              Expanded(child: wavy),
              const SizedBox(width: 8),
              SizedBox(width: 150, child: slider),
              bpmBlock,
              sfBtn,
              settingsBtn,
              moreBtn,
            ],
          ),
        );
      }
      return Padding(
        padding: const EdgeInsets.fromLTRB(8, 2, 4, 2),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                exitBtn,
                const SizedBox(width: 2),
                playBtn,
                stopBtn,
                const SizedBox(width: 4),
                Expanded(child: timeText),
                if (pending != null) ...[
                  const SizedBox(width: 8),
                  pending,
                ],
                moreBtn,
              ],
            ),
            wavy,
            Row(
              children: [
                Expanded(child: slider),
                bpmBlock,
                sfBtn,
                settingsBtn,
              ],
            ),
          ],
        ),
      );
    });
  }
}

/// 播放/暂停按钮：Material 3 Expressive 式 shape morph（圆 ↔ 圆角方形）+ icon 过渡。
class _PlayMorphButton extends StatelessWidget {
  const _PlayMorphButton({required this.playing, required this.onPressed});

  final bool playing;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final radius = playing ? 14.0 : 26.0;
    return Semantics(
      button: true,
      label: playing ? '暂停' : '播放',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: const Key('playPause'),
          customBorder: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radius),
          ),
          onTap: onPressed,
          child: AnimatedContainer(
            duration: AppMotion.medium2,
            curve: AppMotion.emphasizedDecelerate,
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: scheme.primary,
              borderRadius: BorderRadius.circular(radius),
            ),
            child: AnimatedSwitcher(
              duration: AppMotion.medium2,
              switchInCurve: AppMotion.emphasizedDecelerate,
              switchOutCurve: AppMotion.emphasizedAccelerate,
              transitionBuilder: (child, animation) => ScaleTransition(
                scale: Tween<double>(begin: 0.6, end: 1.0).animate(animation),
                child: FadeTransition(opacity: animation, child: child),
              ),
              child: Icon(
                playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                key: ValueKey<bool>(playing),
                color: scheme.onPrimary,
                size: 28,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
