import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../app/settings.dart';
import '../core/demo/demo_song.dart';
import '../core/document/song.dart';
import '../core/hand_assign/hand_data_store.dart';
import '../core/library/song_library.dart';
import '../core/midi/smf_types.dart';
import '../core/song_loader.dart';
import 'file_pick.dart';
import 'backdrop_view.dart';
import 'google_shapes.dart';
import 'motion.dart';
import 'recordings_page.dart';
import 'player_screen.dart';
import 'settings_page.dart';

/// 首页：曲库 / 最近播放 + 打开 MIDI / 演示曲。
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  List<LibrarySong> _songs = const <LibrarySong>[];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    List<LibrarySong> songs = const <LibrarySong>[];
    try {
      final lib = await SongLibrary.forApp();
      songs = await lib.list();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _songs = songs);
  }

  Future<void> _openMidi() async {
    final path = await pickFileViaUI(context,
        title: '选择 MIDI 文件', extensions: const <String>['mid', 'midi']);
    if (path == null || !mounted) return;
    await _openPath(path);
  }

  Future<void> _openPath(String path) async {
    if (!mounted) return;
    final settings = SettingsScope.of(context);
    try {
      final bytes = await File(path).readAsBytes();
      final song = await loadSongAsync(bytes);
      if (!mounted) return;

      // 复制进曲库（app 管理的副本）；曲库原文件不动。
      final lib = await SongLibrary.forApp();
      final entry = await lib.addBytes(name: p.basename(path), bytes: bytes);
      final libPath = lib.filePathFor(entry);

      // 旧版 <原路径>.hands.json → 迁移进 handData（读一次后删旧文件）
      try {
        final store = await HandDataStore.forApp();
        await store.migrateLegacyFor(song, path, libPath);
      } catch (_) {}

      // 记入"最近播放"（去重、新的在前、最多 8 条）。
      final recent = <String>[
        libPath,
        ...settings.value.recentMidis.where((e) => e != libPath && e != path),
      ];
      await settings.update(
          settings.value.copyWith(recentMidis: recent.take(8).toList()));
      if (!mounted) return;
      await Navigator.of(context).push(
        sharedAxisRoute<void>(
            builder: (_) => PlayerScreen(song: song, sourcePath: libPath)),
      );
      await _reload();
    } on MidiFormatException catch (e) {
      if (!mounted) return;
      _showError('MIDI 解析失败', e.message);
    } on FileSystemException catch (e) {
      if (!mounted) return;
      _showError('读取文件失败', e.message);
    }
  }

  Future<void> _openLibrarySong(LibrarySong s) async {
    final lib = await SongLibrary.forApp();
    await _openPath(lib.filePathFor(s));
  }

  void _openDemo(BuildContext context) {
    final Song song = buildDemoSong();
    Navigator.of(context).push(
      sharedAxisRoute<void>(builder: (_) => PlayerScreen(song: song)),
    );
  }

  void _showError(String title, String message) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('好'),
          ),
        ],
      ),
    );
  }

  String _fileName(String path) {
    final i = path.lastIndexOf(Platform.pathSeparator);
    return i < 0 ? path : path.substring(i + 1);
  }

  /// 从曲库移除：只删 app 自己的副本 + 该歌的最近记录，绝不动用户的原始音乐文件。
  Future<void> _removeLibrarySong(LibrarySong s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('从曲库移除？'),
        content: Text('《${s.name}》将不再显示在曲库里。\n\n只删除软件里的副本，不会动你的原始音乐文件。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final settings = SettingsScope.of(context);
    try {
      final lib = await SongLibrary.forApp();
      final path = lib.filePathFor(s);
      await lib.remove(s.id);
      final recent =
          settings.value.recentMidis.where((e) => e != path).toList();
      if (recent.length != settings.value.recentMidis.length) {
        await settings.update(settings.value.copyWith(recentMidis: recent));
      }
    } catch (_) {}
    await _reload();
  }

  Future<void> _removeRecent(String path) async {
    final settings = SettingsScope.of(context);
    final recent = settings.value.recentMidis.where((e) => e != path).toList();
    await settings.update(settings.value.copyWith(recentMidis: recent));
  }

  Widget _removeButton({
    required Key key,
    required String tooltip,
    required VoidCallback onPressed,
  }) {
    return IconButton(
      key: key,
      tooltip: tooltip,
      icon: const Icon(Icons.close_rounded, size: 20),
      visualDensity: VisualDensity.compact,
      onPressed: onPressed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final settings = SettingsScope.of(context).value;
    final recent = settings.recentMidis;
    final nameCounts = <String, int>{};
    for (final s in _songs) {
      nameCounts[s.name] = (nameCounts[s.name] ?? 0) + 1;
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('SEEPIANO'),
        actions: [
          IconButton(
            key: const Key('settingsButton'),
            tooltip: '设置',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () async {
              await Navigator.of(context).push(
                sharedAxisRoute<void>(builder: (_) => const SettingsPage()),
              );
              _reload(); // 数据包导入后刷新曲库
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          Positioned.fill(
            child: settings.homeBackdrop.enabled
                ? BackdropView(config: settings.homeBackdrop)
                : const GoogleShapesBackground(),
          ),
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                child: Column(
                  children: [
                    Expanded(
                      child: ListView(
                        key: const ValueKey<String>('recent'),
                        padding: EdgeInsets.zero,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                            child: Text(
                              '曲库',
                              style: text.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          if (_songs.isEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                              child: Text(
                                '还没有歌曲。点「打开 MIDI」添加，或到 设置 → 数据与备份 导入数据包。',
                                style: text.bodySmall
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            )
                          else
                            for (final s in _songs)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Material(
                                  color: scheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(20),
                                  child: ListTile(
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    leading: Icon(Icons.library_music_rounded,
                                        color: scheme.primary),
                                    title: Text(
                                      s.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.titleMedium,
                                    ),
                                    subtitle: (nameCounts[s.name] ?? 0) > 1
                                        ? Text(
                                            '同名另一版本 · #${s.id.substring(0, 6)}')
                                        : null,
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _removeButton(
                                          key: ValueKey<String>(
                                              'removeSong_${s.id}'),
                                          tooltip: '从曲库移除',
                                          onPressed: () =>
                                              _removeLibrarySong(s),
                                        ),
                                        const Icon(Icons.chevron_right_rounded),
                                      ],
                                    ),
                                    onTap: () => _openLibrarySong(s),
                                  ),
                                ),
                              ),
                          if (recent.isNotEmpty) ...[
                            const SizedBox(height: 18),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                              child: Text(
                                '最近播放',
                                style: text.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            for (final path in recent)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Material(
                                  color: scheme.surfaceContainerHigh,
                                  borderRadius: BorderRadius.circular(20),
                                  child: ListTile(
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    leading: Icon(Icons.music_note_rounded,
                                        color: scheme.primary),
                                    title: Text(
                                      _fileName(path),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.titleMedium,
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        _removeButton(
                                          key: ValueKey<String>(
                                              'removeRecent_$path'),
                                          tooltip: '从最近播放移除',
                                          onPressed: () => _removeRecent(path),
                                        ),
                                        const Icon(Icons.chevron_right_rounded),
                                      ],
                                    ),
                                    onTap: () => _openPath(path),
                                  ),
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton.icon(
                            key: const Key('openMidiButton'),
                            onPressed: _openMidi,
                            icon: const Icon(Icons.folder_open_rounded),
                            label: const Text('打开 MIDI'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const Key('demoButton'),
                            onPressed: () => _openDemo(context),
                            icon: const Icon(Icons.music_note_rounded),
                            label: const Text('播放演示曲'),
                          ),
                        ),
                      ],
                    ),
                    if (Platform.isAndroid) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          key: const Key('recordingsButton'),
                          onPressed: () => Navigator.of(context).push(
                            sharedAxisRoute<void>(
                                builder: (_) => const RecordingsPage()),
                          ),
                          icon: const Icon(Icons.library_music_rounded),
                          label: const Text('我的录制'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
