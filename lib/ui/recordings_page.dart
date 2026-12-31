import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../core/midi/smf_types.dart';
import '../core/song_loader.dart';
import 'motion.dart';
import 'player_screen.dart';
import 'recording_page.dart';
import 'android_files.dart';

/// Android「我的录制」：列出 Android/data/<pkg>/files/recordings 里的 MIDI，
/// 可随时播放、删除、分享。
class RecordingsPage extends StatefulWidget {
  const RecordingsPage({super.key});

  @override
  State<RecordingsPage> createState() => _RecordingsPageState();
}

class _RecFile {
  _RecFile(this.path, this.size, this.modified);

  final String path;
  final int size;
  final DateTime modified;

  String get name => path.split(Platform.pathSeparator).last;
}

class _RecordingsPageState extends State<RecordingsPage> {
  List<_RecFile> _files = <_RecFile>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    String? dir;
    final list = <_RecFile>[];
    try {
      dir = await AndroidFileChannel.recordingsDir();
      if (dir != null) {
        final d = Directory(dir);
        if (d.existsSync()) {
          for (final f in d.listSync()) {
            if (f is! File) continue;
            final low = f.path.toLowerCase();
            if (!low.endsWith('.mid') && !low.endsWith('.midi')) continue;
            final st = f.statSync();
            list.add(_RecFile(f.path, st.size, st.modified));
          }
        }
      }
    } catch (_) {}
    list.sort((a, b) => b.modified.compareTo(a.modified));
    if (!mounted) return;
    setState(() {
      _files = list;
      _loading = false;
    });
  }

  String _fmtSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }

  String _fmtDate(DateTime t) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}-${two(t.month)}-${two(t.day)} ${two(t.hour)}:${two(t.minute)}';
  }

  Future<void> _play(_RecFile r) async {
    try {
      final bytes = await File(r.path).readAsBytes();
      final song = await loadSongAsync(bytes);
      if (!mounted) return;
      await Navigator.of(context).push(
        sharedAxisRoute<void>(
            builder: (_) => PlayerScreen(song: song, sourcePath: r.path)),
      );
      _refresh();
    } on MidiFormatException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('解析失败：${e.message}')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('读取失败：$e')));
    }
  }

  Future<void> _share(_RecFile r) async {
    final ok = await AndroidFileChannel.shareFile(r.path);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('分享失败')));
    }
  }

  Future<void> _delete(_RecFile r) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这条录制？'),
        content: Text(r.name),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      File(r.path).deleteSync();
    } catch (_) {}
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('我的录制'),
        actions: [
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh_rounded),
            onPressed: _refresh,
          ),
          IconButton(
            tooltip: '录制 MIDI',
            icon: Icon(Icons.fiber_manual_record_rounded, color: scheme.error),
            onPressed: () async {
              await Navigator.of(context).push(
                sharedAxisRoute<void>(builder: (_) => const RecordingPage()),
              );
              _refresh();
            },
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _files.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '还没有录制。\n点右上角 ● 录制 MIDI，录完会保存在这里。',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                  itemCount: _files.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 4),
                  itemBuilder: (ctx, i) {
                    final r = _files[i];
                    return ListTile(
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                      leading: CircleAvatar(
                        backgroundColor: scheme.secondaryContainer,
                        child: Icon(Icons.piano_rounded,
                            color: scheme.onSecondaryContainer),
                      ),
                      title: Text(r.name,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle:
                          Text('${_fmtDate(r.modified)} · ${_fmtSize(r.size)}'),
                      onTap: () => _play(r),
                      trailing: PopupMenuButton<String>(
                        tooltip: '更多',
                        onSelected: (v) {
                          if (v == 'share') _share(r);
                          if (v == 'delete') _delete(r);
                        },
                        itemBuilder: (_) => const <PopupMenuEntry<String>>[
                          PopupMenuItem<String>(
                            value: 'share',
                            child: Text('分享'),
                          ),
                          PopupMenuItem<String>(
                            value: 'delete',
                            child: Text('删除'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}
