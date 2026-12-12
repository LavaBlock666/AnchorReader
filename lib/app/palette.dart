import 'dart:ui' show lerpDouble;

import 'package:material_ui/material_ui.dart';

import '../domain/theme/app_theme_config.dart';

/// 全局调色板。数值名称用于设计沟通，语义名称用于代码。
abstract final class AppPalette {
  /// 主色：主页工具栏、文本内链、强调色、主题 seed。
  static const color1 = Color(0xFF99714E);

  /// 主文字 / 深色。
  static const color2 = Color(0xFF2B2118);

  /// 纸面背景。
  static const color3 = Color(0xFFF6F0E4);

  /// 卡片 / 弹窗浅表面。
  static const color4 = Color(0xFFFFFFFF);

  /// 译文/次要强调。
  static const color5 = Color(0xFF3A4A5A);

  static const brand = color1;
  static const ink = color2;
  static const paper = color3;
  static const surface = color4;
  static const translation = color5;
  static const onBrand = color3;

  /// 书籍封面兜底色板（尚未提取真实封面图时使用）。
  static const coverColors = <Color>[
    Color(0xFF99714E),
    Color(0xFF3F5D55),
    Color(0xFF5A4B6B),
    Color(0xFF6B3A3A),
    Color(0xFF2F4F6F),
    Color(0xFF6B5A2F),
  ];
}

/// 主题扩展：切换/自定义主题时，页面从这里取语义颜色与圆角，而不是写死。
@immutable
class AnchorColors extends ThemeExtension<AnchorColors> {
  const AnchorColors({
    required this.brand,
    required this.ink,
    required this.paper,
    required this.onBrand,
    required this.translation,
    required this.topBar,
    required this.onTopBar,
    required this.surfaceCard,
    required this.surfaceElevated,
    required this.cardRadius,
    required this.isDark,
  });

  final Color brand;
  final Color ink;
  final Color paper;
  final Color onBrand;
  final Color translation;
  final Color topBar;
  final Color onTopBar;
  final Color surfaceCard;
  final Color surfaceElevated;
  final double cardRadius;
  final bool isDark;

  static const light = AnchorColors(
    brand: AppPalette.color1,
    ink: AppPalette.color2,
    paper: AppPalette.color3,
    onBrand: AppPalette.onBrand,
    translation: AppPalette.color5,
    topBar: AppPalette.color1,
    onTopBar: AppPalette.color3,
    surfaceCard: Color(0xFFFCF9F4),
    surfaceElevated: Color(0xFFFFFDF9),
    cardRadius: 20.0,
    isDark: false,
  );

  factory AnchorColors.fromPreset(AppThemePreset preset) {
    final brand = preset.brandColor;
    final ink = preset.inkColor;
    final paper = preset.backgroundColor;
    final translation = preset.translationColor;
    final isDark = preset.isDark;
    final onBrand = contrastingForeground(
      brand,
      light: const Color(0xFFF6F0E4),
      dark: const Color(0xFF1F1F1F),
    );
    final Color surfaceCard;
    final Color surfaceElevated;
    if (isDark) {
      surfaceCard = Color.alphaBlend(
        Colors.white.withValues(alpha: 0.06),
        paper,
      );
      surfaceElevated = Color.alphaBlend(
        Colors.white.withValues(alpha: 0.09),
        paper,
      );
    } else if (paper.computeLuminance() > 0.96) {
      surfaceCard = Color.alphaBlend(
        ink.withValues(alpha: 0.045),
        paper,
      );
      surfaceElevated = Color.alphaBlend(
        ink.withValues(alpha: 0.02),
        paper,
      );
    } else {
      surfaceCard = Color.alphaBlend(
        Colors.white.withValues(alpha: 0.68),
        paper,
      );
      surfaceElevated = Color.alphaBlend(
        Colors.white.withValues(alpha: 0.86),
        paper,
      );
    }

    final topBar = isDark
        ? Color.alphaBlend(brand.withValues(alpha: 0.14), surfaceElevated)
        : brand;
    final onTopBar = isDark ? ink : onBrand;

    return AnchorColors(
      brand: brand,
      ink: ink,
      paper: paper,
      onBrand: onBrand,
      translation: translation,
      topBar: topBar,
      onTopBar: onTopBar,
      surfaceCard: surfaceCard,
      surfaceElevated: surfaceElevated,
      cardRadius: preset.cardRadius,
      isDark: isDark,
    );
  }

  static AnchorColors of(BuildContext context) =>
      Theme.of(context).extension<AnchorColors>() ?? light;

  /// 根据当前主题主色与明暗模式生成和谐的 6 色书籍文字封面色板。
  List<Color> derivedCoverColors() {
    final base = HSLColor.fromColor(brand);
    const offsets = <double>[-24, -12, 0, 14, 28, -36];
    final minS = isDark ? 0.28 : 0.28;
    final maxS = isDark ? 0.48 : 0.52;
    final minL = isDark ? 0.24 : 0.36;
    final maxL = isDark ? 0.32 : 0.44;
    return [
      for (var i = 0; i < offsets.length; i++)
        HSLColor.fromAHSL(
          1.0,
          (base.hue + offsets[i]) % 360,
          (base.saturation + (i.isEven ? 0.04 : -0.04))
              .clamp(minS, maxS)
              .toDouble(),
          (base.lightness + (i % 3 == 0 ? 0.02 : -0.02))
              .clamp(minL, maxL)
              .toDouble(),
        ).toColor(),
    ];
  }

  /// 按书籍种子稳定映射到一个主题派生封面背景色。
  Color coverColorForSeed(String seed) {
    final palette = derivedCoverColors();
    final hash = seed.codeUnits.fold<int>(0, (value, unit) => value + unit);
    return palette[hash % palette.length];
  }

  /// 返回与指定封面背景对比度充足的前景文字色。
  Color coverForegroundFor(Color bg) => contrastingForeground(
        bg,
        light: const Color(0xFFFFFFFF),
        dark: const Color(0xFF1F1F1F),
      );

  @override
  AnchorColors copyWith({
    Color? brand,
    Color? ink,
    Color? paper,
    Color? onBrand,
    Color? translation,
    Color? topBar,
    Color? onTopBar,
    Color? surfaceCard,
    Color? surfaceElevated,
    double? cardRadius,
    bool? isDark,
  }) {
    return AnchorColors(
      brand: brand ?? this.brand,
      ink: ink ?? this.ink,
      paper: paper ?? this.paper,
      onBrand: onBrand ?? this.onBrand,
      translation: translation ?? this.translation,
      topBar: topBar ?? this.topBar,
      onTopBar: onTopBar ?? this.onTopBar,
      surfaceCard: surfaceCard ?? this.surfaceCard,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      cardRadius: cardRadius ?? this.cardRadius,
      isDark: isDark ?? this.isDark,
    );
  }

  @override
  AnchorColors lerp(AnchorColors? other, double t) {
    if (other == null) return this;
    return AnchorColors(
      brand: Color.lerp(brand, other.brand, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      paper: Color.lerp(paper, other.paper, t)!,
      onBrand: Color.lerp(onBrand, other.onBrand, t)!,
      translation: Color.lerp(translation, other.translation, t)!,
      topBar: Color.lerp(topBar, other.topBar, t)!,
      onTopBar: Color.lerp(onTopBar, other.onTopBar, t)!,
      surfaceCard: Color.lerp(surfaceCard, other.surfaceCard, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      cardRadius: lerpDouble(cardRadius, other.cardRadius, t) ?? cardRadius,
      isDark: t < 0.5 ? isDark : other.isDark,
    );
  }
}
