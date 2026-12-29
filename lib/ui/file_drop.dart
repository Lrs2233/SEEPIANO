import 'package:flutter/services.dart';

/// 接收 Windows runner 通过 WM_DROPFILES → MethodChannel 送来的拖入文件路径。
///
/// 通道名 `midi_waterfall/drop`，方法 `dropped`，参数为路径字符串列表。
/// 可安装多个监听者（应用级全局处理器 + 文件浏览器页面）：按"后安装先处理"的
/// 顺序分发，某监听者返回 true 表示已消费该次拖放（后续不再处理）。
class FileDropChannel {
  FileDropChannel._();

  static const MethodChannel _channel = MethodChannel('midi_waterfall/drop');
  static final List<bool Function(List<String>)> _handlers =
      <bool Function(List<String>)>[];
  static bool _listening = false;

  static void install(bool Function(List<String> paths) onDrop) {
    _handlers.add(onDrop);
    if (_listening) return;
    _listening = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'dropped') {
        final raw = call.arguments;
        final out = <String>[];
        if (raw is List) {
          for (final e in raw) {
            if (e is String) out.add(e);
          }
        }
        for (final h
            in List<bool Function(List<String>)>.of(_handlers).reversed) {
          if (h(out)) break;
        }
      }
      return null;
    });
  }

  static void uninstall(bool Function(List<String> paths) onDrop) {
    _handlers.remove(onDrop);
  }
}
