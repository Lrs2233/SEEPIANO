/// 独立的录制页：只录电钢琴的 MIDI（音符 + 力度 + 踏板/CC + 弯音 + 音色切换），
/// 不播放任何声音、不涉及歌曲播放。
///
/// 入口在「我的录制」右上角。录完弹出命名弹窗（默认名可改），保存到录制目录。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';

import '../app/settings.dart';
import '../core/midi/midi_input.dart';
import '../core/midi/smf_types.dart';
import '../core/midi/smf_writer.dart';
import '../render/keyboard_painter.dart';
import '../render/layout_strategy.dart';
import '../render/recording_painter.dart';
import '../render/waterfall_config.dart';
import 'android_files.dart';

class RecordingPage extends StatefulWidget {
  const RecordingPage({super.key});

  @override
  State<RecordingPage> createState() => _RecordingPageState();
}

class _RecordingPageState extends State<RecordingPage>
    with SingleTickerProviderStateMixin {
  final List<RecordingNote> _notes = <RecordingNote>[];
  final Map<int, RecordingNote> _active = <int, RecordingNote>{};
  final List<({double ms, int type, int key, int vel, int ch})> _extras = [];
  final ValueNotifier<double> _elapsedMs = ValueNotifier<double>(0);
  final Set<int> _pressedKeys = <int>{};
  bool _recording = false;
  double _recBaseMs = 0;
  double _stageHitPx = 0;
  double _stagePps = 150;
  late final Ticker _ticker;
  Timer? _pollTimer;
  bool _pollBusy = false;
  String? _deviceName;
  double? _pendingEndMs;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _ticker.start(); // 一直跑：空闲时也要让弹下的音符往上冒
  }

  /// vsync 每帧回调：驱动逆向瀑布动画（只更新 elapsedMs，不 setState 重建页面）。
  /// 空闲预览时：音符飘出视野（底边越过屏幕上方）就从列表销毁，不记录、不保留。
  void _onTick(Duration elapsed) {
    final t = elapsed.inMicroseconds / 1000.0;
    _elapsedMs.value = t;
    if (!_recording && _pendingEndMs == null && _notes.isNotEmpty) {
      final pps = _stagePps > 0 ? _stagePps : 150.0;
      final limitMs = _stageHitPx > 0 ? _stageHitPx / pps * 1000.0 : 4000.0;
      _notes.removeWhere((n) => n.endMs != null && t - n.endMs! > limitMs);
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _pollTimer?.cancel();
    unawaited(MidiInput.close());
    _elapsedMs.dispose();
    super.dispose();
  }

  // ---------------- 连接电钢琴 ----------------

  bool get _supported => MidiInput.supported;

  Future<void> _showConnectDialog() async {
    if (!_supported) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('当前平台不支持 MIDI 输入')));
      return;
    }
    List<MidiInputDevice> devices = const <MidiInputDevice>[];
    try {
      devices = await MidiInput.listDevices();
    } catch (_) {}
    if (!mounted) return;
    final choice = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('连接电钢琴'),
        children: [
          if (devices.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 8, 24, 16),
              child:
                  Text('没有找到 MIDI 输入设备。\n请用 USB 线连接电钢琴，并确认电钢琴的 USB MIDI 已开启。'),
            ),
          for (final d in devices)
            SimpleDialogOption(
              onPressed: () => Navigator.of(ctx).pop(d.id),
              child: Text(d.name),
            ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    final ok = await MidiInput.open(choice);
    if (!mounted) return;
    if (ok) {
      String name = 'MIDI 设备';
      for (final d in devices) {
        if (d.id == choice) name = d.name;
      }
      setState(() => _deviceName = name);
      _startPolling();
    } else {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('连接 MIDI 设备失败')));
    }
  }

  Future<void> _disconnect() async {
    _pollTimer?.cancel();
    _pollTimer = null;
    await MidiInput.close();
    if (!mounted) return;
    setState(() {
      _deviceName = null;
      _pressedKeys.clear();
    });
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
        const Duration(milliseconds: 15), (_) => unawaited(_pollMidi()));
  }

  Future<void> _pollMidi() async {
    if (_pollBusy) return;
    _pollBusy = true;
    try {
      final events = await MidiInput.poll();
      if (events.isEmpty || !mounted) return;
      var changed = false;
      for (final e in events) {
        if (e.type == 1) {
          _pressedKeys.add(e.key);
          changed = true;
        } else if (e.type == 0) {
          _pressedKeys.remove(e.key);
          changed = true;
        }
        if (_recording || _pendingEndMs == null) _recordEvent(e);
      }
      if (changed && mounted) setState(() {});
    } finally {
      _pollBusy = false;
    }
  }

  // ---------------- 录制 ----------------

  void _recordEvent(MidiInputEvent e) {
    // 页面时间（毫秒，自进入本页起）——录制/空闲预览共用同一时间轴
    final ms = _elapsedMs.value;
    if (e.type == 1) {
      final prev = _active[e.key];
      if (prev != null) prev.endMs = ms; // 同一键重按：先结束前一个
      final n = RecordingNote(key: e.key, startMs: ms, velocity: e.velocity);
      _notes.add(n);
      _active[e.key] = n;
    } else if (e.type == 0) {
      final n = _active.remove(e.key);
      if (n != null) n.endMs = ms;
    } else if (e.type >= 2 && _recording) {
      // CC（含 CC64 踏板）/ 弯音 / 音色切换等细节（仅录制时记录）
      _extras.add(
          (ms: ms, type: e.type, key: e.key, vel: e.velocity, ch: e.channel));
    }
  }

  void _startRecording() {
    if (_deviceName == null) return;
    setState(() {
      _recording = true;
      _pendingEndMs = null;
      _recBaseMs = _elapsedMs.value; // 录制起点（页面时间）
      _notes.clear(); // 丢掉空闲预览的音符，开始正式记录
      _active.clear();
      _extras.clear();
    });
  }

  Future<void> _stopRecording() async {
    final endAbsMs = _elapsedMs.value;
    for (final n in _active.values) {
      n.endMs ??= endAbsMs;
    }
    _active.clear();
    setState(() {
      _recording = false;
      _pendingEndMs = endAbsMs - _recBaseMs; // 时长（毫秒）
    });
    if (_notes.isEmpty) {
      _pendingEndMs = null;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('没有录到任何音符')));
      return;
    }
    await _promptSaveName();
  }

  String _defaultName() {
    final t = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return 'seepiano_${t.year}${two(t.month)}${two(t.day)}_${two(t.hour)}${two(t.minute)}${two(t.second)}';
  }

  String _sanitizeName(String s) {
    var out = s.trim();
    if (out.toLowerCase().endsWith('.mid')) {
      out = out.substring(0, out.length - 4);
    }
    out = out.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    return out.trim();
  }

  Future<void> _promptSaveName() async {
    final endMs = _pendingEndMs;
    if (endMs == null) return;
    final ctrl = TextEditingController(text: _defaultName());
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('保存录制'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('给这条录制起个名字：'),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: const InputDecoration(labelText: '文件名'),
                onSubmitted: (v) => Navigator.of(ctx).pop(v),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (name == null) return; // 取消：保留这次录制，可再点「保存…」
    if (!mounted) return;
    final clean = _sanitizeName(name);
    final finalName = clean.isEmpty ? _defaultName() : clean;
    try {
      final path = await _writeRecording('$finalName.mid', endMs);
      if (!mounted) return;
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('已保存：$path')));
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('保存失败：$e')));
    }
  }

  Future<String> _writeRecording(String fileName, double endMs) async {
    const ppq = 480;
    const ticksPerMs = 960.0 / 1000.0; // 120 BPM：1 秒 = 2 拍 = 960 tick
    final events = <MidiEvent>[];
    events.add(MidiEvent(
        tick: 0,
        kind: MidiEventKind.meta,
        metaType: 0x51,
        metaData: const <int>[0x07, 0xA1, 0x20]));
    final base = _recBaseMs;
    final endAbs = base + endMs;
    for (final n in _notes) {
      final t0 = ((n.startMs - base) * ticksPerMs).round();
      var t1 = (((n.endMs ?? endAbs) - base) * ticksPerMs).round();
      if (t1 <= t0) t1 = t0 + 1;
      events.add(MidiEvent(
          tick: t0,
          kind: MidiEventKind.noteOn,
          channel: 0,
          note: n.key,
          velocity: n.velocity));
      events.add(MidiEvent(
          tick: t1, kind: MidiEventKind.noteOff, channel: 0, note: n.key));
    }
    for (final x in _extras) {
      final tick = ((x.ms - base) * ticksPerMs).round();
      if (x.type == 2) {
        events.add(MidiEvent(
            tick: tick,
            kind: MidiEventKind.controlChange,
            channel: x.ch,
            controlNumber: x.key,
            controlValue: x.vel));
      } else if (x.type == 3) {
        events.add(MidiEvent(
            tick: tick,
            kind: MidiEventKind.pitchBend,
            channel: x.ch,
            pitchBend: x.key - 8192));
      } else if (x.type == 4) {
        events.add(MidiEvent(
            tick: tick,
            kind: MidiEventKind.programChange,
            channel: x.ch,
            program: x.key));
      }
    }
    events.sort((a, b) => a.tick.compareTo(b.tick));
    events.add(MidiEvent(
        tick: (endMs * ticksPerMs).round() + 1,
        kind: MidiEventKind.meta,
        metaType: 0x2F,
        metaData: const <int>[]));
    final file = MidiFile(
        format: 0, ppq: ppq, tracks: <MidiTrack>[MidiTrack(events: events)]);
    final bytes = encodeMidiFile(file);

    String dir;
    if (Platform.isAndroid) {
      final base = await AndroidFileChannel.recordingsDir();
      dir = base ?? '${Directory.systemTemp.path}/recordings';
    } else {
      final home = Platform.environment['USERPROFILE'] ??
          Platform.environment['HOME'] ??
          '';
      dir = home.isEmpty
          ? '${Directory.current.path}/recordings'
          : '$home${Platform.pathSeparator}Documents${Platform.pathSeparator}SEEPIANO';
    }
    await Directory(dir).create(recursive: true);
    final path = '$dir${Platform.pathSeparator}$fileName';
    await File(path).writeAsBytes(bytes);
    return path;
  }

  // ---------------- 力度显示 ----------------

  /// 按本次录制的力度分布做 p10–p90 归一化 → 0..100。
  List<int> _buildVelocityPercent() {
    final vs = _notes.map((n) => n.velocity).toList()..sort();
    final out = List<int>.filled(128, 0);
    if (vs.isEmpty) return out;
    int q(double f) => vs[((vs.length - 1) * f).round()];
    final lo = q(0.10);
    final hi = q(0.90);
    for (var v = 0; v < 128; v++) {
      if (hi <= lo) {
        out[v] = (v / 127 * 100).round();
      } else {
        out[v] = (((v - lo) / (hi - lo)).clamp(0.0, 1.0) * 100).round();
      }
    }
    return out;
  }

  String _fmtElapsed(double ms) {
    final total = ms ~/ 1000;
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final settings = SettingsScope.of(context);
    final v = settings.value;
    final scheme = Theme.of(context).colorScheme;
    final config = WaterfallConfig(pixelsPerSecond: v.pixelsPerSecond);
    final velPct = _buildVelocityPercent();
    final pressed = <int, Color>{
      for (final k in _pressedKeys) k: scheme.primary,
    };

    final stage = Stack(
      fit: StackFit.expand,
      children: [
        CustomPaint(
          painter: _RecordingBackdropPainter(
            config: config,
            bg: scheme.surfaceContainerLowest,
            pressed: pressed,
            lineColor: scheme.outlineVariant,
          ),
        ),
        CustomPaint(
          painter: RecordingPainter(
            notes: _notes,
            elapsedMs: _elapsedMs,
            config: config,
            color: scheme.primary,
            velocityMode: v.velocityMode,
            velocityPercent: velPct,
            repaint: _elapsedMs,
          ),
        ),
        if (_recording || _pendingEndMs != null)
          Positioned(
            top: 10,
            left: 0,
            right: 0,
            child: Center(
              child: ValueListenableBuilder<double>(
                valueListenable: _elapsedMs,
                builder: (_, ms, __) => Material(
                  elevation: 3,
                  borderRadius: BorderRadius.circular(20),
                  color: _recording
                      ? scheme.errorContainer
                      : scheme.surfaceContainerHigh,
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _recording
                              ? Icons.fiber_manual_record_rounded
                              : Icons.pause_rounded,
                          size: 16,
                          color: _recording
                              ? scheme.onErrorContainer
                              : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          _recording
                              ? '录制中 ${_fmtElapsed(ms)}'
                              : '已停止 ${_fmtElapsed(_pendingEndMs ?? 0)}',
                          style: TextStyle(
                            color: _recording
                                ? scheme.onErrorContainer
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );

    return Scaffold(
      backgroundColor: scheme.surface,
      appBar: AppBar(
        title: const Text('录制 MIDI'),
        actions: [
          PopupMenuButton<int>(
            tooltip: '力度显示',
            icon: const Icon(Icons.opacity_rounded),
            onSelected: (m) =>
                settings.update(settings.value.copyWith(velocityMode: m)),
            itemBuilder: (_) => <PopupMenuEntry<int>>[
              CheckedPopupMenuItem<int>(
                value: 0,
                checked: v.velocityMode == 0,
                child: const Text('力度显示：关'),
              ),
              CheckedPopupMenuItem<int>(
                value: 1,
                checked: v.velocityMode == 1,
                child: const Text('力度显示：亮度'),
              ),
              CheckedPopupMenuItem<int>(
                value: 2,
                checked: v.velocityMode == 2,
                child: const Text('力度显示：数字'),
              ),
            ],
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 0),
            child: Row(
              children: [
                Icon(Icons.piano_rounded,
                    size: 18, color: scheme.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _deviceName == null ? '未连接电钢琴' : '电钢琴：$_deviceName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: scheme.onSurfaceVariant),
                  ),
                ),
                TextButton(
                  onPressed: _deviceName == null
                      ? _showConnectDialog
                      : (_recording ? null : _disconnect),
                  child: Text(_deviceName == null ? '连接电钢琴…' : '断开'),
                ),
              ],
            ),
          ),
          Expanded(
            child: _deviceName == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.piano_rounded,
                              size: 56, color: scheme.outline),
                          const SizedBox(height: 12),
                          const Text('连接电钢琴后录下你弹的 MIDI',
                              style: TextStyle(fontSize: 16)),
                          const SizedBox(height: 6),
                          Text(
                            '只记录、不发声：按电钢琴自己的音色弹奏即可。\n音符会从键盘升起来（逆向瀑布）。',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: scheme.onSurfaceVariant),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: _showConnectDialog,
                            icon: const Icon(Icons.usb_rounded),
                            label: const Text('连接电钢琴…'),
                          ),
                        ],
                      ),
                    ),
                  )
                : LayoutBuilder(builder: (context, constraints) {
                    // 记录命中线位置 —— 空闲预览时判断音符是否飘出视野（销毁阈值）
                    if (constraints.maxWidth > 0 && constraints.maxHeight > 0) {
                      _stageHitPx = const VerticalLayout().hitLine(
                          Size(constraints.maxWidth, constraints.maxHeight),
                          config);
                      _stagePps = config.pixelsPerSecond;
                    }
                    return stage;
                  }),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  if (!_recording && _pendingEndMs != null) ...[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _startRecording,
                        child: const Text('重新录制'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: _promptSaveName,
                        child: const Text('保存…'),
                      ),
                    ),
                  ] else
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _deviceName == null
                            ? null
                            : (_recording ? _stopRecording : _startRecording),
                        icon: Icon(_recording
                            ? Icons.stop_rounded
                            : Icons.fiber_manual_record_rounded),
                        label: Text(_recording ? '停止录制' : '开始录制'),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 录制页背景：底色 + 钢琴键盘 + 命中线。
class _RecordingBackdropPainter extends CustomPainter {
  _RecordingBackdropPainter({
    required this.config,
    required this.bg,
    required this.pressed,
    required this.lineColor,
  });

  final WaterfallConfig config;
  final Color bg;
  final Map<int, Color> pressed;
  final Color lineColor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = bg);
    final hit = const VerticalLayout().hitLine(size, config);
    canvas.drawLine(
      Offset(0, hit),
      Offset(size.width, hit),
      Paint()
        ..color = lineColor.withValues(alpha: 0.6)
        ..strokeWidth = 1,
    );
    paintKeyboard(canvas, size, config, pressed);
  }

  @override
  bool shouldRepaint(covariant _RecordingBackdropPainter oldDelegate) =>
      oldDelegate.config != config ||
      oldDelegate.bg != bg ||
      oldDelegate.lineColor != lineColor ||
      !mapEquals(oldDelegate.pressed, pressed);
}
