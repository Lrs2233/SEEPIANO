/// 曲库：app 管理的歌曲副本（`<appData>/songs/`）。
///
/// ```
/// <appData>/songs/
///   index.json              # {"version":1,"items":[{"id","name","addedAt"}]}
///   <id>/<原文件名>          # MIDI 副本（id = 文件字节 sha256）
/// ```
///
/// 「打开 MIDI」与「导入数据包」都会把歌放进来；移除曲库歌曲只删 app 自己的副本，
/// 绝不动用户的原始音乐文件。
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../app/app_dirs.dart';

class LibrarySong {
  LibrarySong({required this.id, required this.name, required this.addedAt});

  final String id; // sha256 hex（MIDI 文件字节）
  final String name;
  final String addedAt;

  Map<String, dynamic> toJson() =>
      <String, dynamic>{'id': id, 'name': name, 'addedAt': addedAt};

  static LibrarySong? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    final name = j['name'];
    if (id is! String || id.isEmpty || name is! String) return null;
    return LibrarySong(
      id: id,
      name: name,
      addedAt: j['addedAt']?.toString() ?? '',
    );
  }
}

class SongLibrary {
  SongLibrary(this.dir);

  /// `<appData>/songs`
  final Directory dir;

  static Future<SongLibrary> forApp() async => SongLibrary(
      Directory('${await AppDirs.root()}${Platform.pathSeparator}songs'));

  File get _indexFile => File('${dir.path}${Platform.pathSeparator}index.json');

  static String sanitizeName(String name) {
    var s = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    if (s.isEmpty) s = 'song.mid';
    return s;
  }

  String filePathFor(LibrarySong s) =>
      '${dir.path}${Platform.pathSeparator}${s.id}'
      '${Platform.pathSeparator}${sanitizeName(s.name)}';

  Future<List<LibrarySong>> list() async {
    try {
      if (!await _indexFile.exists()) return <LibrarySong>[];
      final j = jsonDecode(await _indexFile.readAsString());
      if (j is! Map) return <LibrarySong>[];
      final items = j['items'];
      if (items is! List) return <LibrarySong>[];
      final out = <LibrarySong>[];
      for (final e in items) {
        final s = LibrarySong.fromJson(e);
        if (s != null) out.add(s);
      }
      out.sort((a, b) => b.addedAt.compareTo(a.addedAt));
      return out;
    } catch (_) {
      return <LibrarySong>[];
    }
  }

  Future<void> _write(List<LibrarySong> songs) async {
    await dir.create(recursive: true);
    await _indexFile.writeAsString(jsonEncode(<String, dynamic>{
      'version': 1,
      'items': <dynamic>[for (final s in songs) s.toJson()],
    }));
  }

  /// 加入一首歌（按内容 sha256 去重；已有同内容 → 返回已有条目）。
  Future<LibrarySong> addBytes(
      {required String name, required List<int> bytes}) async {
    final id = sha256.convert(bytes).toString();
    final songs = await list();
    for (final s in songs) {
      if (s.id == id) {
        // 内容已存在：若文件名不同把它更新成当前名字
        if (s.name != sanitizeName(name)) {
          final idx = songs.indexOf(s);
          songs[idx] = LibrarySong(
              id: s.id, name: sanitizeName(name), addedAt: s.addedAt);
          await _write(songs);
          return songs[idx];
        }
        return s;
      }
    }
    final song = LibrarySong(
        id: id,
        name: sanitizeName(name),
        addedAt: DateTime.now().toIso8601String());
    final f = File(filePathFor(song));
    await f.parent.create(recursive: true);
    await f.writeAsBytes(bytes, flush: true);
    songs.insert(0, song);
    await _write(songs);
    return song;
  }

  Future<LibrarySong> addFromFile(String path) async {
    final bytes = await File(path).readAsBytes();
    return addBytes(name: p.basename(path), bytes: bytes);
  }

  /// 移除曲库歌曲：删 index 条目 + 删 app 自己的副本（不动用户原文件）。
  Future<void> remove(String id) async {
    try {
      final songs = await list();
      final keep = songs.where((s) => s.id != id).toList();
      await _write(keep);
      final d = Directory('${dir.path}${Platform.pathSeparator}$id');
      if (await d.exists()) await d.delete(recursive: true);
    } catch (_) {}
  }

  Future<List<int>?> bytesOf(LibrarySong s) async {
    try {
      final f = File(filePathFor(s));
      if (!await f.exists()) return null;
      return await f.readAsBytes();
    } catch (_) {
      return null;
    }
  }
}
