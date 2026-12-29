import 'dart:io';

import 'package:flutter/services.dart';

/// 内置钢琴音色：FreePats "Upright Piano KW Small"（CC0 1.0，约 9 MB）。
/// 许可文件见 `assets/soundfonts/CC0-UprightPianoKW.txt` / `README-UprightPianoKW.txt`。
const String kBuiltinSf2Asset =
    'assets/soundfonts/UprightPianoKW-small-20190703.sf2';

/// 把内置 SF2 从 asset 解到临时目录（原生引擎按路径读文件）→ 返回其路径。
Future<String> ensureBuiltinSf2File() async {
  final data = await rootBundle.load(kBuiltinSf2Asset);
  final dir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}midi_waterfall');
  await dir.create(recursive: true);
  final path =
      '${dir.path}${Platform.pathSeparator}UprightPianoKW-small-20190703.sf2';
  final file = File(path);
  if (!await file.exists() || await file.length() != data.lengthInBytes) {
    await file.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
  }
  return path;
}
