import 'package:material_ui/material_ui.dart';

import '../../app/palette.dart';

/// 单行等宽选项条目。
@immutable
class CompactOptionItem<T> {
  const CompactOptionItem({
    required this.value,
    required this.label,
    this.leading,
  });

  final T value;
  final String label;
  final Widget? leading;
}

/// 紧凑单行均分选项卡：不使用对勾与伸缩动画，仅通过颜色区分当前选中项。
class CompactOptionRow<T> extends StatelessWidget {
  const CompactOptionRow({
    super.key,
    required this.items,
    required this.selectedValue,
    required this.onSelected,
    this.gap = 6.0,
  });

  final List<CompactOptionItem<T>> items;
  final T selectedValue;
  final ValueChanged<T> onSelected;
  final double gap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = AnchorColors.of(context);
    final radius = (colors.cardRadius * 0.5).clamp(6.0, 12.0);

    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) SizedBox(width: gap),
          Expanded(
            child: CompactOptionTile(
              label: items[i].label,
              leading: items[i].leading,
              selected: items[i].value == selectedValue,
              radius: radius,
              selectedFill: scheme.primary,
              selectedForeground: colors.onBrand,
              unselectedFill: scheme.surfaceContainer,
              unselectedForeground: colors.ink,
              borderColor: scheme.outlineVariant,
              onTap: () => onSelected(items[i].value),
            ),
          ),
        ],
      ],
    );
  }
}

/// 单个无对勾紧凑选项胶囊（公开给测试检查 `selected` 状态）。
class CompactOptionTile extends StatelessWidget {
  const CompactOptionTile({
    super.key,
    required this.label,
    required this.selected,
    required this.radius,
    required this.selectedFill,
    required this.selectedForeground,
    required this.unselectedFill,
    required this.unselectedForeground,
    required this.borderColor,
    required this.onTap,
    this.leading,
  });

  final String label;
  final Widget? leading;
  final bool selected;
  final double radius;
  final Color selectedFill;
  final Color selectedForeground;
  final Color unselectedFill;
  final Color unselectedForeground;
  final Color borderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? selectedForeground : unselectedForeground;
    return Material(
      color: selected ? selectedFill : unselectedFill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
        side: selected
            ? BorderSide.none
            : BorderSide(color: borderColor, width: 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (leading != null) ...[
                    leading!,
                    const SizedBox(width: 4),
                  ],
                  Text(
                    label,
                    maxLines: 1,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: fg,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.w500,
                      height: 1.15,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
