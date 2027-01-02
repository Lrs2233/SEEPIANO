import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../app/backdrop.dart';
import '../app/settings.dart';
import '../core/backup/data_package.dart';
import '../render/appearance.dart';
import '../render/hand_kinematics.dart';
import 'about_page.dart';
import 'backdrop_editor.dart';
import 'file_pick.dart';
import 'hand3d_holo_controls.dart';
import '../app/app_dirs.dart';
import 'android_files.dart';
import 'motion.dart';
import 'theme/app_theme.dart';

/// 设置页：配色（Material You 多套种子配色）、主题模式、下落速度。
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = SettingsScope.of(context);
    final v = controller.value;
    final text = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            children: [
              Text('配色方案', style: text.titleMedium),
              const SizedBox(height: 14),
              Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  for (var i = 0; i < kPaletteSeeds.length; i++)
                    _PaletteSwatch(
                      index: i,
                      selected: v.seedIndex == i,
                      onTap: () => controller
                          .update(v.copyWith(seedIndex: i, seedChosen: true)),
                    ),
                ],
              ),
              const SizedBox(height: 28),
              Text('主题模式', style: text.titleMedium),
              const SizedBox(height: 10),
              SegmentedButton<int>(
                showSelectedIcon: false,
                segments: const <ButtonSegment<int>>[
                  ButtonSegment<int>(
                    value: 0,
                    label: Text('跟随系统'),
                    icon: Icon(Icons.brightness_auto_rounded),
                  ),
                  ButtonSegment<int>(
                    value: 1,
                    label: Text('浅色'),
                    icon: Icon(Icons.light_mode_rounded),
                  ),
                  ButtonSegment<int>(
                    value: 2,
                    label: Text('深色'),
                    icon: Icon(Icons.dark_mode_rounded),
                  ),
                ],
                selected: <int>{v.themeModeIndex},
                onSelectionChanged: (s) =>
                    controller.update(v.copyWith(themeModeIndex: s.first)),
              ),
              const SizedBox(height: 28),
              Row(
                children: [
                  Expanded(child: Text('下落速度', style: text.titleMedium)),
                  Text(
                    '${v.pixelsPerSecond.round()} px/s',
                    style: text.bodyMedium
                        ?.copyWith(fontFeatures: kTabularFigures),
                  ),
                ],
              ),
              Slider(
                key: const Key('speedSlider'),
                value: v.pixelsPerSecond.clamp(50.0, 400.0).toDouble(),
                min: 50,
                max: 400,
                divisions: 35,
                onChanged: (x) => controller.update(
                  v.copyWith(pixelsPerSecond: (x / 10).roundToDouble() * 10),
                ),
              ),
              const SizedBox(height: 28),
              Text('音符外观', style: text.titleMedium),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('光晕特效'),
                value: v.appearance.glow,
                onChanged: (x) => controller.update(
                  v.copyWith(appearance: v.appearance.copyWith(glow: x)),
                ),
              ),
              Row(
                children: [
                  Text('光晕强度', style: text.bodyMedium),
                  Expanded(
                    child: Slider(
                      key: const Key('glowStrengthSlider'),
                      value:
                          v.appearance.glowStrength.clamp(0.5, 3.0).toDouble(),
                      min: 0.5,
                      max: 3.0,
                      divisions: 25,
                      label: '${v.appearance.glowStrength.toStringAsFixed(2)}×',
                      onChanged: (x) => controller.update(
                        v.copyWith(
                          appearance: v.appearance
                              .copyWith(glowStrength: (x * 20).round() / 20),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 46,
                    child: Text(
                      '${v.appearance.glowStrength.toStringAsFixed(2)}×',
                      textAlign: TextAlign.right,
                      style: text.bodySmall,
                    ),
                  ),
                ],
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('性能不足自动降级特效'),
                value: v.appearance.autoDegrade,
                onChanged: (x) => controller.update(
                  v.copyWith(appearance: v.appearance.copyWith(autoDegrade: x)),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      v.appearance.imagePath.isEmpty
                          ? '音符块图片填充：未设置'
                          : '音符块图片填充：${v.appearance.imagePath.split(Platform.pathSeparator).last}',
                      style: text.bodyMedium,
                    ),
                  ),
                  TextButton(
                    key: const Key('pickFillImageButton'),
                    onPressed: () => _pickFillImage(context, controller),
                    child: const Text('选择图片…'),
                  ),
                  if (v.appearance.imagePath.isNotEmpty)
                    TextButton(
                      onPressed: () => controller.update(
                        v.copyWith(
                          appearance: v.appearance.copyWith(imagePath: ''),
                        ),
                      ),
                      child: const Text('清除'),
                    ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '配色规则（按手 / 轨道 / 音高范围，先匹配先生效）',
                      style: text.bodyMedium,
                    ),
                  ),
                  TextButton(
                    key: const Key('addRuleButton'),
                    onPressed: () => _addRule(context, controller),
                    child: const Text('添加规则'),
                  ),
                ],
              ),
              for (var i = 0; i < v.appearance.rules.length; i++)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: Color(v.appearance.rules[i].color),
                      borderRadius: BorderRadius.circular(6),
                    ),
                  ),
                  title: Text(v.appearance.rules[i].describe()),
                  trailing: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () {
                      final rules = <NoteColorRule>[...v.appearance.rules]
                        ..removeAt(i);
                      controller.update(
                        v.copyWith(
                          appearance: v.appearance.copyWith(rules: rules),
                        ),
                      );
                    },
                  ),
                ),
              const SizedBox(height: 28),
              Text('指法与 3D 虚拟双手', style: text.titleMedium),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('开启指法'),
                value: v.showFingering,
                onChanged: (x) =>
                    controller.update(v.copyWith(showFingering: x)),
              ),
              SwitchListTile(
                key: const Key('showHands3dSwitch'),
                contentPadding: EdgeInsets.zero,
                title: const Text('开启 3D 虚拟双手'),
                subtitle: const Text('仅在播放/练习模式显示，关闭时不占用性能'),
                value: v.showHands3d,
                onChanged: (x) => controller.update(v.copyWith(showHands3d: x)),
              ),
              if (v.showHands3d) ...[
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  key: const Key('hand3dStyleSegment'),
                  segments: [
                    for (final s in Hand3dStyle.values)
                      ButtonSegment<int>(value: s.code, label: Text(s.label)),
                  ],
                  selected: <int>{v.hand3dStyle.clamp(0, 1)},
                  onSelectionChanged: (sel) =>
                      controller.update(v.copyWith(hand3dStyle: sel.first)),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('双手不透明度', style: text.bodyMedium),
                    Expanded(
                      child: Slider(
                        key: const Key('hand3dOpacitySlider'),
                        value: v.hand3dOpacity.clamp(0.20, 1.0),
                        min: 0.20,
                        max: 1.0,
                        divisions: 16,
                        label: '${(v.hand3dOpacity * 100).round()}%',
                        onChanged: (x) =>
                            controller.update(v.copyWith(hand3dOpacity: x)),
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${(v.hand3dOpacity * 100).round()}%',
                        textAlign: TextAlign.end,
                        style: text.labelLarge
                            ?.copyWith(fontFeatures: kTabularFigures),
                      ),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('显示左手'),
                  value: v.hand3dShowLeft,
                  onChanged: (x) =>
                      controller.update(v.copyWith(hand3dShowLeft: x)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('显示右手'),
                  value: v.hand3dShowRight,
                  onChanged: (x) =>
                      controller.update(v.copyWith(hand3dShowRight: x)),
                ),
                if (v.hand3dStyle == 1)
                  Hand3dHoloControls(settings: controller),
              ],
              const SizedBox(height: 28),
              Text('背景图片', style: text.titleMedium),
              _BackdropSetting(
                label: '开始页面背景',
                path: v.homeBackdrop.path,
                onPick: () => _pickBackdrop(context, controller, true),
                onClear: v.homeBackdrop.enabled
                    ? () => controller.update(
                        v.copyWith(homeBackdrop: const BackdropConfig()))
                    : null,
              ),
              _BackdropSetting(
                label: '播放页面背景',
                path: v.playerBackdrop.path,
                onPick: () => _pickBackdrop(context, controller, false),
                onClear: v.playerBackdrop.enabled
                    ? () => controller.update(
                        v.copyWith(playerBackdrop: const BackdropConfig()))
                    : null,
              ),
              const SizedBox(height: 28),
              Text('数据与备份', style: text.titleMedium),
              ListTile(
                key: const Key('exportDataPackage'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.upload_file_rounded),
                title: const Text('导出数据包'),
                subtitle: const Text('歌曲 + 指法 + 设置（zip，不含音源与录制）'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _exportDataPackage(context, controller),
              ),
              ListTile(
                key: const Key('importDataPackage'),
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.download_rounded),
                title: const Text('导入数据包'),
                subtitle: const Text('只新增：已存在的歌曲/指法会跳过，不覆盖本机数据'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => _importDataPackage(context, controller),
              ),
              const SizedBox(height: 24),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('关于'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => Navigator.of(context).push(
                  sharedAxisRoute<void>(builder: (_) => const AboutPage()),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportDataPackage(
      BuildContext context, SettingsController controller) async {
    try {
      final bytes = await DataPackage.exportBytes(settings: controller.value);
      final t = DateTime.now();
      String two(int v) => v.toString().padLeft(2, '0');
      final stamp =
          '${t.year}${two(t.month)}${two(t.day)}-${two(t.hour)}${two(t.minute)}${two(t.second)}';
      final fname = 'seepiano-backup-$stamp.zip';
      if (Platform.isAndroid) {
        final root = await AppDirs.root();
        final dir = Directory('$root${Platform.pathSeparator}export');
        await dir.create(recursive: true);
        final f = File('${dir.path}${Platform.pathSeparator}$fname');
        await f.writeAsBytes(bytes, flush: true);
        final ok = await AndroidFileChannel.shareFile(f.path);
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text(ok ? '已导出：${f.path}' : '已导出：${f.path}')));
        }
      } else {
        final home = Platform.environment['USERPROFILE'] ??
            Platform.environment['HOME'] ??
            '';
        final def = home.isEmpty
            ? fname
            : '$home${Platform.pathSeparator}Documents${Platform.pathSeparator}$fname';
        if (!context.mounted) return;
        final ctrl = TextEditingController(text: def);
        final path = await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('导出数据包'),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('保存为 zip：歌曲 + 指法 + 设置（不含音源与录制）。'),
                  const SizedBox(height: 12),
                  TextField(
                    controller: ctrl,
                    decoration: const InputDecoration(labelText: '保存路径'),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
                child: const Text('导出'),
              ),
            ],
          ),
        );
        ctrl.dispose();
        if (path == null || path.isEmpty) return;
        final f = File(path);
        await f.parent.create(recursive: true);
        await f.writeAsBytes(bytes, flush: true);
        if (context.mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('已导出：${f.path}')));
        }
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导出失败：$e')));
      }
    }
  }

  Future<void> _importDataPackage(
      BuildContext context, SettingsController controller) async {
    final path = await pickFileViaUI(context,
        title: '选择数据包（zip）', extensions: const <String>['zip']);
    if (path == null || !context.mounted) return;
    try {
      final bytes = await File(path).readAsBytes();
      final summary = DataPackage.inspect(bytes);
      if (summary == null) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('不是有效的 SEEPIANO 数据包')));
        }
        return;
      }
      if (!context.mounted) return;
      var overwrite = false;
      var applySettings = true;
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: const Text('导入数据包'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        '包内：${summary.songCount} 首歌曲、${summary.handCount} 个指法记录'
                        '${summary.hasSettings ? '、设置' : ''}。'),
                    const SizedBox(height: 12),
                    SegmentedButton<bool>(
                      segments: const <ButtonSegment<bool>>[
                        ButtonSegment<bool>(
                            value: false, label: Text('合并（只新增）')),
                        ButtonSegment<bool>(value: true, label: Text('覆盖本机')),
                      ],
                      selected: <bool>{overwrite},
                      onSelectionChanged: (sel) =>
                          setDialogState(() => overwrite = sel.first),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      overwrite
                          ? '用包里的替换本机同名歌曲；同内容的指法记录也会被包里的覆盖。'
                          : '已存在的歌曲/指法保留本机；同名但内容不同的歌都保留。',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                    if (summary.hasSettings)
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: applySettings,
                        title: const Text('同时应用数据包里的设置'),
                        subtitle: const Text('外观 / 偏好等（本机路径字段保留）'),
                        onChanged: (x) =>
                            setDialogState(() => applySettings = x ?? false),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(overwrite ? '覆盖导入' : '导入'),
              ),
            ],
          ),
        ),
      );
      if (ok != true) return;
      final res = await DataPackage.importBytes(bytes,
          settings: controller,
          applySettings: applySettings,
          mode: overwrite ? ImportMode.overwrite : ImportMode.merge);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('导入完成：歌曲 +${res.songsAdded}'
              '${res.songsReplaced > 0 ? '（替换 ${res.songsReplaced}）' : ''}'
              '、已有 ${res.songsSkipped} 跳过；'
              '指法 +${res.handsAdded}'
              '${res.handsOverwritten > 0 ? '（覆盖 ${res.handsOverwritten}）' : ''}'
              '、已有 ${res.handsSkipped} 跳过'
              '${res.settingsApplied ? '、设置已应用' : ''}')));
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('导入失败：$e')));
      }
    }
  }

  Future<void> _pickBackdrop(
      BuildContext context, SettingsController controller, bool home) async {
    final path = await pickFileViaUI(
      context,
      title: home ? '选择开始页面背景图片' : '选择播放页面背景图片',
      extensions: const <String>['png', 'jpg', 'jpeg', 'webp', 'bmp'],
    );
    if (path == null || !context.mounted) return;
    final cur = controller.value;
    final initial =
        (home ? cur.homeBackdrop : cur.playerBackdrop).copyWith(path: path);
    final edited = await Navigator.of(context).push<BackdropConfig>(
      sharedAxisRoute<BackdropConfig>(
        builder: (_) => BackdropEditorPage(
          imagePath: path,
          initial: initial,
          title: home ? '开始页面背景' : '播放页面背景',
        ),
      ),
    );
    if (edited == null || !context.mounted) return;
    await controller.update(home
        ? cur.copyWith(homeBackdrop: edited)
        : cur.copyWith(playerBackdrop: edited));
  }

  Future<void> _pickFillImage(
      BuildContext context, SettingsController controller) async {
    final path = await pickFileViaUI(context,
        title: '选择填充图片',
        extensions: const <String>['png', 'jpg', 'jpeg', 'webp', 'bmp']);
    if (path == null) return;
    final cur = controller.value;
    controller.update(
      cur.copyWith(appearance: cur.appearance.copyWith(imagePath: path)),
    );
  }

  Future<void> _addRule(
      BuildContext context, SettingsController controller) async {
    var kind = 'hand';
    var hand = 'right';
    var track = 1;
    var minKey = 60;
    var maxKey = 72;
    var color = kRuleColorChoices.first;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            void save() {
              final rule = NoteColorRule(
                hand: kind == 'hand' ? hand : null,
                track: kind == 'track' ? track : null,
                minKey: kind == 'pitch' ? minKey : null,
                maxKey: kind == 'pitch' ? maxKey : null,
                color: color,
              );
              final cur = controller.value;
              controller.update(
                cur.copyWith(
                  appearance: cur.appearance.copyWith(
                    rules: <NoteColorRule>[...cur.appearance.rules, rule],
                  ),
                ),
              );
              Navigator.of(dialogContext).pop();
            }

            return AlertDialog(
              title: const Text('添加配色规则'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SegmentedButton<String>(
                      segments: const <ButtonSegment<String>>[
                        ButtonSegment<String>(value: 'hand', label: Text('按手')),
                        ButtonSegment<String>(
                            value: 'track', label: Text('按轨道')),
                        ButtonSegment<String>(
                            value: 'pitch', label: Text('按音高')),
                      ],
                      selected: <String>{kind},
                      onSelectionChanged: (s) =>
                          setDialogState(() => kind = s.first),
                    ),
                    const SizedBox(height: 12),
                    if (kind == 'hand')
                      SegmentedButton<String>(
                        segments: const <ButtonSegment<String>>[
                          ButtonSegment<String>(
                              value: 'left', label: Text('左手')),
                          ButtonSegment<String>(
                              value: 'right', label: Text('右手')),
                        ],
                        selected: <String>{hand},
                        onSelectionChanged: (s) =>
                            setDialogState(() => hand = s.first),
                      ),
                    if (kind == 'track')
                      TextFormField(
                        initialValue: '$track',
                        decoration: const InputDecoration(labelText: '轨道号'),
                        keyboardType: TextInputType.number,
                        onChanged: (x) => track = int.tryParse(x) ?? track,
                      ),
                    if (kind == 'pitch') ...<Widget>[
                      TextFormField(
                        initialValue: '$minKey',
                        decoration: const InputDecoration(
                            labelText: '最低 MIDI 音高（0-127）'),
                        keyboardType: TextInputType.number,
                        onChanged: (x) => minKey = int.tryParse(x) ?? minKey,
                      ),
                      TextFormField(
                        initialValue: '$maxKey',
                        decoration: const InputDecoration(
                            labelText: '最高 MIDI 音高（0-127）'),
                        keyboardType: TextInputType.number,
                        onChanged: (x) => maxKey = int.tryParse(x) ?? maxKey,
                      ),
                    ],
                    const SizedBox(height: 12),
                    const Text('颜色'),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final c in kRuleColorChoices)
                          GestureDetector(
                            onTap: () => setDialogState(() => color = c),
                            child: Container(
                              width: 30,
                              height: 30,
                              decoration: BoxDecoration(
                                color: Color(c),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: color == c
                                      ? Theme.of(context).colorScheme.onSurface
                                      : Colors.transparent,
                                  width: 3,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('取消'),
                ),
                FilledButton(onPressed: save, child: const Text('添加')),
              ],
            );
          },
        );
      },
    );
  }
}

