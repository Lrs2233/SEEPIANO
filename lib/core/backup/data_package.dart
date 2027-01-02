/// 数据包（zip）导出 / 导入。
///
/// ```
/// seepiano-backup-YYYYMMDD-HHMMSS.zip
///   manifest.json      # format / 导出时间 / 歌曲清单 / 手Data 文件清单 / 是否有设置
///   songs/<id>.mid     # 曲库里的 MIDI 副本（id = sha256）
///   handData/<hash>.json
///   settings.json      # 已脱敏（不含 recentMidis / sf2 路径等本机数据）
/// ```
///
/// 导入是 **新增**：歌曲/指法已存在的跳过，绝不删除或覆盖本机已有歌曲。
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../../app/settings.dart';
import '../hand_assign/hand_data_store.dart';
import '../library/song_library.dart';

class BackupSummary {
  const BackupSummary({
    required this.songCount,
    required this.handCount,
    required this.hasSettings,
    required this.songNames,
  });

  final int songCount;
  final int handCount;
  final bool hasSettings;
  final List<String> songNames;
}

class BackupImportResult {
  const BackupImportResult({
    required this.songsAdded,
    required this.songsSkipped,
    required this.handsAdded,
    required this.handsSkipped,
    required this.settingsApplied,
    this.songsReplaced = 0,
    this.handsOverwritten = 0,
  });

  final int songsAdded;
  final int songsSkipped;

  /// 覆盖模式下被「包里的同名歌曲」替换掉的本机歌曲数。
  final int songsReplaced;
  final int handsAdded;
  final int handsSkipped;

  /// 覆盖模式下被包里的指法记录覆盖掉的本机记录数。
  final int handsOverwritten;
  final bool settingsApplied;
}

/// 导入方式。
enum ImportMode {
  /// 只新增：已存在的歌曲/指法保留本机；同名但内容不同的歌都保留。
  merge,

  /// 覆盖：同名歌曲替换本机（先移本机那份）、同 midiHash 的指法用包里的覆盖。
  overwrite,
}

class DataPackage {
  DataPackage._();

  static const int formatVersion = 1;
  static const String appTag = 'SEEPIANO';

  /// 导出用的设置：去掉本机相关字段（最近播放路径 / SF2 路径）。
  static Map<String, dynamic> sanitizeSettings(AppSettings s) {
    final j = Map<String, dynamic>.from(s.toJson());
    j.remove('recentMidis');
    j['sf2Path'] = '';
    j['sf2History'] = <String>[];
    j['sf2Preset'] = 0;
    return j;
  }

  static Uint8List _bytesOf(ArchiveFile f) {
    final c = f.content;
    if (c is Uint8List) return c;
    if (c is List<int>) return Uint8List.fromList(c);
    return Uint8List(0);
  }

  static ArchiveFile? _find(Archive a, String name) {
    for (final f in a.files) {
      if (f.name == name) return f;
    }
    return null;
  }

  /// 打包当前数据 → zip 字节。
  static Future<Uint8List> exportBytes({required AppSettings settings}) async {
    final lib = await SongLibrary.forApp();
    final songs = await lib.list();
    final handStore = await HandDataStore.forApp();

    final archive = Archive();
    final manifestSongs = <Map<String, dynamic>>[];
    for (final s in songs) {
      final bytes = await lib.bytesOf(s);
      if (bytes == null) continue;
      archive.addFile(ArchiveFile('songs/${s.id}.mid', bytes.length, bytes));
      manifestSongs.add(<String, dynamic>{'id': s.id, 'name': s.name});
    }

    final handNames = <String>[];
    try {
      if (await handStore.dir.exists()) {
        await for (final ent in handStore.dir.list()) {
          if (ent is! File) continue;
          final n = p.basename(ent.path);
          if (!n.endsWith('.json') || n == 'index.json') continue;
          final b = await ent.readAsBytes();
          archive.addFile(ArchiveFile('handData/$n', b.length, b));
          handNames.add(n);
        }
      }
    } catch (_) {}

    final settingsJson = sanitizeSettings(settings);
    final sb = Uint8List.fromList(utf8.encode(jsonEncode(settingsJson)));
    archive.addFile(ArchiveFile('settings.json', sb.length, sb));

    final manifest = <String, dynamic>{
      'format': formatVersion,
      'app': appTag,
      'exportedAt': DateTime.now().toIso8601String(),
      'songs': manifestSongs,
      'hands': handNames,
      'hasSettings': true,
    };
    final mb = Uint8List.fromList(utf8.encode(jsonEncode(manifest)));
    archive.addFile(ArchiveFile('manifest.json', mb.length, mb));

    final zipped = ZipEncoder().encode(archive);
    if (zipped == null) throw Exception('zip 编码失败');
    return Uint8List.fromList(zipped);
  }

