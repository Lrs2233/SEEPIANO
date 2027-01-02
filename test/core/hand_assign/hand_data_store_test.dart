import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/core/hand_assign/hand_data_store.dart';

import '../helpers.dart';

void main() {
  late Directory dir;
  late HandDataStore store;
  late File midi;
  late String midiPath;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('mw_handdata_');
    store = HandDataStore(Directory('${dir.path}/handData'));
    midi = File('${dir.path}/song.mid');
    await midi.writeAsBytes(<int>[1, 2, 3, 4, 5]);
    midiPath = midi.path;
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  Song makeSong() {
    final s = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 240, 720],
    ]);
    HandAssigner.assign(s, splitKey: 60);
    return s;
  }

  Map<String, dynamic> readIndex() {
    final f = File('${store.dir.path}/index.json');
    return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
  }

  test('save(auto) → load 完整命中，index/记录 origin=auto', () async {
    final song = makeSong();
    await store.save(song, midiPath, origin: 'auto');
    final loaded = await store.load(song, midiPath);
    expect(loaded, isNotNull);
    expect(loaded!.length, song.notes.length);
    expect(loaded[song.notes.first.id]!.finger, song.notes.first.finger);
    final idx = readIndex();
    final items = idx['items'] as Map;
    expect(items.length, 1);
    final meta = items.values.first as Map;
    expect(meta['origin'], 'auto');
    expect(meta['name'], 'song.mid');
  });

  test('改文件名：按 midiHash 命中 → 记录 name 更新 → 之后名字直接命中', () async {
    final song = makeSong();
    await store.save(song, midiPath, origin: 'user');
    final renamed = await midi.rename('${dir.path}/renamed.mid');
    final loaded = await store.load(song, renamed.path);
    expect(loaded, isNotNull);
    expect(loaded![song.notes.first.id]!.finger, song.notes.first.finger);
    final idx = readIndex();
    final items = idx['items'] as Map;
    expect((items.values.first as Map)['name'], 'renamed.mid');
    // 再开一次（改名后的）——名字直接命中
    expect(await store.load(song, renamed.path), isNotNull);
  });

  test('编辑过（songHash 变）→ 按 note id 尽力套用，不重跑；记录 songHash 更新', () async {
    final song = makeSong();
    await store.save(song, midiPath, origin: 'user');
    final firstId = song.notes.first.id;
    final secondId = song.notes[1].id;
    song.notes.first.key = 61; // 编辑：改音高 → songHash 变
    final loaded = await store.load(song, midiPath);
    expect(loaded, isNotNull);
    expect(loaded!.containsKey(firstId), isTrue);
    expect(loaded.containsKey(secondId), isTrue);
    // 记录里的 songHash 已更新为新值
    final files = store.dir
        .listSync()
        .whereType<File>()
        .where((f) => !f.path.endsWith('index.json'))
        .toList();
    final rec =
        jsonDecode(files.first.readAsStringSync()) as Map<String, dynamic>;
    expect(rec['songHash'], HandDataStore.songHash(song));

    // 新增一个音符（新 id）→ 只套用已知 id
    final newNote = Note(
      id: 99999,
      key: 67,
      tickOn: 960,
      tickOff: 1200,
      velocity: 100,
      channel: 0,
      track: 0,
    );
    song.notes.add(newNote);
    final loaded2 = await store.load(song, midiPath);
    expect(loaded2, isNotNull);
    expect(loaded2!.containsKey(99999), isFalse);
  });

  test('没有记录 → load 返回 null', () async {
    final song = makeSong();
    expect(await store.load(song, midiPath), isNull);
  });

  test('旧 <midi>.hands.json 自动迁移到 handData 并删除旧文件', () async {
    final song = makeSong();
    final legacy = File('$midiPath.hands.json');
    legacy.writeAsStringSync(jsonEncode(<String, dynamic>{
      'version': 1,
      'hash': HandDataStore.songHash(song),
      'notes': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': song.notes.first.id,
          'hand': 'left',
          'finger': 5,
        },
      ],
    }));
    final loaded = await store.load(song, midiPath);
    expect(loaded, isNotNull);
    expect(loaded![song.notes.first.id]!.finger, 5);
    expect(legacy.existsSync(), isFalse); // 迁移后删掉旧文件
    expect(readIndex()['items'], isNotEmpty);
  });

  test('deleteForSong → 再 load 返回 null', () async {
    final song = makeSong();
    await store.save(song, midiPath, origin: 'user');
    expect(await store.load(song, midiPath), isNotNull);
    await store.deleteForSong(song, midiPath);
    expect(await store.load(song, midiPath), isNull);
    expect((readIndex()['items'] as Map).isEmpty, isTrue);
  });

  test('index.json 丢失 → 扫描记录重建，仍能命中', () async {
    final song = makeSong();
    await store.save(song, midiPath, origin: 'auto');
    final idx = File('${store.dir.path}/index.json');
    idx.deleteSync();
    final loaded = await store.load(song, midiPath);
    expect(loaded, isNotNull);
    expect(readIndex()['items'], isNotEmpty);
  });

  test('migrateLegacyFor：从原路径迁移旧 sidecar（库里副本路径作 name）', () async {
    final song = makeSong();
    final orig = File('${dir.path}/orig.mid');
    await orig.writeAsBytes(<int>[8, 8, 8]);
    final legacy = File('${orig.path}.hands.json');
    legacy.writeAsStringSync(jsonEncode(<String, dynamic>{
      'version': 1,
      'hash': HandDataStore.songHash(song),
      'notes': <Map<String, dynamic>>[
        <String, dynamic>{
          'id': song.notes.first.id,
          'hand': 'right',
          'finger': 2,
        },
      ],
    }));
    await store.migrateLegacyFor(
        song, orig.path, '${dir.path}/songs/xyz/song.mid');
    expect(legacy.existsSync(), isFalse);
    final loaded = await store.load(song, orig.path);
    expect(loaded, isNotNull);
    expect(loaded![song.notes.first.id]!.finger, 2);
  });
}
