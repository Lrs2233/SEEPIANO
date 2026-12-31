import 'package:flutter/services.dart';

/// Android 原生通道（MethodChannel "midi_waterfall/android"）封装：
///  - pickFile: 系统 SAF 文件选择器（选中文件复制到 app 私有目录 filesDir/picked/）
///  - filesDir: app 私有目录（settings.json 存这里）
///  - takePendingOpen / installOpenHandler: "用其他应用打开 / 分享" 进来的文件
class AndroidFileChannel {
  AndroidFileChannel._();

  static const MethodChannel _channel = MethodChannel('midi_waterfall/android');
  static void Function(String path)? _onOpened;

  static Future<String?> pickFile({required List<String> extensions}) async {
    try {
      return await _channel.invokeMethod<String>(
          'pickFile', <String, dynamic>{'extensions': extensions});
    } catch (_) {
      return null;
    }
  }

  static Future<String?> filesDir() async {
    try {
      return await _channel.invokeMethod<String>('getFilesDir');
    } catch (_) {
      return null;
    }
  }

  static Future<String?> takePendingOpen() async {
    try {
      return await _channel.invokeMethod<String>('takePendingOpen');
    } catch (_) {
      return null;
    }
  }

  /// 请求文件访问权限（Android 11+ 跳转"所有文件访问"设置页；低版本弹存储权限）。
  static Future<bool> requestFilePermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestFilePermission') ??
          false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> hasFilePermission() async {
    try {
      return await _channel.invokeMethod<bool>('hasFilePermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 后台播放：播放时启动前台服务（通知常驻），暂停时停止。
  static Future<void> startPlaybackService() async {
    try {
      await _channel.invokeMethod<void>('startPlaybackService');
    } catch (_) {}
  }

  static Future<void> stopPlaybackService() async {
    try {
      await _channel.invokeMethod<void>('stopPlaybackService');
    } catch (_) {}
  }

  /// 运行中收到 VIEW / SEND intent 时，原生侧调 `openedFile(path)`。
  static void installOpenHandler(void Function(String path) onOpened) {
    _onOpened = onOpened;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'openedFile' && call.arguments is String) {
        _onOpened?.call(call.arguments as String);
      }
      return null;
    });
  }

  /// Android 录制目录：Android/data/<pkg>/files/recordings（外部私有目录，文件管理器可见）。
  static Future<String?> recordingsDir() async {
    try {
      return await _channel.invokeMethod<String>('getRecordingsDir');
    } catch (_) {
      return null;
    }
  }

  /// 用系统分享面板分享一个文件（FileProvider + ACTION_SEND）。
  static Future<bool> shareFile(String path) async {
    try {
      return await _channel.invokeMethod<bool>('shareFile', path) ?? false;
    } catch (_) {
      return false;
    }
  }
}
