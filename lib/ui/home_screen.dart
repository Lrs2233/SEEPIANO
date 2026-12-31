import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app/settings.dart';
import '../core/demo/demo_song.dart';
import '../core/document/song.dart';
import '../core/midi/smf_types.dart';
import '../core/song_loader.dart';
import 'file_pick.dart';
import 'backdrop_view.dart';
import 'google_shapes.dart';
import 'motion.dart';
import 'recordings_page.dart';
import 'player_screen.dart';
import 'settings_page.dart';

/// 首页：最近播放（主体视觉位） + 打开 MIDI / 演示曲。
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  Future<void> _openMidi(BuildContext context) async {
    final path = await pickFileViaUI(context,
        title: '选择 MIDI 文件', extensions: const <String>['mid', 'midi']);
    if (path == null || !context.mounted) return;
    await _openPath(context, path);
  }

  Future<void> _openPath(BuildContext context, String path) async {
    if (!context.mounted) return;
    final settings = SettingsScope.of(context);
    try {
      final bytes = await File(path).readAsBytes();
      final song = await loadSongAsync(bytes);
      if (!context.mounted) return;
      // 记入"最近播放"（去重、新的在前、最多 8 条）。
      final recent = <String>[
        path,
        ...settings.value.recentMidis.where((p) => p != path),
      ];
      await settings.update(
          settings.value.copyWith(recentMidis: recent.take(8).toList()));
      if (!context.mounted) return;
      await Navigator.of(context).push(
        sharedAxisRoute<void>(
            builder: (_) => PlayerScreen(song: song, sourcePath: path)),
      );
    } on MidiFormatException catch (e) {
      if (!context.mounted) return;
      _showError(context, 'MIDI 解析失败', e.message);
    } on FileSystemException catch (e) {
      if (!context.mounted) return;
      _showError(context, '读取文件失败', e.message);
    }
  }

  static const String _builtinSongAsset = 'assets/songs/otoha_nihon_fukei.mid';

  /// 打开内置曲目（触手猴《少女所见的日本原风景》，打包在 asset 里）。
  Future<void> _openBuiltin(BuildContext context) async {
    if (!context.mounted) return;
    try {
      final data = await rootBundle.load(_builtinSongAsset);
      final bytes =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      final song = await loadSongAsync(bytes);
      if (!context.mounted) return;
      await Navigator.of(context).push(
        sharedAxisRoute<void>(builder: (_) => PlayerScreen(song: song)),
      );
    } catch (e) {
      if (!context.mounted) return;
      _showError(context, '内置曲目加载失败', '$e');
    }
  }

  void _openDemo(BuildContext context) {
    final Song song = buildDemoSong();
    Navigator.of(context).push(
      sharedAxisRoute<void>(builder: (_) => PlayerScreen(song: song)),
    );
  }

  void _showError(BuildContext context, String title, String message) {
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

  String _fileName(String p) {
    final i = p.lastIndexOf(Platform.pathSeparator);
    return i < 0 ? p : p.substring(i + 1);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final settings = SettingsScope.of(context).value;
    final recent = settings.recentMidis;
    return Scaffold(
      appBar: AppBar(
        title: const Text('SEEPIANO'),
        actions: [
          IconButton(
            key: const Key('settingsButton'),
            tooltip: '设置',
            icon: const Icon(Icons.tune_rounded),
            onPressed: () => Navigator.of(context).push(
              sharedAxisRoute<void>(builder: (_) => const SettingsPage()),
            ),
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
                              '曲目',
                              style: text.headlineSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Material(
                              color: scheme.surfaceContainerHigh,
                              borderRadius: BorderRadius.circular(20),
                              child: ListTile(
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                leading: Icon(Icons.auto_awesome_rounded,
                                    color: scheme.primary),
                                title: Text(
                                  '少女所见的日本原风景',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: text.titleMedium,
                                ),
                                subtitle: const Text('触手猴 · 自带曲目'),
                                trailing:
                                    const Icon(Icons.chevron_right_rounded),
                                onTap: () => _openBuiltin(context),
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
                            for (final p in recent)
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
                                      _fileName(p),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: text.titleMedium,
                                    ),
                                    trailing:
                                        const Icon(Icons.chevron_right_rounded),
                                    onTap: () => _openPath(context, p),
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
                            onPressed: () => _openMidi(context),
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
