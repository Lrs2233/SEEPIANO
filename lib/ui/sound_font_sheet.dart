import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/settings.dart';
import '../audio/builtin_soundfont.dart';
import '../audio/native_audio_engine.dart';
import 'file_pick.dart';

/// 弹出"音色 / SF2"底部弹层。
Future<void> showSoundFontSheet(
  BuildContext context, {
  NativeAudioEngine? engine,
  required SettingsController settings,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => SoundFontSheet(engine: engine, settings: settings),
  );
}

/// 音色 / SF2 管理：选择 SF2 文件、历史 SF2 快速切换、preset(bank/program) 列表、
/// 回到内置钢琴（FreePats Upright Piano KW Small，CC0）。
class SoundFontSheet extends StatefulWidget {
  const SoundFontSheet(
      {super.key, required this.engine, required this.settings});

  final NativeAudioEngine? engine;
  final SettingsController settings;

  @override
  State<SoundFontSheet> createState() => _SoundFontSheetState();
}

class _SoundFontSheetState extends State<SoundFontSheet> {
  List<PresetInfo> _presets = const <PresetInfo>[];
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refreshPresets();
  }

  void _refreshPresets() {
    final engine = widget.engine;
    if (engine == null) return;
    _presets = engine.hasFont ? engine.presets() : const <PresetInfo>[];
  }

  Future<void> _pickSf2() async {
    final path = await pickFileViaUI(context,
        title: '选择 SF2 音色文件', extensions: const <String>['sf2']);
    if (path == null || !mounted) return;
    await _loadSf2Path(path);
  }

  /// 加载任意路径的 SF2（选择文件 / 点历史项 共用）；成功则记入历史。
  Future<void> _loadSf2Path(String path) async {
    final engine = widget.engine;
    if (engine == null) return;
    int fileSize;
    try {
      fileSize = await File(path).length();
    } catch (_) {
      if (mounted) setState(() => _error = '文件不存在或无法读取：$path');
      return;
    }
    if (!mounted) return;
    const maxBytes = 3758096384; // 3.5 GiB
    if (fileSize > maxBytes) {
      final mb = (fileSize / 1024 / 1024).round();
      setState(() {
        _busy = false;
        _error = '该 SF2 约 $mb MB，超过当前引擎的安全上限（3.5 GB）。\n'
            'TSF 会把整个采样库读入内存并转成 float（约 2 倍内存），更大的音源需要流式引擎支持。';
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final rc = await engine.loadSf2InBackground(path);
    if (!mounted) return;
    if (rc > 0) {
      engine.selectPreset(0);
      final presets = engine.presets();
      final cur = widget.settings.value;
      final history = <String>[
        path,
        ...cur.sf2History.where((p) => p != path),
      ];
      widget.settings.update(cur.copyWith(
        sf2Path: path,
        sf2Preset: 0,
        sf2History: history.take(8).toList(),
      ));
      setState(() {
        _presets = presets;
        _busy = false;
        _error = null;
      });
    } else {
      setState(() {
        _busy = false;
        _error = '无法加载 SF2 文件：$path\n（格式无效、文件损坏或不是合法的 SoundFont）';
      });
    }
  }

  void _selectPreset(PresetInfo p) {
    final engine = widget.engine;
    if (engine == null) return;
    engine.selectPreset(p.index);
    widget.settings.update(widget.settings.value.copyWith(sf2Preset: p.index));
    setState(() {});
  }

  /// 回到内置钢琴音色（清空自定义 sf2Path 并用 asset 里的 CC0 SF2 重新加载）。
  Future<void> _useBuiltin() async {
    final engine = widget.engine;
    if (engine == null) return;
    widget.settings
        .update(widget.settings.value.copyWith(sf2Path: '', sf2Preset: 0));
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final path = await ensureBuiltinSf2File();
      final rc = await engine.loadSf2InBackground(path);
      if (!mounted) return;
      if (rc > 0) engine.selectPreset(0);
      setState(() {
        _busy = false;
        _presets = engine.hasFont ? engine.presets() : const <PresetInfo>[];
        _error = rc > 0 ? null : '内置钢琴音色加载失败';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '内置钢琴音色加载失败';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final engine = widget.engine;
    final hasFont = engine?.hasFont ?? false;
    final selected = widget.settings.value.sf2Preset;
    final path = widget.settings.value.sf2Path;
    final history = widget.settings.value.sf2History;
    final currentLabel = path.isEmpty
        ? '内置钢琴（Upright Piano KW Small）'
        : '${path.split(Platform.pathSeparator).last} · preset $selected';

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: SizedBox(
          height: 560,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Icon(Icons.library_music_rounded, color: scheme.primary),
                  const SizedBox(width: 8),
                  Text('音色（SoundFont）', style: text.titleMedium),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                engine == null
                    ? '当前环境未找到原生音频引擎（开发/测试模式），无法加载音色。'
                    : hasFont
                        ? '当前：$currentLabel'
                        : '当前：占位音色（未加载 SF2）',
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                children: [
                  FilledButton.icon(
                    key: const Key('pickSf2Button'),
                    onPressed: engine == null || _busy ? null : _pickSf2,
                    icon: const Icon(Icons.folder_open_rounded),
                    label: const Text('选择 SF2 文件…'),
                  ),
                  if (hasFont && path.isNotEmpty)
                    OutlinedButton(
                      key: const Key('usePlaceholderButton'),
                      onPressed: _busy ? null : _useBuiltin,
                      child: const Text('内置钢琴（默认）'),
                    ),
                ],
              ),
              if (_busy) ...[
                const SizedBox(height: 10),
                const LinearProgressIndicator(),
              ],
              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    _error!,
                    style: text.bodySmall
                        ?.copyWith(color: scheme.onErrorContainer),
                  ),
                ),
              ],
              if (history.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('用过的 SF2', style: text.labelLarge),
                for (final p in history.take(4))
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      p.split(Platform.pathSeparator).last,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: p == path
                        ? Icon(Icons.check_rounded, color: scheme.primary)
                        : null,
                    onTap: _busy ? null : () => _loadSf2Path(p),
                  ),
              ],
              const SizedBox(height: 10),
              if (_presets.isNotEmpty)
                Expanded(
                  child: ListView.builder(
                    itemCount: _presets.length,
                    itemBuilder: (context, i) {
                      final p = _presets[i];
                      final isSel = p.index == selected;
                      return ListTile(
                        dense: true,
                        selected: isSel,
                        selectedTileColor: scheme.secondaryContainer,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12)),
                        title: Text(p.name.isEmpty ? '(未命名)' : p.name),
                        subtitle: Text('bank ${p.bank} · program ${p.program}'),
                        trailing: isSel
                            ? Icon(Icons.check_rounded, color: scheme.primary)
                            : null,
                        onTap: () => _selectPreset(p),
                      );
                    },
                  ),
                )
              else if (engine != null && !hasFont)
                Expanded(
                  child: Center(
                    child: Text(
                      '尚未导入 SF2：正在使用占位音色。\n选择 .sf2 文件后可在此切换 preset/bank。',
                      textAlign: TextAlign.center,
                      style: text.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                )
              else
                const Spacer(),
            ],
          ),
        ),
      ),
    );
  }
}