  /// 只看不写：返回数据包内容摘要（无效包返回 null）。
  static BackupSummary? inspect(Uint8List zipBytes) {
    try {
      final archive = ZipDecoder().decodeBytes(zipBytes);
      final mf = _find(archive, 'manifest.json');
      if (mf == null) return null;
      final j = jsonDecode(utf8.decode(_bytesOf(mf)));
      if (j is! Map) return null;
      if (j['format'] != formatVersion) return null;
      final songs = (j['songs'] as List?) ?? const <Object?>[];
      final hands = (j['hands'] as List?) ?? const <Object?>[];
      final names = <String>[];
      for (final s in songs) {
        if (s is Map) {
          names.add((s['name'] ?? '').toString());
        }
      }
      return BackupSummary(
        songCount: songs.length,
        handCount: hands.length,
        hasSettings: j['hasSettings'] == true,
        songNames: names,
      );
    } catch (_) {
      return null;
    }
  }

  /// 导入：只新增，不覆盖/不删除本机已有内容。
  static Future<BackupImportResult> importBytes(
    Uint8List zipBytes, {
    SettingsController? settings,
    bool applySettings = true,
    ImportMode mode = ImportMode.merge,
  }) async {
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final mf = _find(archive, 'manifest.json');
    if (mf == null) {
      throw const FormatException('缺少 manifest.json，不是 SEEPIANO 数据包');
    }
    final manifest = jsonDecode(utf8.decode(_bytesOf(mf)));
    if (manifest is! Map || manifest['format'] != formatVersion) {
      throw const FormatException('数据包格式版本不支持');
    }

    final lib = await SongLibrary.forApp();
    final existing = await lib.list();
    final existingIds = <String>{for (final s in existing) s.id};
    final byName = <String, List<LibrarySong>>{};
    for (final s in existing) {
      (byName[s.name.toLowerCase()] ??= <LibrarySong>[]).add(s);
    }

    int songsAdded = 0;
    int songsSkipped = 0;
    int songsReplaced = 0;
    final songs = (manifest['songs'] as List?) ?? const <Object?>[];
    for (final e in songs) {
      if (e is! Map) continue;
      final id = e['id']?.toString() ?? '';
      final name = e['name']?.toString() ?? 'song.mid';
      if (id.isEmpty) continue;
      if (existingIds.contains(id)) {
        songsSkipped++; // 内容完全一样 → 跳过
        continue;
      }
      final af = _find(archive, 'songs/$id.mid');
      if (af == null) continue;
      final bytes = _bytesOf(af);
      if (bytes.isEmpty) continue;

      if (mode == ImportMode.overwrite) {
        // 覆盖模式：先把本机同名的旧歌移除（app 副本），再导入包里的
        final hits = byName[SongLibrary.sanitizeName(name).toLowerCase()] ??
            const <LibrarySong>[];
        for (final h in hits) {
          await lib.remove(h.id);
          existingIds.remove(h.id);
          songsReplaced++;
        }
        byName.remove(SongLibrary.sanitizeName(name).toLowerCase());
      }
      await lib.addBytes(name: name, bytes: bytes);
      existingIds.add(id);
      final lk = SongLibrary.sanitizeName(name).toLowerCase();
      byName.putIfAbsent(lk, () => <LibrarySong>[]).add(LibrarySong(
          id: id,
          name: SongLibrary.sanitizeName(name),
          addedAt: DateTime.now().toIso8601String()));
      songsAdded++;
    }

    final handStore = await HandDataStore.forApp();
    int handsAdded = 0;
    int handsSkipped = 0;
    int handsOverwritten = 0;
    try {
      await handStore.dir.create(recursive: true);
    } catch (_) {}
    for (final f in archive.files) {
      if (!f.name.startsWith('handData/')) continue;
      final n = p.basename(f.name);
      if (!n.endsWith('.json') || n == 'index.json') continue;
      final target = File('${handStore.dir.path}${Platform.pathSeparator}$n');
      if (await target.exists()) {
        if (mode == ImportMode.merge) {
          handsSkipped++; // 合并：已存在 → 保留本机、不覆盖
          continue;
        }
        // 覆盖：用包里的指法记录覆盖本机（同一 midiHash）
        await target.writeAsBytes(_bytesOf(f), flush: true);
        handsOverwritten++;
        continue;
      }
      await target.writeAsBytes(_bytesOf(f), flush: true);
      handsAdded++;
    }
    if (handsAdded > 0 || handsOverwritten > 0) {
      try {
        await handStore.rebuildIndex();
      } catch (_) {}
    }

    bool settingsApplied = false;
    if (applySettings && settings != null) {
      final sf = _find(archive, 'settings.json');
      if (sf != null) {
        try {
          final j = jsonDecode(utf8.decode(_bytesOf(sf)));
          if (j is Map) {
            final cur = settings.value;
            final merged = Map<String, dynamic>.from(j);
            // 本机路径类字段保留本机值
            merged['recentMidis'] = cur.recentMidis;
            merged['sf2Path'] = cur.sf2Path;
            merged['sf2History'] = cur.sf2History;
            merged['sf2Preset'] = cur.sf2Preset;
            settingsApplied = true;
            await settings.update(AppSettings.fromJson(merged));
          }
        } catch (_) {}
      }
    }

    return BackupImportResult(
      songsAdded: songsAdded,
      songsSkipped: songsSkipped,
      songsReplaced: songsReplaced,
      handsAdded: handsAdded,
      handsSkipped: handsSkipped,
      handsOverwritten: handsOverwritten,
      settingsApplied: settingsApplied,
    );
  }
}
