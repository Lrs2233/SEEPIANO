// ignore_for_file: avoid_print
/// 编辑即时生效冒烟：播放中调用 updateSong 后位置不应归零且继续前进。
///   dart run tool/update_song_smoke.dart
library;

import 'dart:io';

import 'package:midi_waterfall/audio/native_audio_engine.dart';
import 'package:midi_waterfall/core/demo/demo_song.dart';

Future<void> main() async {
  final engine = NativeAudioEngine.openFromPath(
      'build/windows/x64/runner/Debug/midi_waterfall_native.dll');
  if (engine == null) {
    stderr.writeln('open failed');
    exitCode = 1;
    return;
  }
  try {
    final song = buildDemoSong();
    engine.setSong(song);
    engine.play();
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final posBefore = engine.positionSeconds;
    song.notes.first.key = song.notes.first.key + 1;
    song.notes.first.tickOff += 120;
    engine.updateSong(song);
    final posAfter = engine.positionSeconds;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    print('before=${posBefore.toStringAsFixed(3)} '
        'afterUpdate=${posAfter.toStringAsFixed(3)} '
        'after300ms=${engine.positionSeconds.toStringAsFixed(3)} '
        'isPlaying=${engine.isPlaying}');
    engine.pause();
  } finally {
    engine.shutdown();
  }
}
