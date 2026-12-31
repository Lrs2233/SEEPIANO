// ignore_for_file: avoid_print
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:midi_waterfall/audio/native_audio_engine.dart';

typedef _CountNative = Int32 Function();
typedef _CountDart = int Function();
typedef _NameNative = Int32 Function(Int32 index, Pointer<Utf8> out, Int32 cap);
typedef _NameDart = int Function(int index, Pointer<Utf8> out, int cap);

void main() {
  const dll =
      r'D:\deepseek-harness\default-workspace\midi_waterfall\build\windows\x64\runner\Release\midi_waterfall_native.dll';
  final lib = DynamicLibrary.open(dll);
  final count =
      lib.lookupFunction<_CountNative, _CountDart>('mw_midi_in_count');
  final name = lib.lookupFunction<_NameNative, _NameDart>('mw_midi_in_name');
  final n = count();
  print('midi in devices: $n');
  for (var i = 0; i < n; i++) {
    final buf = calloc<Uint8>(256).cast<Utf8>();
    name(i, buf, 255);
    print('  [$i] ${buf.toDartString()}');
    calloc.free(buf);
  }
  final e = NativeAudioEngine.openFromPath(dll);
  if (e == null) {
    print('engine open failed');
    exitCode = 1;
    return;
  }
  e.liveNoteOn(60, velocity: 100);
  sleep(const Duration(milliseconds: 300));
  print('after liveNoteOn: isPlaying=${e.isPlaying} pos=${e.positionSeconds}');
  e.liveNoteOff(60);
  sleep(const Duration(milliseconds: 200));
  e.shutdown();
  print('live note smoke ok');
}
