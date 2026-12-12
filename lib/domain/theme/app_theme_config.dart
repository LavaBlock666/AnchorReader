import 'dart:convert';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 默认全局主题 ID（暖纸）。
const String defaultThemeId = 'warm';

/// 单槽自定义主题 ID。
const String customThemeId = 'custom';

/// 内置或自定义全局主题预设。
@immutable
class AppThemePreset {
  const AppThemePreset({
    required this.id,
    required this.name,
    required this.background,
    required this.ink,
    required this.translation,
    required this.brand,
    required this.cardRadius,
  });

  final String id;
  final String name;
  final int background;
  final int ink;
  final int translation;
  final int brand;
  final double cardRadius;

  Color get backgroundColor => Color(background);
  Color get inkColor => Color(ink);
  Color get translationColor => Color(translation);
  Color get brandColor => Color(brand);

  /// 与 Material `ThemeData.estimateBrightnessForColor` 一致的深浅判定。
  bool get isDark {
    final l = backgroundColor.computeLuminance();
    return (l + 0.05) * (l + 0.05) <= 0.15;
  }
}

/// 4 套内置全局主题预设。
const appThemePresets = <AppThemePreset>[
  AppThemePreset(
    id: 'warm',
    name: '暖纸',
    background: 0xFFF6F0E4,
    ink: 0xFF2B2118,
    translation: 0xFF3A4A5A,
    brand: 0xFF99714E,
    cardRadius: 20.0,
  ),
  AppThemePreset(
    id: 'paper',
    name: '纸白',
    background: 0xFFFFFFFF,
    ink: 0xFF1F1F1F,
    translation: 0xFF3A4A5A,
    brand: 0xFF3F5973,
    cardRadius: 16.0,
  ),
  AppThemePreset(
    id: 'green',
    name: '护眼绿',
    background: 0xFFE8F1E4,
    ink: 0xFF1E2D24,
    translation: 0xFF335244,
    brand: 0xFF3F6B54,
    cardRadius: 18.0,
  ),
  AppThemePreset(
    id: 'night',
    name: '夜间',
    background: 0xFF15181C,
    ink: 0xFFD5D8DC,
    translation: 0xFF9EB0C2,
    brand: 0xFF7FA6C9,
    cardRadius: 16.0,
  ),
];

/// 规范化主题 ID（兼容旧版 `'sepia'` -> `'warm'`，未知值回退默认）。
String normalizeThemeId(String? raw) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return defaultThemeId;
  if (trimmed == 'sepia') return defaultThemeId;
  if (trimmed == customThemeId) return customThemeId;
  for (final preset in appThemePresets) {
    if (preset.id == trimmed) return preset.id;
  }
  return defaultThemeId;
}

/// 单槽自定义主题配置。
@immutable
class CustomThemeConfig {
  const CustomThemeConfig({
    this.background = 0xFFF6F0E4,
    this.ink = 0xFF2B2118,
    this.translation = 0xFF3A4A5A,
    this.brand = 0xFF99714E,
    this.cardRadius = 20.0,
  });

  static const double minCardRadius = 4.0;
  static const double maxCardRadius = 24.0;
  static const defaults = CustomThemeConfig();

  final int background;
  final int ink;
  final int translation;
  final int brand;
  final double cardRadius;

  factory CustomThemeConfig.fromPreset(AppThemePreset preset) {
    return CustomThemeConfig(
      background: preset.background | 0xFF000000,
      ink: preset.ink | 0xFF000000,
      translation: preset.translation | 0xFF000000,
      brand: preset.brand | 0xFF000000,
      cardRadius: preset.cardRadius.clamp(minCardRadius, maxCardRadius).toDouble(),
    );
  }

  AppThemePreset toPreset() => AppThemePreset(
        id: customThemeId,
        name: '自定义',
        background: background | 0xFF000000,
        ink: ink | 0xFF000000,
        translation: translation | 0xFF000000,
        brand: brand | 0xFF000000,
        cardRadius: cardRadius.clamp(minCardRadius, maxCardRadius).toDouble(),
      );

  String encode() => jsonEncode({
        'bg': background | 0xFF000000,
        'ink': ink | 0xFF000000,
        'translation': translation | 0xFF000000,
        'brand': brand | 0xFF000000,
        'radius': cardRadius.clamp(minCardRadius, maxCardRadius).toDouble(),
      });

  static CustomThemeConfig parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return defaults;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return defaults;
      int parseColor(Object? value, int fallback) {
        if (value is int) return value | 0xFF000000;
        if (value is num) return value.toInt() | 0xFF000000;
        if (value is String) {
          final parsed = int.tryParse(value);
          if (parsed != null) return parsed | 0xFF000000;
        }
        return fallback;
      }

      double parseRadius(Object? value, double fallback) {
        if (value is num && value.isFinite) {
          return value.toDouble().clamp(minCardRadius, maxCardRadius).toDouble();
        }
        return fallback;
      }

      return CustomThemeConfig(
        background: parseColor(decoded['bg'], defaults.background),
        ink: parseColor(decoded['ink'], defaults.ink),
        translation: parseColor(decoded['translation'], defaults.translation),
        brand: parseColor(decoded['brand'], defaults.brand),
        cardRadius: parseRadius(decoded['radius'], defaults.cardRadius),
      );
    } catch (_) {
      return defaults;
    }
  }

  CustomThemeConfig copyWith({
    int? background,
    int? ink,
    int? translation,
    int? brand,
    double? cardRadius,
  }) {
    return CustomThemeConfig(
      background: (background ?? this.background) | 0xFF000000,
      ink: (ink ?? this.ink) | 0xFF000000,
      translation: (translation ?? this.translation) | 0xFF000000,
      brand: (brand ?? this.brand) | 0xFF000000,
      cardRadius: (cardRadius ?? this.cardRadius)
          .clamp(minCardRadius, maxCardRadius)
          .toDouble(),
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is CustomThemeConfig &&
        other.background == background &&
        other.ink == ink &&
        other.translation == translation &&
        other.brand == brand &&
        other.cardRadius == cardRadius;
  }

  @override
  int get hashCode =>
      Object.hash(background, ink, translation, brand, cardRadius);
}

/// 根据当前主题 ID 与自定义配置解析生效的主题预设。
AppThemePreset resolveActiveThemePreset(
  String themeId,
  CustomThemeConfig customTheme,
) {
  final normalized = normalizeThemeId(themeId);
  if (normalized == customThemeId) {
    return customTheme.toPreset();
  }
  return appThemePresets.firstWhere(
    (preset) => preset.id == normalized,
    orElse: () => appThemePresets.first,
  );
}

/// 计算两个颜色之间的 WCAG 相对亮度对比度（1.0 – 21.0）。
double colorContrastRatio(Color a, Color b) {
  final l1 = a.computeLuminance();
  final l2 = b.computeLuminance();
  final bright = math.max(l1, l2);
  final dark = math.min(l1, l2);
  return (bright + 0.05) / (dark + 0.05);
}

/// 若出版商内联颜色与当前背景对比度过低，自动回退到当前主题正文色。
Color adaptTextColorForBackground(
  Color color,
  Color background,
  Color fallbackInk,
) {
  if (colorContrastRatio(color, background) < 2.5) {
    return fallbackInk;
  }
  return color;
}

/// 为指定背景色选择高对比度的前景色。
Color contrastingForeground(
  Color background, {
  Color light = const Color(0xFFFFFFFF),
  Color dark = const Color(0xFF1F1F1F),
}) {
  return colorContrastRatio(background, light) >=
          colorContrastRatio(background, dark)
      ? light
      : dark;
}
