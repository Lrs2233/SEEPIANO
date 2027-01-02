/// 指法数据存储（handData/）。
///
/// 位置：`<appData>/handData/`
///  - `index.json`：索引（midiHash → {name, songHash, origin, updatedAt}）
///  - `<midiHash>.json`：完整记录（name / midiHash / songHash / origin / updatedAt / notes）
///
/// 匹配（打开 MIDI 时，按需懒加载）：
///   1. 先按 **文件名**（basename 完全相等）找候选，`songHash` 一致 → 套用；
///   2. 没有 → 按 **MIDI 文件字节 sha256**（midiHash）找，命中 → 套用并把 name 更新为当前名
///      （下次名字就能直接命中）；
///   3. 命中（名字或 hash）但 `songHash` 不同 → 曲子被编辑过 → **按 note id 尽力套用**，
///      更新记录的 songHash/notes，不重跑 Viterbi；
///   4. 都没命中 → 返回 null（调用方跑 Viterbi 后以 origin:"auto" 保存）；
///   5. 还兼容旧版 `<midi>.hands.json`：发现后读入转存 handData 并删除旧文件。
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../../app/app_dirs.dart';
import '../document/song.dart';
import 'hand_assigner.dart';

class HandDataRecord {
  HandDataRecord({
    required this.name,
    required this.midiHash,
    required this.songHash,
    required this.origin,
    required this.updatedAt,
    required this.notes,
  });

  String name;
  final String midiHash;
  int songHash;
  String origin;
  String updatedAt;
  final Map<int, HandFinger> notes;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'version': 1,
        'name': name,
        'midiHash': midiHash,
        'songHash': songHash,
        'origin': origin,
        'updatedAt': updatedAt,
        'notes': <Map<String, dynamic>>[
          for (final e in notes.entries)
            <String, dynamic>{
              'id': e.key,
              'hand': e.value.hand.name,
              'finger': e.value.finger,
            },
        ],
      };

  static HandDataRecord? fromJson(Map<String, dynamic> j, String hash) {
    try {
      final notes = <int, HandFinger>{};
      final list = j['notes'];
      if (list is List) {
        for (final e in list) {
          if (e is! Map) continue;
          final id = (e['id'] as num?)?.toInt();
          final finger = (e['finger'] as num?)?.toInt();
          final handName = e['hand'];
          if (id == null || finger == null || finger < 1 || finger > 5) {
            continue;
          }
          final hand = handName == 'left'
              ? Hand.left
              : (handName == 'right' ? Hand.right : null);
          if (hand == null) continue;
          notes[id] = HandFinger(hand, finger);
        }
      }
      return HandDataRecord(
        name: j['name'] as String? ?? '',
        midiHash: (j['midiHash'] as String?) ?? hash,
        songHash: (j['songHash'] as num?)?.toInt() ?? 0,
        origin: j['origin'] as String? ?? 'user',
        updatedAt: j['updatedAt'] as String? ?? '',
        notes: notes,
      );
    } catch (_) {
      return null;
    }
  }
}

class HandDataStore {
  HandDataStore(this.dir);

  /// `<appData>/handData`
  final Directory dir;

  static Future<HandDataStore> forApp() async => HandDataStore(
      Directory('${await AppDirs.root()}${Platform.pathSeparator}handData'));

  static String _nowIso() => DateTime.now().toIso8601String();

  /// FNV-1a 32-bit：对音符 (id,key,tickOn,tickOff,velocity) 做稳定 hash（沿用旧实现）。
  static int songHash(Song song) {
    var h = 0x811c9dc5;
    void mix(int v) {
      h ^= v & 0xffffffff;
      h = (h * 0x01000193) & 0xffffffff;
    }

    for (final n in song.notes) {
      mix(n.id);
      mix(n.key);
      mix(n.tickOn);
      mix(n.tickOff);
      mix(n.velocity);
    }
    return h;
  }

  File get _indexFile => File('${dir.path}${Platform.pathSeparator}index.json');
  File _recordFile(String hash) =>
      File('${dir.path}${Platform.pathSeparator}$hash.json');

  Future<Map<String, Map<String, dynamic>>> _readIndex() async {
    try {
      if (await _indexFile.exists()) {
        final j = jsonDecode(await _indexFile.readAsString());
        if (j is Map && j['items'] is Map) {
          return <String, Map<String, dynamic>>{
            for (final e in (j['items'] as Map).entries)
              e.key.toString():
                  Map<String, dynamic>.from(e.value as Map? ?? const {}),
          };
        }
      }
    } catch (_) {}
    return _rebuildIndex();
  }

