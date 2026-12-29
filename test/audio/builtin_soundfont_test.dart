import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/audio/builtin_soundfont.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('内置 SF2（Upright Piano KW Small，CC0）asset 可读取并解出', () async {
    final path = await ensureBuiltinSf2File();
    final f = File(path);
    expect(f.existsSync(), isTrue);
    expect(f.lengthSync(), 9456310); // ≤ 10MB
    // 'RIFF' 头 + 'sfbk' 块
    final head = f.openSync()..setPositionSync(0);
    final bytes = head.readSync(12);
    head.closeSync();
    expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
    expect(String.fromCharCodes(bytes.sublist(8, 12)), 'sfbk');
  });
}
