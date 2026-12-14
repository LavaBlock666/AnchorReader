import 'dart:convert';

import 'package:material_ui/material_ui.dart';

/// 译文字体选项（仅影响译文显示与分页高度，不进入翻译缓存键）。
enum TranslationFontFamily {
  followBody('跟随正文', null),
  system('系统默认', null),
  serif('衬线 Serif', 'serif'),
  sansSerif('无衬线 Sans', 'sans-serif');

  const TranslationFontFamily(this.label, this.fontFamily);

  final String label;
  final String? fontFamily;
}

/// 译文首行缩进选项。
enum TranslationIndentMode {
  none('无缩进', 0.0),
  oneEm('1 字符', 1.0),
  twoEm('2 字符', 2.0),
  followBody('跟随正文', -1.0);

  const TranslationIndentMode(this.label, this.em);

  final String label;
  final double em;
}

/// 译文块内边距与间距预设。
enum TranslationPaddingPreset {
  compact('紧凑', 8.0, 5.0, 3.0, 6.0),
  standard('标准', 12.0, 8.0, 4.0, 10.0),
  loose('宽松', 16.0, 12.0, 6.0, 14.0);

  const TranslationPaddingPreset(
    this.label,
    this.horizontal,
    this.vertical,
    this.topMargin,
    this.pagedBottomMargin,
  );

  final String label;
  final double horizontal;
  final double vertical;
  final double topMargin;
  final double pagedBottomMargin;
}

/// 译文中命中术语的高亮风格。
enum GlossaryHighlightStyle {
  off('关闭'),
  underline('下划线'),
  tint('浅色底纹'),
  accent('主题强调色');

  const GlossaryHighlightStyle(this.label);

  final String label;
}

/// 译文块独立排版与增强样式配置（持久化至 app_settings，永不进入翻译缓存键）。
@immutable
class TranslationTypographyConfig {
  const TranslationTypographyConfig({
    this.fontFamily = TranslationFontFamily.followBody,
    this.fontSizeScale = 0.90,
    this.lineHeight = 1.6,
    this.indentMode = TranslationIndentMode.none,
    this.paddingPreset = TranslationPaddingPreset.standard,
    this.inheritSourceFormat = true,
    this.glossaryHighlightStyle = GlossaryHighlightStyle.tint,
  });

  static const defaults = TranslationTypographyConfig();

  final TranslationFontFamily fontFamily;
  final double fontSizeScale;
  final double lineHeight;
  final TranslationIndentMode indentMode;
  final TranslationPaddingPreset paddingPreset;
  final bool inheritSourceFormat;
  final GlossaryHighlightStyle glossaryHighlightStyle;

  double resolveFontSize(double bodyFontSize) =>
      (bodyFontSize * fontSizeScale).clamp(11.0, 44.0).toDouble();

  String? resolveFontFamily(String? bodyFontFamily) {
    switch (fontFamily) {
      case TranslationFontFamily.followBody:
        return bodyFontFamily;
      case TranslationFontFamily.system:
        return null;
      case TranslationFontFamily.serif:
      case TranslationFontFamily.sansSerif:
        return fontFamily.fontFamily;
    }
  }

  double resolveIndentEm(double bodyIndentEm) {
    if (indentMode == TranslationIndentMode.followBody) {
      return bodyIndentEm.clamp(0.0, 4.0).toDouble();
    }
    return indentMode.em;
  }

  EdgeInsets boxPadding({bool compact = false}) {
    if (compact) {
      return EdgeInsets.symmetric(
        horizontal: (paddingPreset.horizontal * 0.7).roundToDouble(),
        vertical: (paddingPreset.vertical * 0.75).roundToDouble(),
      );
    }
    return EdgeInsets.symmetric(
      horizontal: paddingPreset.horizontal,
      vertical: paddingPreset.vertical,
    );
  }

  EdgeInsets get pagedMargin => EdgeInsets.only(
        top: paddingPreset.topMargin,
        bottom: paddingPreset.pagedBottomMargin,
      );

  EdgeInsets get scrollMargin =>
      EdgeInsets.only(top: paddingPreset.topMargin + 2.0);

  double get pagedHorizontalOverhead => paddingPreset.horizontal * 2 + 6.0;

  double get pagedVerticalOverhead =>
      paddingPreset.vertical * 2 +
      paddingPreset.topMargin +
      paddingPreset.pagedBottomMargin;