  Future<Map<String, Map<String, dynamic>>> _rebuildIndex() async {
    final items = <String, Map<String, dynamic>>{};
    try {
      if (await dir.exists()) {
        await for (final ent in dir.list()) {
          if (ent is! File) continue;
          final n = p.basename(ent.path);
          if (!n.endsWith('.json') || n == 'index.json') continue;
          try {
            final j = jsonDecode(await ent.readAsString());
            if (j is Map<String, dynamic>) {
              items[n.substring(0, n.length - 5)] = <String, dynamic>{
                'name': j['name'] ?? '',
                'songHash': (j['songHash'] as num?)?.toInt() ?? 0,
                'origin': j['origin'] ?? 'user',
                'updatedAt': j['updatedAt'] ?? '',
              };
            }
          } catch (_) {}
        }
      }
    } catch (_) {}
    await _writeIndex(items);
    return items;
  }

  Future<void> _writeIndex(Map<String, Map<String, dynamic>> items) async {
    try {
      await dir.create(recursive: true);
      await _indexFile.writeAsString(
          jsonEncode(<String, dynamic>{'version': 1, 'items': items}));
    } catch (_) {}
  }

  /// 重建 index.json（数据包导入新增记录文件后调用）。
  Future<void> rebuildIndex() async {
    await _rebuildIndex();
  }

