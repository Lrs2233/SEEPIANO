/// 原生 3D 虚拟双手渲染引擎的 dart:ffi 封装（与音频引擎共用 midi_waterfall_native）。
///
/// 生命周期设计（关闭时零开销）：
/// - 未开启 3D 双手时从不调用 [open] / [loadGlb]；
/// - 开启时懒加载 `.glb` 到 C 引擎并分配极小的 FFI 传参缓冲；
/// - 关闭或页面退出时调用 [dispose] → `mw_hand3d_unload()` 彻底释放 C 侧网格、Z-Buffer 与帧缓冲。
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'hand_kinematics.dart';

typedef _LoadGlbNative = Int32 Function(Pointer<Uint8> data, Int32 len);
typedef _LoadGlbDart = int Function(Pointer<Uint8> data, int len);
typedef _VoidNative = Void Function();
typedef _VoidDart = void Function();
typedef _GetIntNative = Int32 Function();
typedef _GetIntDart = int Function();
typedef _MeshInfoNative = Int32 Function(
    Pointer<Int32> verts, Pointer<Int32> tris, Pointer<Int32> bones);
typedef _MeshInfoDart = int Function(
    Pointer<Int32> verts, Pointer<Int32> tris, Pointer<Int32> bones);
typedef _RenderNative = Pointer<Uint8> Function(
  Int32 width,
  Int32 height,
  Pointer<Float> poseLeft,
  Pointer<Float> poseRight,
  Pointer<Float> cam,
  Int32 style,
  Float opacity,
  Uint32 leftArgb,
  Uint32 rightArgb,
  Int32 diagMode,
  Float diagStrength,
  Float diagWidth,
  Float diagDensity,
);
typedef _RenderDart = Pointer<Uint8> Function(
  int width,
  int height,
  Pointer<Float> poseLeft,
  Pointer<Float> poseRight,
  Pointer<Float> cam,
  int style,
  double opacity,
  int leftArgb,
  int rightArgb,
  int diagMode,
  double diagStrength,
  double diagWidth,
  double diagDensity,
);

/// 已加载手模的诊断信息。
class Hand3dMeshInfo {
  const Hand3dMeshInfo({
    required this.vertices,
    required this.triangles,
    required this.bones,
  });

  final int vertices;
  final int triangles;
  final int bones;
}

class NativeHand3dRenderer {
  NativeHand3dRenderer._(this._lib) {
    _loadGlb =
        _lib.lookupFunction<_LoadGlbNative, _LoadGlbDart>('mw_hand3d_load_glb');
    _unload = _lib.lookupFunction<_VoidNative, _VoidDart>('mw_hand3d_unload');
    _isLoaded =
        _lib.lookupFunction<_GetIntNative, _GetIntDart>('mw_hand3d_is_loaded');
    _meshInfo = _lib
        .lookupFunction<_MeshInfoNative, _MeshInfoDart>('mw_hand3d_mesh_info');
    _render =
        _lib.lookupFunction<_RenderNative, _RenderDart>('mw_hand3d_render');

    _leftBuf = calloc<Float>(kHand3dPoseFloats);
    _rightBuf = calloc<Float>(kHand3dPoseFloats);
    _camBuf = calloc<Float>(8);
  }

  final DynamicLibrary _lib;
  late final _LoadGlbDart _loadGlb;
  late final _VoidDart _unload;
  late final _GetIntDart _isLoaded;
  late final _MeshInfoDart _meshInfo;
  late final _RenderDart _render;

  late final Pointer<Float> _leftBuf;
  late final Pointer<Float> _rightBuf;
  late final Pointer<Float> _camBuf;
  bool _disposed = false;

  /// 尝试打开同进程的原生动态库（Windows: exe 同目录 DLL；Android: .so）。
  static NativeHand3dRenderer? tryOpen() {
    if (Platform.isAndroid) {
      try {
        return NativeHand3dRenderer._(
            DynamicLibrary.open('libmidi_waterfall_native.so'));
      } catch (_) {
        return null;
      }
    }
    if (!Platform.isWindows) return null;
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final dllPath = '$exeDir${Platform.pathSeparator}midi_waterfall_native.dll';
    if (!File(dllPath).existsSync()) return null;
    return openFromPath(dllPath);
  }

  /// 指定路径加载（供测试 / 独立工具使用）。
  static NativeHand3dRenderer? openFromPath(String dllPath) {
    try {
      return NativeHand3dRenderer._(DynamicLibrary.open(dllPath));
    } catch (_) {
      return null;
    }
  }

  bool get isLoaded => !_disposed && _isLoaded() != 0;

  bool loadGlb(Uint8List bytes) {
    if (_disposed || bytes.isEmpty) return false;
    final buf = calloc<Uint8>(bytes.length);
    try {
      buf.asTypedList(bytes.length).setAll(0, bytes);
      return _loadGlb(buf, bytes.length) != 0;
    } finally {
      calloc.free(buf);
    }
  }

  Hand3dMeshInfo? meshInfo() {
    if (!isLoaded) return null;
    final v = calloc<Int32>();
    final t = calloc<Int32>();
    final b = calloc<Int32>();
    try {
      if (_meshInfo(v, t, b) == 0) return null;
      return Hand3dMeshInfo(
          vertices: v.value, triangles: t.value, bones: b.value);
    } finally {
      calloc.free(v);
      calloc.free(t);
      calloc.free(b);
    }
  }

  /// 渲染一帧到 RGBA8888 字节数组（复制一份独立 Uint8List 供 Flutter 异步解码，不阻塞原生缓冲复用）。
  Uint8List? renderFrame({
    required int width,
    required int height,
    Float32List? leftPose,
    Float32List? rightPose,
    required Float32List cam,
    required Hand3dStyle style,
    required double opacity,
    required int leftArgb,
    required int rightArgb,
    int diagMode = 0,
    double diagStrength = 0.52,
    double diagWidth = 0.082,
    double diagDensity = 1.0,
  }) {
    if (_disposed || !isLoaded || width < 1 || height < 1) return null;
    Pointer<Float> pLeft = nullptr;
    Pointer<Float> pRight = nullptr;
    if (leftPose != null) {
      _leftBuf.asTypedList(kHand3dPoseFloats).setAll(0, leftPose);
      pLeft = _leftBuf;
    }
    if (rightPose != null) {
      _rightBuf.asTypedList(kHand3dPoseFloats).setAll(0, rightPose);
      pRight = _rightBuf;
    }
    _camBuf.asTypedList(8).setAll(0, cam);

    final ptr = _render(
      width,
      height,
      pLeft,
      pRight,
      _camBuf,
      style.code,
      opacity.clamp(0.05, 1.0),
      leftArgb,
      rightArgb,
      diagMode,
      diagStrength,
      diagWidth,
      diagDensity,
    );
    if (ptr == nullptr) return null;
    final byteLen = width * height * 4;
    return Uint8List.fromList(ptr.asTypedList(byteLen));
  }

  /// 彻底释放 C 侧网格、Z-Buffer、帧缓冲与 FFI 传参内存。
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    try {
      _unload();
    } catch (_) {}
    calloc.free(_leftBuf);
    calloc.free(_rightBuf);
    calloc.free(_camBuf);
  }
}
