import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:midi_waterfall/app/app_dirs.dart';
import 'package:midi_waterfall/app/settings.dart';
import 'package:midi_waterfall/core/backup/data_package.dart';
import 'package:midi_waterfall/core/document/song.dart';
import 'package:midi_waterfall/core/hand_assign/hand_assigner.dart';
import 'package:midi_waterfall/core/hand_assign/hand_data_store.dart';
import 'package:midi_waterfall/core/library/song_library.dart';

import '../helpers.dart';

void main() {
  late Directory root;
  late Directory root2;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('mw_pkg_a_');
    root2 = await Directory.systemTemp.createTemp('mw_pkg_b_');
    AppDirs.overrideRootForTesting(root.path);
  });

  tearDown(() async {
    AppDirs.overrideRootForTesting(null);
    if (await root.exists()) await root.delete(recursive: true);
    if (await root2.exists()) await root2.delete(recursive: true);
  });

  Future<(Song, File)> seedSong() async {
    final bytes = <int>[1, 2, 3, 4];
    final lib = await SongLibrary.forApp();
    await lib.addBytes(name: 'a.mid', bytes: bytes);
    final file = File('${root.path}/a.mid');
    await file.writeAsBytes(bytes);
    final song = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 240, 720],
    ]);
    HandAssigner.assign(song, splitKey: 60);
    final store = await HandDataStore.forApp();
    await store.save(song, file.path, origin: 'user');
    return (song, file);
  }

  test('export → inspect；导入是新增，重复导过去重、本机已有数据保留', () async {
    await seedSong();
    const exportedSettings = AppSettings(
      seedIndex: 3,
      themeModeIndex: 2,
      recentMidis: <String>['x.mid'],
      sf2Path: '/a.sf2',
    );
    final bytes = await DataPackage.exportBytes(settings: exportedSettings);
    final summary = DataPackage.inspect(bytes)!;
    expect(summary.songCount, 1);
    expect(summary.handCount, 1);
    expect(summary.hasSettings, isTrue);

    // 换一台“设备”：另一个 root
    AppDirs.overrideRootForTesting(root2.path);
    final lib2 = await SongLibrary.forApp();
    await lib2.addBytes(name: 'local.mid', bytes: <int>[5, 6, 7]);

    final ctrl = SettingsController();
    await ctrl.update(const AppSettings(
      recentMidis: <String>['keep.mid'],
      sf2Path: '/keep.sf2',
      seedIndex: 7,
    ));

    final res = await DataPackage.importBytes(bytes, settings: ctrl);
    expect(res.songsAdded, 1);
    expect(res.handsAdded, 1);
    expect(res.settingsApplied, isTrue);

    final names = (await lib2.list()).map((s) => s.name).toList();
    expect(names.contains('local.mid'), isTrue); // 本机原有歌曲还在
    expect(names.contains('a.mid'), isTrue);

    // 设置：数据包的设置生效，但本机路径类字段保留本机值
    expect(ctrl.value.seedIndex, 3);
    expect(ctrl.value.themeModeIndex, 2);
    expect(ctrl.value.recentMidis, <String>['keep.mid']);
    expect(ctrl.value.sf2Path, '/keep.sf2');

    // 导入后 handData 能命中
    final song = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 240, 720],
    ]);
    HandAssigner.assign(song, splitKey: 60);
    final imported = (await lib2.list()).firstWhere((s) => s.name == 'a.mid');
    final store2 = await HandDataStore.forApp();
    final hit = await store2.load(song, lib2.filePathFor(imported));
    expect(hit, isNotNull);

    // 再导一次：全部跳过，不重复添加
    final res2 = await DataPackage.importBytes(bytes, settings: ctrl);
    expect(res2.songsAdded, 0);
    expect(res2.songsSkipped, 1);
    expect(res2.handsAdded, 0);
    expect(res2.handsSkipped, 1);
    expect((await lib2.list()).length, 2);
  });

  test('inspect 对无效包返回 null', () {
    expect(DataPackage.inspect(Uint8List.fromList(<int>[1, 2, 3])), isNull);
  });

  Future<(Uint8List, int)> exportFromPc() async {
    final (songA, _) = await seedSong();
    final exportedFinger = songA.notes.first.finger!;
    final bytes = await DataPackage.exportBytes(settings: const AppSettings());
    return (bytes, exportedFinger);
  }

  Future<void> seedPhoneSide(int exportedFinger) async {
    AppDirs.overrideRootForTesting(root2.path);
    final lib2 = await SongLibrary.forApp();
    // 同名但内容不同的本机歌
    await lib2.addBytes(name: 'a.mid', bytes: <int>[9, 9, 9]);
    // 同内容（同 midiHash）的本机指法：本地不同的 finger
    final localSong = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 240, 720],
    ]);
    HandAssigner.assign(localSong, splitKey: 60);
    localSong.notes.first.finger = exportedFinger == 1 ? 2 : 1;
    final localFile = File('${root2.path}/loc.mid');
    await localFile.writeAsBytes(<int>[1, 2, 3, 4]);
    final store2 = await HandDataStore.forApp();
    await store2.save(localSong, localFile.path, origin: 'user');
  }

  test('合并模式：同名不同内容都保留；指法保留本机', () async {
    final (bytes, exportedFinger) = await exportFromPc();
    await seedPhoneSide(exportedFinger);
    final lib2 = await SongLibrary.forApp();
    final res = await DataPackage.importBytes(bytes);
    expect(res.songsAdded, 1);
    expect(res.handsSkipped, 1);
    expect((await lib2.list()).where((s) => s.name == 'a.mid').length, 2);
  });

  test('覆盖模式：替换本机同名歌 + 覆盖同 midiHash 的指法', () async {
    final (bytes, exportedFinger) = await exportFromPc();
    await seedPhoneSide(exportedFinger);
    final lib2 = await SongLibrary.forApp();
    final store2 = await HandDataStore.forApp();
    final res =
        await DataPackage.importBytes(bytes, mode: ImportMode.overwrite);
    expect(res.handsOverwritten, 1);
    expect(res.songsReplaced, 1);
    expect((await lib2.list()).where((s) => s.name == 'a.mid').length, 1);

    final imported = (await lib2.list()).firstWhere((s) => s.name == 'a.mid');
    final songCheck = buildSong(<List<int>>[
      <int>[60, 0, 480],
      <int>[64, 240, 720],
    ]);
    HandAssigner.assign(songCheck, splitKey: 60);
    final hit = await store2.load(songCheck, lib2.filePathFor(imported));
    expect(hit, isNotNull);
    expect(hit![songCheck.notes.first.id]!.finger, exportedFinger);
  });
}