  Future<HandDataRecord?> _readRecord(String hash) async {
    try {
      final f = _recordFile(hash);
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map<String, dynamic>) return null;
      return HandDataRecord.fromJson(j, hash);
    } catch (_) {
      return null;
    }
  }

  Future<void> _writeRecord(HandDataRecord rec) async {
    try {
      await dir.create(recursive: true);
      await _recordFile(rec.midiHash).writeAsString(jsonEncode(rec.toJson()));
    } catch (_) {}
  }

  Future<void> _putIndex(HandDataRecord rec) async {
    final index = await _readIndex();
    index[rec.midiHash] = <String, dynamic>{
      'name': rec.name,
      'songHash': rec.songHash,
      'origin': rec.origin,
      'updatedAt': rec.updatedAt,
    };
    await _writeIndex(index);
  }

  /// 打开 MIDI 时调用：按（名字 → 哈希）匹配已存指法并返回；没有命中返回 null。
  Future<Map<int, HandFinger>?> load(Song song, String? sourcePath) async {
    if (sourcePath == null || sourcePath.isEmpty) return null;
    try {
      final f = File(sourcePath);
      if (!await f.exists()) return null;
      final midiHash = sha256.convert(await f.readAsBytes()).toString();
      final name = p.basename(sourcePath);
      final sh = songHash(song);
      final index = await _readIndex();

      // 1) 名字匹配（可能有多条同名记录）
      for (final e in index.entries) {
        if ((e.value['name'] ?? '') != name) continue;
        final got = await _tryMatch(e.key, song, midiHash, name, sh);
        if (got != null) return got;
      }
      // 2) 哈希匹配
      if (index.containsKey(midiHash)) {
        final got = await _tryMatch(midiHash, song, midiHash, name, sh);
        if (got != null) return got;
      }
      // 3) 旧版 <midi>.hands.json 迁移
      return await _tryMigrateLegacy(song, sourcePath, midiHash, name, sh);
    } catch (_) {
      return null;
    }
  }

  Future<Map<int, HandFinger>?> _tryMatch(
      String hash, Song song, String midiHash, String name, int sh) async {
    final rec = await _readRecord(hash);
    if (rec == null) return null;
    if (rec.songHash == sh) {
      // 完整命中：套用整份；把 name 更新为当前文件名（下次名字直接命中）
      rec.name = name;
      rec.updatedAt = _nowIso();
      if (rec.midiHash != midiHash) {
        // 同名/同音符但文件字节变了：把记录迁到当前 midiHash 下，旧 key 清掉
        final target = HandDataRecord(
          name: name,
          midiHash: midiHash,
          songHash: rec.songHash,
          origin: rec.origin,
          updatedAt: rec.updatedAt,
          notes: rec.notes,
        );
        final index = await _readIndex();
        index.remove(rec.midiHash);
        index[midiHash] = <String, dynamic>{
          'name': name,
          'songHash': target.songHash,
          'origin': target.origin,
          'updatedAt': target.updatedAt,
        };
        await _writeIndex(index);
        await _writeRecord(target);
        await _deleteRecordFile(rec.midiHash);
      } else {
        await _writeRecord(rec);
        await _putIndex(rec);
      }
      return rec.notes;
    }
    if (rec.midiHash == midiHash) {
      // 同一 MIDI 文件被编辑过（songHash 变了）→ 按 note id 尽力套用，不重跑
      return _applyByNoteId(song, rec, name);
    }
    return null;
  }

  Future<Map<int, HandFinger>?> _applyByNoteId(
      Song song, HandDataRecord rec, String name) async {
    final out = <int, HandFinger>{};
    for (final n in song.notes) {
      final hf = rec.notes[n.id];
      if (hf != null) out[n.id] = hf;
    }
    rec.notes
      ..clear()
      ..addAll(out);
    rec.songHash = songHash(song);
    rec.name = name;
    rec.updatedAt = _nowIso();
    await _writeRecord(rec);
    await _putIndex(rec);
    return out;
  }

  /// 保存当前歌曲的整份手/指分配（origin: 'auto' = Viterbi 推的，'user' = 用户改过）。
  Future<void> save(Song song, String? sourcePath,
      {required String origin}) async {
    if (sourcePath == null || sourcePath.isEmpty) return;
    try {
      final f = File(sourcePath);
      if (!await f.exists()) return;
      final midiHash = sha256.convert(await f.readAsBytes()).toString();
      final notes = <int, HandFinger>{
        for (final n in song.notes)
          if (n.hand != null &&
              n.finger != null &&
              n.finger! >= 1 &&
              n.finger! <= 5)
            n.id: HandFinger(n.hand!, n.finger!),
      };
      final rec = HandDataRecord(
        name: p.basename(sourcePath),
        midiHash: midiHash,
        songHash: songHash(song),
        origin: origin,
        updatedAt: _nowIso(),
        notes: notes,
      );
      await _writeRecord(rec);
      await _putIndex(rec);
    } catch (_) {}
  }

  Future<void> _deleteRecordFile(String hash) async {
    try {
      final f = _recordFile(hash);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 删除这首歌的指法记录（重置为自动指法时用）。
  Future<void> deleteForSong(Song song, String? sourcePath) async {
    if (sourcePath == null || sourcePath.isEmpty) return;
    try {
      final f = File(sourcePath);
      if (!await f.exists()) return;
      final midiHash = sha256.convert(await f.readAsBytes()).toString();
      final name = p.basename(sourcePath);
      final sh = songHash(song);
      final index = await _readIndex();
      final toRemove = <String>[];
      for (final e in index.entries) {
        if (e.key == midiHash) {
          toRemove.add(e.key);
          continue;
        }
        if ((e.value['name'] ?? '') != name) continue;
        final rec = await _readRecord(e.key);
        if (rec != null && rec.songHash == sh) toRemove.add(e.key);
      }
      for (final h in toRemove) {
        index.remove(h);
        await _deleteRecordFile(h);
      }
      await _writeIndex(index);
    } catch (_) {}
  }

  /// 迁移旧版 `<原路径>.hands.json`（学习加入曲库后 sourcePath 已变，故显式传原路径）。
  /// 已有 handData 记录则不覆盖（只删旧文件）。
  Future<void> migrateLegacyFor(
      Song song, String originalPath, String libraryPath) async {
    try {
      final legacy = File('$originalPath.hands.json');
      if (!await legacy.exists()) return;
      final orig = File(originalPath);
      if (!await orig.exists()) return;
      final midiHash = sha256.convert(await orig.readAsBytes()).toString();
      if (await _recordFile(midiHash).exists()) {
        try {
          await legacy.delete();
        } catch (_) {}
        return;
      }
      final name = p.basename(libraryPath);
      final sh = songHash(song);
      await _tryMigrateLegacy(song, originalPath, midiHash, name, sh);
    } catch (_) {}
  }

  Future<Map<int, HandFinger>?> _tryMigrateLegacy(Song song, String sourcePath,
      String midiHash, String name, int sh) async {
    try {
      final legacy = File('$sourcePath.hands.json');
      if (!await legacy.exists()) return null;
      final j = jsonDecode(await legacy.readAsString());
      if (j is! Map<String, dynamic>) return null;
      if (j['version'] != 1) return null;
      if (j['hash'] != sh) return null;
      final notes = <int, HandFinger>{};
      final list = j['notes'];
      if (list is List) {
        for (final e in list) {
          if (e is! Map) continue;
          final id = (e['id'] as num?)?.toInt();
          final finger = (e['finger'] as num?)?.toInt();
          final handName = e['hand'];
          if (id == null || finger == null || finger < 1 || finger > 5) {
            continue;
          }
          final hand = handName == 'left'
              ? Hand.left
              : (handName == 'right' ? Hand.right : null);
          if (hand == null) continue;
          notes[id] = HandFinger(hand, finger);
        }
      }
      final rec = HandDataRecord(
        name: name,
        midiHash: midiHash,
        songHash: sh,
        origin: 'user',
        updatedAt: _nowIso(),
        notes: notes,
      );
      await _writeRecord(rec);
      await _putIndex(rec);
      try {
        await legacy.delete();
      } catch (_) {}
      return notes;
    } catch (_) {
      return null;
    }
  }
}
