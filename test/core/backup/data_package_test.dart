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
}
