import 'dart:io';

import 'package:flutter/services.dart';

const MethodChannel _androidChannel = MethodChannel('midi_waterfall/android');

/// 打开外部链接（GitHub / DeepSeek 官网等）。
/// Android 走 MainActivity 的 ACTION_VIEW；Windows 用 cmd start；
/// 不引入 url_launcher（避免额外的原生插件依赖）。
Future<void> openExternalLink(String url) async {
  try {
    if (Platform.isAndroid) {
      await _androidChannel.invokeMethod<void>('openUrl', url);
    } else if (Platform.isWindows) {
      await Process.start('cmd', <String>['/c', 'start', '', url]);
    } else if (Platform.isMacOS) {
      await Process.start('open', <String>[url]);
    } else if (Platform.isLinux) {
      await Process.start('xdg-open', <String>[url]);
    }
  } catch (_) {
    // 打不开就算了，不影响页面
  }
}
