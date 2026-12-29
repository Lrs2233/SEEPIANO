// ignore_for_file: avoid_print
/// 原生音频引擎冒烟测试（无 UI）：
///   dart run tool/audio_smoke.dart [dll路径]
/// 验证：DLL 加载 → 设置歌曲 → 播放（位置推进）→ 暂停（位置不动）→ seek。
library;

import 'dart:io';

import 'package:midi_waterfall/audio/native_audio_engine.dart';
import 'package:midi_waterfall/core/demo/demo_song.dart';

Future<void> main(List<String> args) async {
  final dll = args.isNotEmpty
      ? args[0]
      : 'build/windows/x64/runner/Debug/midi_waterfall_native.dll';
  final engine = NativeAudioEngine.openFromPath(dll);
  if (engine == null) {
    stderr.writeln('无法打开/初始化原生引擎: $dll');
    exitCode = 1;
    return;
  }
  try {
    final song = buildDemoSong();
    engine.setSong(song);
    stdout.writeln(
        'init ok: sr=${engine.sampleRate} duration=${engine.durationSeconds.toStringAsFixed(3)} presets=${engine.presetCount()}');
    engine.setRate(1.0);
    engine.play();
    for (var i = 0; i < 4; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 300));
      stdout.writeln(
          'playing: pos=${engine.positionSeconds.toStringAsFixed(3)} isPlaying=${engine.isPlaying}');
    }
    engine.pause();
    final p1 = engine.positionSeconds;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final p2 = engine.positionSeconds;
    stdout.writeln(
        'paused: pos ${p1.toStringAsFixed(3)} -> ${p2.toStringAsFixed(3)} (应不变)');

    engine.seek(4.0);
    engine.play();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    stdout.writeln(
        'after seek(4.0)+play: pos=${engine.positionSeconds.toStringAsFixed(3)}');

    engine.setRate(2.0);
    final before = engine.positionSeconds;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final after = engine.positionSeconds;
    stdout.writeln(
        'rate=2.0: delta=${(after - before).toStringAsFixed(3)}s (约 0.6)');
    engine.pause();
  } finally {
    engine.shutdown();
  }
}
