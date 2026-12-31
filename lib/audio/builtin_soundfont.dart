import 'dart:io';

import 'package:flutter/services.dart';

/// 内置钢琴音色：Kawai SK-EX Warm（Pianoteq 9 暖音色采样转 SF2，约 96 MB，立体声）。
/// 来源：https://musical-artifacts.com/artifacts/8829 （仅用于家庭演示，不公开分发）。
const String kBuiltinSf2Asset = 'assets/soundfonts/KawaiSkEXWarm-pianoteq9.sf2';

/// 解出来之后的文件名 / 字节数（用来判断是否已经解过，避免每次启动重复读 96MB asset）。
const String kBuiltinSf2TempName = 'KawaiSkEXWarm-pianoteq9.sf2';
const int kBuiltinSf2Bytes = 100575442;

File builtinSf2TempFile() => File(
    '${Directory.systemTemp.path}${Platform.pathSeparator}midi_waterfall${Platform.pathSeparator}$kBuiltinSf2TempName');

/// 临时目录里是否已经有完整的内置 SF2（不需要加载 asset 就能判断）。
Future<bool> isBuiltinSf2Ready() async {
  try {
    final f = builtinSf2TempFile();
    return await f.exists() && await f.length() == kBuiltinSf2Bytes;
  } catch (_) {
    return false;
  }
}

/// 把内置 SF2 从 asset 解到临时目录（原生引擎按路径读文件）→ 返回其路径。
/// 已解过（大小一致）就直接返回，不再 `rootBundle.load` 那 96MB。
Future<String> ensureBuiltinSf2File() async {
  final file = builtinSf2TempFile();
  if (await isBuiltinSf2Ready()) return file.path;
  final data = await rootBundle.load(kBuiltinSf2Asset);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: true);
  return file.path;
}
