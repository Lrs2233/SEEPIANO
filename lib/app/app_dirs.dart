/// 应用数据根目录工具。
///
/// - Windows：exe 同级目录（和 settings.json 在一起，便携）
/// - Android：app 私有 `filesDir`
library;

import 'dart:io';

import '../ui/android_files.dart';

class AppDirs {
  AppDirs._();

  static final AppDirs instance = AppDirs._();

  static String? _rootOverride;
  static String? _cached;

  /// 测试用：覆盖根目录（传 null 清除覆盖）。
  static void overrideRootForTesting(String? path) {
    _rootOverride = path;
    _cached = null;
  }

  /// 应用数据根目录（首次会走 Android MethodChannel，之后走缓存）。
  static Future<String> root() async {
    final o = _rootOverride;
    if (o != null) return o;
    final c = _cached;
    if (c != null) return c;
    String r;
    if (Platform.isAndroid) {
      final f = await AndroidFileChannel.filesDir();
      r = (f != null && f.isNotEmpty) ? f : Directory.systemTemp.path;
    } else {
      r = File(Platform.resolvedExecutable).parent.path;
    }
    _cached = r;
    return r;
  }

  /// 同步取根目录（未初始化时：Windows 用 exe 目录，Android 退回临时目录）。
  static String get rootSync {
    final o = _rootOverride;
    if (o != null) return o;
    final c = _cached;
    if (c != null) return c;
    if (!Platform.isAndroid) {
      return File(Platform.resolvedExecutable).parent.path;
    }
    return Directory.systemTemp.path;
  }

  static Future<Directory> handDataDir() async =>
      Directory('${await root()}${Platform.pathSeparator}handData');

  static Future<Directory> songsDir() async =>
      Directory('${await root()}${Platform.pathSeparator}songs');
}
