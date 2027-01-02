import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/core/library/song_library.dart';

void main() {
  late Directory dir;
  late SongLibrary lib;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mw_library_');
    lib = SongLibrary(Directory('${dir.path}/songs'));
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('addBytes：写入副本 + 索引；同内容去重', () async {
    final a = await lib.addBytes(name: 'songA.mid', bytes: <int>[1, 2, 3]);
    expect(File(lib.filePathFor(a)).existsSync(), isTrue);
    final list = await lib.list();
    expect(list.length, 1);
    expect(list.first.name, 'songA.mid');

    final again = await lib.addBytes(name: 'songA.mid', bytes: <int>[1, 2, 3]);
    expect(again.id, a.id);
    expect((await lib.list()).length, 1);
  });

  test('同内容改名 → 名字更新（不重复）', () async {
    final a = await lib.addBytes(name: 'a.mid', bytes: <int>[9, 9]);
    final b = await lib.addBytes(name: 'b.mid', bytes: <int>[9, 9]);
    expect(b.id, a.id);
    expect((await lib.list()).single.name, 'b.mid');
  });

  test('remove 删除条目和 app 副本；bytesOf 可读回', () async {
    final a = await lib.addBytes(name: 'x.mid', bytes: <int>[7, 7, 7]);
    expect(await lib.bytesOf(a), <int>[7, 7, 7]);
    await lib.remove(a.id);
    expect(await lib.list(), isEmpty);
    expect(Directory('${lib.dir.path}/${a.id}').existsSync(), isFalse);
  });

  test('非法文件名字符被替换', () async {
    final s = await lib.addBytes(name: 'a/b?c:d.mid', bytes: <int>[4]);
    expect(s.name.contains('/'), isFalse);
    expect(s.name.contains('?'), isFalse);
    expect(File(lib.filePathFor(s)).existsSync(), isTrue);
  });
}