class _PaletteSwatch extends StatelessWidget {
  const _PaletteSwatch({
    required this.index,
    required this.selected,
    required this.onTap,
  });

  final int index;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = kPaletteSeeds[index];
    final brightness = Theme.of(context).brightness;
    final preview =
        ColorScheme.fromSeed(seedColor: palette.seed, brightness: brightness);
    return Semantics(
      button: true,
      selected: selected,
      label: palette.name,
      child: Tooltip(
        message: palette.name,
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          child: AnimatedContainer(
            duration: AppMotion.medium2,
            curve: AppMotion.emphasizedDecelerate,
            width: 76,
            height: 76,
            decoration: BoxDecoration(
              color: preview.primaryContainer,
              borderRadius: BorderRadius.circular(selected ? 20 : 28),
              border: Border.all(
                color: selected ? preview.primary : Colors.transparent,
                width: 3,
              ),
            ),
            child: Center(
              child: Container(
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  color: preview.primary,
                  shape: BoxShape.circle,
                ),
                child: selected
                    ? Icon(Icons.check_rounded,
                        size: 18, color: preview.onPrimary)
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _BackdropSetting extends StatelessWidget {
  const _BackdropSetting({
    required this.label,
    required this.path,
    required this.onPick,
    this.onClear,
  });

  final String label;
  final String path;
  final VoidCallback onPick;
  final VoidCallback? onClear;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final has = path.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: text.bodyLarge),
                Text(
                  has ? path.split(Platform.pathSeparator).last : '未设置',
                  style:
                      text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          TextButton(onPressed: onPick, child: Text(has ? '更换…' : '选择图片…')),
          if (has) TextButton(onPressed: onClear, child: const Text('清除')),
        ],
      ),
    );
  }
}
