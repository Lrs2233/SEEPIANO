import 'package:material_ui/material_ui.dart';

import 'open_link.dart';

/// 关于界面：软件版本信息 + 两位开发者（头像 + 名字）。
/// 头像素材：`assets/avatars/lrs2233.jpg`（圣诞帽大头）、`assets/avatars/xiaofeiyu.webp`（像素风）。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  static const String appVersion = '0.1.0';
  static const String appBuild = '1';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('关于')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
        children: [
          Center(
            child: Column(
              children: [
                Icon(Icons.piano_rounded, size: 72, color: scheme.primary),
                const SizedBox(height: 8),
                Text('SEEPIANO',
                    style: text.headlineMedium
                        ?.copyWith(fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text(
                  '版本 $appVersion (build $appBuild)',
                  style:
                      text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),
          Text('开发者', style: text.titleMedium),
          const SizedBox(height: 12),
          const _DevTile(
              name: 'Lrs2233',
              avatar: 'assets/avatars/lrs2233.jpg',
              url: 'https://github.com/Lrs2233'),
          const SizedBox(height: 12),
          const _DevTile(
              name: '小肥鱼',
              subtitle: 'DeepSeek v4.1 Flash',
              avatar: 'assets/avatars/xiaofeiyu.webp',
              url: 'https://www.deepseek.com'),
        ],
      ),
    );
  }
}

class _DevTile extends StatelessWidget {
  const _DevTile(
      {required this.name, required this.avatar, this.subtitle, this.url});

  final String name;
  final String avatar;
  final String? subtitle;
  final String? url;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: url == null ? null : () => openExternalLink(url!),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundImage: AssetImage(avatar),
                backgroundColor: scheme.surfaceContainerHighest,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: text.titleLarge
                            ?.copyWith(fontWeight: FontWeight.w600)),
                    if (subtitle != null)
                      Text(subtitle!,
                          style: text.bodyMedium
                              ?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              if (url != null)
                Icon(Icons.open_in_new_rounded,
                    size: 18, color: scheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}