  TranslationTypographyConfig copyWith({
    TranslationFontFamily? fontFamily,
    double? fontSizeScale,
    double? lineHeight,
    TranslationIndentMode? indentMode,
    TranslationPaddingPreset? paddingPreset,
    bool? inheritSourceFormat,
    GlossaryHighlightStyle? glossaryHighlightStyle,
  }) {
    return TranslationTypographyConfig(
      fontFamily: fontFamily ?? this.fontFamily,
      fontSizeScale: (fontSizeScale ?? this.fontSizeScale)
          .clamp(0.80, 1.20)
          .toDouble(),
      lineHeight: (lineHeight ?? this.lineHeight).clamp(1.2, 2.2).toDouble(),
      indentMode: indentMode ?? this.indentMode,
      paddingPreset: paddingPreset ?? this.paddingPreset,
      inheritSourceFormat: inheritSourceFormat ?? this.inheritSourceFormat,
      glossaryHighlightStyle:
          glossaryHighlightStyle ?? this.glossaryHighlightStyle,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fontFamily': fontFamily.name,
        'fontSizeScale': fontSizeScale,
        'lineHeight': lineHeight,
        'indentMode': indentMode.name,
        'paddingPreset': paddingPreset.name,
        'inheritSourceFormat': inheritSourceFormat,
        'glossaryHighlightStyle': glossaryHighlightStyle.name,
      };

  String encode() => jsonEncode(toJson());

  static TranslationTypographyConfig parse(String? raw) {
    if (raw == null || raw.isEmpty) return defaults;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      double number(String key, double fallback) =>
          (json[key] as num?)?.toDouble() ?? fallback;
      T? enumValue<T extends Enum>(String key, List<T> values) {
        final name = json[key] as String?;
        for (final value in values) {
          if (value.name == name) return value;
        }
        return null;
      }

      return TranslationTypographyConfig(
        fontFamily:
            enumValue('fontFamily', TranslationFontFamily.values) ??
                defaults.fontFamily,
        fontSizeScale: number('fontSizeScale', defaults.fontSizeScale)
            .clamp(0.80, 1.20)
            .toDouble(),
        lineHeight:
            number('lineHeight', defaults.lineHeight).clamp(1.2, 2.2).toDouble(),
        indentMode:
            enumValue('indentMode', TranslationIndentMode.values) ??
                defaults.indentMode,
        paddingPreset:
            enumValue('paddingPreset', TranslationPaddingPreset.values) ??
                defaults.paddingPreset,
        inheritSourceFormat:
            json['inheritSourceFormat'] as bool? ?? defaults.inheritSourceFormat,
        glossaryHighlightStyle: enumValue(
              'glossaryHighlightStyle',
              GlossaryHighlightStyle.values,
            ) ??
            defaults.glossaryHighlightStyle,
      );
    } catch (_) {
      return defaults;
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TranslationTypographyConfig &&
        other.fontFamily == fontFamily &&
        other.fontSizeScale == fontSizeScale &&
        other.lineHeight == lineHeight &&
        other.indentMode == indentMode &&
        other.paddingPreset == paddingPreset &&
        other.inheritSourceFormat == inheritSourceFormat &&
        other.glossaryHighlightStyle == glossaryHighlightStyle;
  }

  @override
  int get hashCode => Object.hash(
        fontFamily,
        fontSizeScale,
        lineHeight,
        indentMode,
        paddingPreset,
        inheritSourceFormat,
        glossaryHighlightStyle,
      );
}

TextStyle buildGlossaryHighlightTextStyle({
  required GlossaryHighlightStyle highlightStyle,
  required TextStyle baseStyle,
  required Color brandColor,
  required bool isDark,
}) {
  switch (highlightStyle) {
    case GlossaryHighlightStyle.off:
      return baseStyle;
    case GlossaryHighlightStyle.underline:
      return baseStyle.copyWith(
        decoration: TextDecoration.underline,
        decorationColor: brandColor.withValues(alpha: isDark ? 0.85 : 0.75),
        decorationThickness: 1.5,
      );
    case GlossaryHighlightStyle.tint:
      return baseStyle.copyWith(
        backgroundColor: brandColor.withValues(alpha: isDark ? 0.22 : 0.14),
      );
    case GlossaryHighlightStyle.accent:
      return baseStyle.copyWith(
        color: brandColor,
        fontWeight: FontWeight.w600,
      );
  }
}
