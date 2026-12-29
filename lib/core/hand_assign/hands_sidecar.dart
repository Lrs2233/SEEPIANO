import 'dart:convert';
import 'dart:io';

import '../document/song.dart';
import 'hand_assigner.dart';

/// 手/指分配的 sidecar 持久化：
/// - 有 MIDI 源文件时：`<midi路径>.hands.json`（与源文件同目录）
/// - 无源文件（内置演示曲）时：应用设置目录下 `hands_<hash>.json`
/// 内容带歌曲 hash 校验，歌曲变了（音符 id/key/tick 改变）则忽略旧文件。
class HandsSidecar {
  static const int _version = 1;

  /// FNV-1a 32-bit：对音符 (id,key,tickOn,tickOff,velocity) 做稳定 hash。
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

  static String _fallbackDir() {
    final env = Platform.environment;
    final base = env['APPDATA'] ??
        env['XDG_CONFIG_HOME'] ??
        (env['HOME'] != null
            ? '${env['HOME']}${Platform.pathSeparator}.config'
            : Directory.current.path);
    return '$base${Platform.pathSeparator}midi_waterfall';
  }

  static String pathFor(Song song, String? sourcePath) {
    if (sourcePath != null && sourcePath.isNotEmpty) {
      return '$sourcePath.hands.json';
    }
    final dir = _fallbackDir();
    return '$dir${Platform.pathSeparator}hands_${songHash(song).toRadixString(16)}.json';
  }

  static Future<void> save(Song song, String? sourcePath) async {
    try {
      final path = pathFor(song, sourcePath);
      final f = File(path);
      await f.parent.create(recursive: true);
      final map = <String, dynamic>{
        'version': _version,
        'hash': songHash(song),
        'notes': <Map<String, dynamic>>[
          for (final n in song.notes)
            if (n.hand != null && n.finger != null)
              <String, dynamic>{
                'id': n.id,
                'hand': n.hand!.name,
                'finger': n.finger,
              },
        ],
      };
      await f.writeAsString(jsonEncode(map));
    } catch (_) {
      // 写失败不影响使用
    }
  }

  /// 读取并校验（hash 不匹配/损坏 → null）。
  static Future<Map<int, HandFinger>?> load(
      Song song, String? sourcePath) async {
    try {
      final f = File(pathFor(song, sourcePath));
      if (!await f.exists()) return null;
      final j = jsonDecode(await f.readAsString());
      if (j is! Map<String, dynamic>) return null;
      if (j['version'] != _version) return null;
      if (j['hash'] != songHash(song)) return null;
      final notes = j['notes'];
      if (notes is! List) return null;
      final out = <int, HandFinger>{};
      for (final e in notes) {
        if (e is! Map) continue;
        final id = (e['id'] as num?)?.toInt();
        final finger = (e['finger'] as num?)?.toInt();
        final handName = e['hand'];
        if (id == null || finger == null || finger < 1 || finger > 5) continue;
        final hand = handName == 'left'
            ? Hand.left
            : (handName == 'right' ? Hand.right : null);
        if (hand == null) continue;
        out[id] = HandFinger(hand, finger);
      }
      return out;
    } catch (_) {
      return null;
    }
  }
}
