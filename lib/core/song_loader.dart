/// MIDI 字节 → Song 加载：小文件同步解析，大文件（≥2MB）在后台 isolate 解析，避免阻塞 UI。
library;

import 'package:flutter/foundation.dart';

import 'document/song.dart';
import 'midi/smf_parser.dart';
import 'midi/smf_types.dart';

/// 在 isolate 中解析的结果载体。
class _ParseResult {
  const _ParseResult(this.song, this.error);

  final Song? song;
  final String? error;
}

/// 顶层函数，供 compute 调用（isolate 入口）。
_ParseResult _parseInIsolate(Uint8List bytes) {
  try {
    final file = parseMidiFile(bytes);
    if (file.smpte) {
      return const _ParseResult(null, '暂不支持 SMPTE 时间格式的 MIDI 文件');
    }
    return _ParseResult(SongBuilder.build(file), null);
  } on MidiFormatException catch (e) {
    return _ParseResult(null, e.message);
  } catch (e) {
    return _ParseResult(null, '未知解析错误: $e');
  }
}

/// 解析 MIDI 字节为 Song。≥2MB 时用 compute 在 isolate 中执行。
Future<Song> loadSongAsync(Uint8List bytes) async {
  final _ParseResult result;
  if (bytes.length < 2 * 1024 * 1024) {
    result = _parseInIsolate(bytes);
  } else {
    result = await compute(_parseInIsolate, bytes);
  }
  final song = result.song;
  if (song == null) {
    throw MidiFormatException(result.error ?? '未知解析错误');
  }
  return song;
}
