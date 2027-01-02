/// 「指法与双手」对话框里的可折叠分组卡片：
/// 标题行（图标 + 标题 + 状态副标题 + 展开箭头），展开后显示该分组的具体控件。
library;

import 'package:material_ui/material_ui.dart';

class FingeringHubGroup extends StatelessWidget {
  const FingeringHubGroup({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.initiallyExpanded,
    required this.children,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final bool initiallyExpanded;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: initiallyExpanded,
          tilePadding: const EdgeInsets.symmetric(horizontal: 12),
          childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
          leading: Icon(icon, color: scheme.primary),
          title: Text(
            title,
            style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(subtitle),
          shape: const Border(),
          collapsedShape: const Border(),
          children: children,
        ),
      ),
    );
  }
}
