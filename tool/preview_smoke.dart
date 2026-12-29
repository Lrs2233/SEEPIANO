// ignore_for_file: avoid_print
import 'dart:io';
import 'package:midi_waterfall/audio/native_audio_engine.dart';

Future<void> main() async {
  final e = NativeAudioEngine.openFromPath(
      r'D:\deepseek-harness\default-workspace\midi_waterfall\build\windows\x64\runner\Debug\midi_waterfall_native.dll');
  if (e == null) {
    print('open failed');
    exitCode = 1;
    return;
  }
  print('sr=${e.sampleRate} playing=${e.isPlaying}');
  e.previewNote(60, velocity: 100);
  await Future<void>.delayed(const Duration(milliseconds: 400));
  print('after preview: playing=${e.isPlaying} pos=${e.positionSeconds}');
  e.shutdown();
  print('preview smoke ok');
}
