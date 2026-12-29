import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'android_files.dart';
import 'file_browser.dart';
import 'motion.dart';

/// 统一的文件选择入口：
///  - Android：系统 SAF 选择器（原生通道；选中文件复制到 app 私有目录）
///  - Windows：自带纯 Dart 文件浏览器
Future<String?> pickFileViaUI(
  BuildContext context, {
  required String title,
  required List<String> extensions,
}) async {
  if (Platform.isAndroid) {
    final path = await AndroidFileChannel.pickFile(extensions: extensions);
    if (path == null || !context.mounted) return null;
    if (!dropPathAccepted(path, extensions)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('格式不支持：需要 .${extensions.join(' / .')}')),
      );
      return null;
    }
    return path;
  }
  return Navigator.of(context).push<String>(
    sharedAxisRoute<String>(
      builder: (_) => MidiFileBrowserPage(title: title, extensions: extensions),
    ),
  );
}
