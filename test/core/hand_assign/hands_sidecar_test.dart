import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/core/hand_assign/hands_sidecar.dart';

import '../helpers.dart';

void main() {
  test('sidecar 保存/读取（sourcePath 旁路）与 hash 校验', () async {
    final dir = await Directory.systemTemp.createTemp('mw_hands_');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    final song = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 240, 720],
    ]);
    HandAssigner.assign(song, splitKey: 60);
    song.notes.first.hand = Hand.left;
    song.notes.first.finger = 5;

    final sourcePath = '${dir.path}${Platform.pathSeparator}song.mid';
    await HandsSidecar.save(song, sourcePath);
    final sidecar = File('$sourcePath.hands.json');
    expect(sidecar.existsSync(), isTrue);

    final loaded = await HandsSidecar.load(song, sourcePath);
    expect(loaded, isNotNull);
    expect(loaded![song.notes.first.id]!.hand, Hand.left);
    expect(loaded[song.notes.first.id]!.finger, 5);
    expect(loaded.length, song.notes.length);

    // 修改音符 → hash 不匹配 → 旧 sidecar 被忽略
    song.notes.first.key = 61;
    expect(await HandsSidecar.load(song, sourcePath), isNull);
  });

  test('无源文件时 sidecar 落到应用目录（hash 命名）', () {
    final song = buildSong(<List<int>>[
      <int>[60, 0, 480],
    ]);
    final path = HandsSidecar.pathFor(song, null);
    expect(path, contains('midi_waterfall'));
    expect(path, contains('hands_'));
    expect(path.endsWith('.json'), isTrue);
    expect(HandsSidecar.pathFor(song, r'D:\x\a.mid'), r'D:\x\a.mid.hands.json');
  });
}
