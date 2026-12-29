// ignore_for_file: avoid_print
/// SF2 冒烟测试：
///   dart run tool/sf2_smoke.dart [dll路径] [sf2路径]
/// 验证：加载 SF2 → preset 列表（名称/bank/program）→ 切换 preset → 带 SF2 播放
///       → 加载非法 SF2 返回错误且不破坏当前音色。
library;

import 'dart:io';

import 'package:midi_waterfall/audio/native_audio_engine.dart';
import 'package:midi_waterfall/core/demo/demo_song.dart';

Future<void> main(List<String> args) async {
  final dll = args.isNotEmpty
      ? args[0]
      : 'build/windows/x64/runner/Debug/midi_waterfall_native.dll';
  final sf2 = args.length > 1 ? args[1] : r'D:\tools\_ref\florestan-subset.sf2';

  final engine = NativeAudioEngine.openFromPath(dll);
  if (engine == null) {
    stderr.writeln('无法打开原生引擎: $dll');
    exitCode = 1;
    return;
  }
  try {
    engine.setSong(buildDemoSong());
    stdout.writeln(
        '初始 hasFont=${engine.hasFont} presetCount=${engine.presetCount()}');

    final rc = engine.loadSf2(sf2);
    stdout.writeln('loadSf2 -> $rc');
    if (rc <= 0) {
      exitCode = 2;
      return;
    }
    final presets = engine.presets();
    stdout.writeln('presets: ${presets.length}');
    for (final p in presets.take(10)) {
      stdout.writeln(
          '  #${p.index} "${p.name}" bank=${p.bank} program=${p.program}');
    }

    final idx = presets.length > 1 ? 1 : 0;
    stdout.writeln('selectPreset($idx) -> ${engine.selectPreset(idx)}');
    engine.play();
    await Future<void>.delayed(const Duration(milliseconds: 500));
    stdout.writeln(
        'playing with sf2: pos=${engine.positionSeconds.toStringAsFixed(3)} isPlaying=${engine.isPlaying}');
    engine.pause();

    // 非法 SF2：应返回 <0，且不破坏当前已加载的音色
    final bad =
        File('${Directory.systemTemp.path}${Platform.pathSeparator}mw_bad.sf2');
    bad.writeAsBytesSync(List<int>.generate(512, (i) => (i * 37) % 251));
    final badRc = engine.loadSf2(bad.path);
    stdout.writeln(
        'loadSf2(bad) -> $badRc (应 < 0) hasFont=${engine.hasFont} presetCount=${engine.presetCount()}');
    bad.deleteSync();

    // 卸载 → 回占位音色
    engine.unloadSf2();
    stdout.writeln(
        'after unload: hasFont=${engine.hasFont} presetCount=${engine.presetCount()}');
  } finally {
    engine.shutdown();
  }
}
