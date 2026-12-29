/// 纯 Dart 文件浏览器：用于选择 .mid/.midi 或 .sf2 文件。
///
/// 替代原生 file_picker 插件——不依赖 Windows 开发者模式符号链接。
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'file_drop.dart';

/// 拖入的文件路径是否属于允许的格式（按扩展名，不区分大小写）。
bool dropPathAccepted(String path, List<String> extensions) {
  final lower = path.toLowerCase();
  for (final ext in extensions) {
    if (lower.endsWith('.${ext.toLowerCase()}')) return true;
  }
  return false;
}

/// 返回选中文件的绝对路径（cancel 时返回 null）。
class MidiFileBrowserPage extends StatefulWidget {
  const MidiFileBrowserPage({
    super.key,
    this.startDirectory,
    this.extensions = const <String>['mid', 'midi'],
    this.title = '选择 MIDI 文件',
  });

  final String? startDirectory;

  /// 允许的扩展名（小写，不带点）。
  final List<String> extensions;

  final String title;

  @override
  State<MidiFileBrowserPage> createState() => _MidiFileBrowserPageState();
}

class _MidiFileBrowserPageState extends State<MidiFileBrowserPage> {
  late Directory _dir;
  List<FileSystemEntity> _entries = const <FileSystemEntity>[];
  String? _error;
  List<String> _drives = const <String>[];

  @override
  void initState() {
    super.initState();
    _drives = _listDrives();
    _dir = Directory(widget.startDirectory ?? _defaultStart());
    _load();
    FileDropChannel.install(_handleDrop);
  }

  @override
  void dispose() {
    FileDropChannel.uninstall(_handleDrop);
    super.dispose();
  }

  /// 外部拖入文件：格式符合 → 直接导入（返回路径）；不符合 → 提示无效。
  bool _handleDrop(List<String> paths) {
    if (paths.isEmpty) return true;
    final accepted = <String>[];
    final rejected = <String>[];
    for (final p in paths) {
      if (_isAllowed(p)) {
        accepted.add(p);
      } else {
        rejected.add(p);
      }
    }
    if (accepted.isEmpty) {
      final names = rejected.take(3).map(_baseName).join('、');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '无法导入：格式不支持（$names）\n此页面仅接受 .${widget.extensions.join(' / .')}',
          ),
        ),
      );
      return true;
    }
    Navigator.of(context).pop(accepted.first);
    return true;
  }

  String _baseName(String p) {
    final i = p.lastIndexOf(Platform.pathSeparator);
    return i < 0 ? p : p.substring(i + 1);
  }

  /// Windows：A..Z 存在即列出（C:\、D:\ …）；其它平台返回空。
  static List<String> _listDrives() {
    if (!Platform.isWindows) return const <String>[];
    final out = <String>[];
    for (var c = 65; c <= 90; c++) {
      final p = '${String.fromCharCode(c)}:\\';
      try {
        if (Directory(p).existsSync()) out.add(p);
      } catch (_) {}
    }
    return out;
  }

  static String _defaultStart() {
    final env = Platform.environment;
    final home = env['USERPROFILE'] ?? env['HOME'] ?? Directory.current.path;
    final sep = Platform.pathSeparator;
    for (final sub in <String>['Music', 'Desktop', 'Downloads', 'Documents']) {
      final p = '$home$sep$sub';
      if (Directory(p).existsSync()) return p;
    }
    return home;
  }

  bool _isAllowed(String path) => dropPathAccepted(path, widget.extensions);

  void _load() {
    try {
      final list = <FileSystemEntity>[];
      for (final e in _dir.listSync(followLinks: false)) {
        if (e is Directory) {
          list.add(e);
        } else if (e is File && _isAllowed(e.path)) {
          list.add(e);
        }
      }
      list.sort((a, b) {
        final aDir = a is Directory;
        final bDir = b is Directory;
        if (aDir != bDir) return aDir ? -1 : 1;
        return _nameOf(a).toLowerCase().compareTo(_nameOf(b).toLowerCase());
      });
      setState(() {
        _entries = list;
        _error = null;
      });
    } on FileSystemException catch (e) {
      setState(() {
        _entries = const <FileSystemEntity>[];
        _error = e.message;
      });
    }
  }

  String _nameOf(FileSystemEntity e) {
    final p = e.path;
    final i = p.lastIndexOf(Platform.pathSeparator);
    return i < 0 ? p : p.substring(i + 1);
  }

  void _enter(Directory dir) {
    setState(() {
      _dir = dir;
      _entries = const <FileSystemEntity>[];
    });
    _load();
  }

  void _goUp() {
    final parent = _dir.parent;
    if (parent.path == _dir.path) return;
    _enter(parent);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          IconButton(
            tooltip: '上一级',
            icon: const Icon(Icons.arrow_upward),
            onPressed: _goUp,
          ),
        ],
      ),
      body: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child:
                Text(_dir.path, style: Theme.of(context).textTheme.bodySmall),
          ),
          if (_drives.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
              child: Row(
                children: [
                  Text('磁盘：', style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      children: [
                        for (final d in _drives)
                          ChoiceChip(
                            label: Text(d.substring(0, 2)),
                            selected: _dir.path
                                .toUpperCase()
                                .startsWith(d.substring(0, 2)),
                            onSelected: (_) => _enter(Directory(d)),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _error != null
                ? Center(child: Text('无法读取目录：$_error'))
                : _entries.isEmpty
                    ? Center(
                        child: Text(
                          '此目录下没有可用的文件（.${widget.extensions.join(' / .')}）',
                        ),
                      )
                    : ListView.builder(
                        itemCount: _entries.length,
                        itemBuilder: (context, i) {
                          final e = _entries[i];
                          final isDir = e is Directory;
                          return ListTile(
                            leading:
                                Icon(isDir ? Icons.folder : Icons.audiotrack),
                            title: Text(_nameOf(e)),
                            onTap: () {
                              if (isDir) {
                                _enter(e);
                              } else {
                                Navigator.of(context).pop(e.path);
                              }
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
