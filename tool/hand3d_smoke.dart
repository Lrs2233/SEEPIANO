/// 原生 3D 双手 FFI 冒烟与帧耗时基准（需先 build windows --release 产出 DLL）。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:midi_waterfall/core/demo/demo_song.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/render/hand_kinematics.dart';
import 'package:midi_waterfall/render/native_hand3d.dart';
import 'package:midi_waterfall/render/waterfall_config.dart';

void main(List<String> args) {
  final dllPath = args.isNotEmpty
      ? args.first
      : r'build\windows\x64\runner\Release\midi_waterfall_native.dll';
  final renderer = NativeHand3dRenderer.openFromPath(dllPath);
  if (renderer == null) {
    stderr.writeln('无法打开原生库：$dllPath');
    exit(1);
  }

  final glbBytes = File('assets/models/hand_default.glb').readAsBytesSync();
  final ok = renderer.loadGlb(glbBytes);
  if (!ok) {
    stderr.writeln('mw_hand3d_load_glb 失败');
    renderer.dispose();
    exit(2);
  }

  final info = renderer.meshInfo()!;
  stdout.writeln(
    '已加载手模：${info.vertices} verts, ${info.triangles} tris, ${info.bones} bones',
  );

  final song = buildDemoSong();
  HandAssigner.assign(song);
  final track = IndexedHandTrack.build(song);
  const cfg = WaterfallConfig();
  final leftPose = Float32List(kHand3dPoseFloats);
  final rightPose = Float32List(kHand3dPoseFloats);
  final cam =
      Float32List.fromList(<double>[0.0, 52.0, 10.0, 10.0, 28.0, 0, 0, 0]);

  final lPose = track.poseAt(480, Hand.left)!;
  final rPose = track.poseAt(480, Hand.right)!;
  solveHandPose3D(
      pose: lPose,
      hand: Hand.left,
      config: cfg,
      kbHeightWk: 8.0,
      out: leftPose);
  solveHandPose3D(
      pose: rPose,
      hand: Hand.right,
      config: cfg,
      kbHeightWk: 8.0,
      out: rightPose);

  const w = 960;
  const h = 240;
  for (final style in Hand3dStyle.values) {
    final sw = Stopwatch()..start();
    Uint8List? rgba;
    const iters = 30;
    for (var i = 0; i < iters; i++) {
      rgba = renderer.renderFrame(
        width: w,
        height: h,
        leftPose: leftPose,
        rightPose: rightPose,
        cam: cam,
        style: style,
        opacity: 0.80,
        leftArgb: 0xFF7D5260,
        rightArgb: 0xFF6750A4,
      );
    }
    sw.stop();
    if (rgba == null) {
      stderr.writeln('renderFrame 失败：${style.label}');
      renderer.dispose();
      exit(3);
    }
    var visiblePixels = 0;
    for (var p = 3; p < rgba.length; p += 4) {
      if (rgba[p] > 0) visiblePixels++;
    }
    final avgMs = sw.elapsedMicroseconds / 1000.0 / iters;
    stdout.writeln(
      '风格 [${style.label}]：${w}x$h 非透明像素=$visiblePixels，平均帧耗时=${avgMs.toStringAsFixed(2)} ms',
    );
    if (visiblePixels < 500) {
      stderr.writeln('非透明像素过少（$visiblePixels），渲染可能异常');
      renderer.dispose();
      exit(4);
    }
  }

  renderer.dispose();
  if (renderer.isLoaded) {
    stderr.writeln('dispose 后 isLoaded 应为 false');
    exit(5);
  }
  stdout.writeln('hand3d_smoke 全部通过！');
}
