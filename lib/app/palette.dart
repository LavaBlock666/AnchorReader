import 'package:material_ui/material_ui.dart';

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

/// 主题扩展：后续切换/自定义主题时，页面从这里取语义颜色，而不是写死。
@immutable
class AnchorColors extends ThemeExtension<AnchorColors> {
  const AnchorColors({
    required this.brand,
    required this.ink,
    required this.paper,
    required this.onBrand,
    required this.translation,
  });

  final Color brand;
  final Color ink;
  final Color paper;
  final Color onBrand;
  final Color translation;

  static const light = AnchorColors(
    brand: AppPalette.color1,
    ink: AppPalette.color2,
    paper: AppPalette.color3,
    onBrand: AppPalette.onBrand,
    translation: AppPalette.color5,
  );

  static AnchorColors of(BuildContext context) =>
      Theme.of(context).extension<AnchorColors>() ?? light;

  @override
  AnchorColors copyWith({
    Color? brand,
    Color? ink,
    Color? paper,
    Color? onBrand,
    Color? translation,
  }) {
    return AnchorColors(
      brand: brand ?? this.brand,
      ink: ink ?? this.ink,
      paper: paper ?? this.paper,
      onBrand: onBrand ?? this.onBrand,
      translation: translation ?? this.translation,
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
    );
  }
}
