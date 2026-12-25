import 'package:material_ui/material_ui.dart';

import '../../../app/palette.dart';

/// 译文块视觉风格预设（纯渲染样式，不影响分页与翻译缓存键）。
enum TranslationBlockStyle {
  quote('quote', '引用'),
  card('card', '卡片'),
  underline('underline', '淡底'),
  muted('muted', '淡化'),
  highContrast('high_contrast', '高对比');

  const TranslationBlockStyle(this.id, this.label);

  final String id;
  final String label;

  static TranslationBlockStyle fromId(String? id) {
    final trimmed = id?.trim();
    for (final value in TranslationBlockStyle.values) {
      if (value.id == trimmed) return value;
    }
    return TranslationBlockStyle.quote;
  }
}

/// 为译文块构造外框装饰。所有样式保持统一外框尺寸，切换时不触发重分页。
BoxDecoration buildTranslationBlockDecoration({
  required TranslationBlockStyle style,
  required ThemeData theme,
  required AnchorColors colors,
  bool compact = false,
}) {
  final scheme = theme.colorScheme;
  final isDark = colors.isDark;
  switch (style) {
    case TranslationBlockStyle.quote:
      return BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(
          alpha: isDark ? 0.55 : 0.72,
        ),
        border: Border(
          left: BorderSide(
            width: compact ? 2.5 : 3.0,
            color: colors.brand,
          ),
        ),
      );
    case TranslationBlockStyle.card:
      return BoxDecoration(
        color: colors.surfaceCard,
        borderRadius: BorderRadius.circular(
          (colors.cardRadius * 0.6).clamp(4.0, 14.0),
        ),
        border: Border.all(
          color: scheme.outlineVariant.withValues(
            alpha: isDark ? 0.65 : 0.85,
          ),
          width: 1,
        ),
      );
    case TranslationBlockStyle.underline:
      return BoxDecoration(
        color: colors.brand.withValues(alpha: isDark ? 0.08 : 0.055),
        border: Border(
          bottom: BorderSide(
            width: 1.5,
            color: colors.brand.withValues(alpha: isDark ? 0.45 : 0.35),
          ),
        ),
      );
    case TranslationBlockStyle.muted:
      return const BoxDecoration();
    case TranslationBlockStyle.highContrast:
      return BoxDecoration(
        color: Color.alphaBlend(
          colors.brand.withValues(alpha: isDark ? 0.18 : 0.12),
          colors.surfaceCard,
        ),
        borderRadius: BorderRadius.circular(
          (colors.cardRadius * 0.5).clamp(4.0, 12.0),
        ),
        border: Border.all(
          color: colors.brand.withValues(alpha: isDark ? 0.75 : 0.55),
          width: 1.2,
        ),
      );
  }
}

/// 为译文块构造文字样式。统一字号与行高，仅调整颜色与字重。
TextStyle buildTranslationTextStyle({
  required TranslationBlockStyle style,
  required TextStyle baseStyle,
  required AnchorColors colors,
}) {
  switch (style) {
    case TranslationBlockStyle.quote:
    case TranslationBlockStyle.card:
    case TranslationBlockStyle.underline:
      return baseStyle.copyWith(color: colors.translation);
    case TranslationBlockStyle.muted:
      return baseStyle.copyWith(
        color: colors.translation.withValues(alpha: 0.62),
      );
    case TranslationBlockStyle.highContrast:
      return baseStyle.copyWith(
        color: colors.ink,
        fontWeight: FontWeight.w600,
      );
  }
}
