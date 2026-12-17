import 'dart:convert';
import 'dart:ui' show FontVariation, FontWeight;

import 'font_config.dart';

enum FirstLineIndentMode { followBook, custom }

enum TypographyAlignMode { followBook, start, justify }

/// 章节标题对齐方式。
enum HeadingAlignMode { followBook, center }

/// 章首首字母样式。
enum FirstLetterMode { followBook, normal }

enum ReaderFontFamily {
  system(
    label: '系统默认',
    fontFamily: null,
    supportsFontWeight: true,
    minWeight: 100,
    maxWeight: 900,
  ),
  serif(
    label: '衬线 Serif',
    fontFamily: 'serif',
    supportsFontWeight: true,
    minWeight: 100,
    maxWeight: 900,
  ),
  sansSerif(
    label: '无衬线 Sans',
    fontFamily: 'sans-serif',
    supportsFontWeight: false,
    minWeight: 400,
    maxWeight: 400,
  );

  const ReaderFontFamily({
    required this.label,
    required this.fontFamily,
    required this.supportsFontWeight,
    required this.minWeight,
    required this.maxWeight,
  });

  final String label;
  final String? fontFamily;
  final bool supportsFontWeight;
  final int minWeight;
  final int maxWeight;
}

class TypographySettings {
  const TypographySettings({
    this.lineHeight = 1.7,
    this.paragraphSpacingEm = 0.6,
    this.letterSpacingEm = 0,
    this.wordSpacingEm = 0,
    this.fontWeight = 400,
    this.firstLineIndentMode = FirstLineIndentMode.followBook,
    this.firstLineIndentEm = 0,
    this.firstLineIndentFallbackEm = 1.5,
    this.marginTop = 12,
    this.marginBottom = 12,
    this.marginLeft = 20,
    this.marginRight = 20,
    this.syncHorizontalMargins = true,
    this.chapterSpacingLines = 2.0,
    this.hyphenation = false,
    this.alignMode = TypographyAlignMode.followBook,
    this.headingAlignMode = HeadingAlignMode.center,
    this.firstLetterMode = FirstLetterMode.followBook,
    ReaderFontFamily fontFamily = ReaderFontFamily.system,
    String? fontId,
  }) : fontId = fontId ??
            (fontFamily == ReaderFontFamily.serif
                ? AppFontCatalog.systemSerifId
                : fontFamily == ReaderFontFamily.sansSerif
                    ? AppFontCatalog.systemSansId
                    : AppFontCatalog.systemId);

  final double lineHeight;
  final double paragraphSpacingEm;
  final double letterSpacingEm;
  final double wordSpacingEm;
  final int fontWeight;
  final FirstLineIndentMode firstLineIndentMode;
  final double firstLineIndentEm;
  final double firstLineIndentFallbackEm;
  final double marginTop;
  final double marginBottom;
  final double marginLeft;
  final double marginRight;
  final bool syncHorizontalMargins;
  final double chapterSpacingLines;
  final bool hyphenation;
  final TypographyAlignMode alignMode;
  final HeadingAlignMode headingAlignMode;
  final FirstLetterMode firstLetterMode;
  final String fontId;

  ReaderFontFamily get fontFamily => switch (fontId) {
        AppFontCatalog.systemSerifId => ReaderFontFamily.serif,
        AppFontCatalog.systemSansId => ReaderFontFamily.sansSerif,
        _ => ReaderFontFamily.system,
      };

  static const defaults = TypographySettings();

  static const compact = TypographySettings(
    lineHeight: 1.45,
    paragraphSpacingEm: 0.3,
    marginTop: 8,
    marginBottom: 8,
    marginLeft: 20,
    marginRight: 20,
  );

  static const loose = TypographySettings(
    lineHeight: 1.95,
    paragraphSpacingEm: 1.0,
    marginTop: 20,
    marginBottom: 20,
    marginLeft: 28,
    marginRight: 28,
  );

  FontWeight get textFontWeight =>
      FontWeight.values[((fontWeight ~/ 100) - 1).clamp(0, 8)];

  FontWeight get boldFontWeight =>
      FontWeight.values[(((fontWeight + 300).clamp(600, 900) ~/ 100) - 1).clamp(0, 8)];

  FontWeight get headingFontWeight =>
      FontWeight.values[(((fontWeight + 200).clamp(600, 900) ~/ 100) - 1).clamp(0, 8)];

  List<FontVariation> get textFontVariations =>
      <FontVariation>[FontVariation.weight(fontWeight.toDouble())];

  List<FontVariation> get boldFontVariations => <FontVariation>[
        FontVariation.weight((fontWeight + 300).clamp(600, 900).toDouble()),
      ];

  List<FontVariation> get headingFontVariations => <FontVariation>[
        FontVariation.weight((fontWeight + 200).clamp(600, 900).toDouble()),
      ];

  bool supportsFontWeightForResolved({
    String uiFontId = AppFontCatalog.systemId,
    List<CustomFontEntry> customFonts = const <CustomFontEntry>[],
  }) {
    final effectiveId =
        AppFontCatalog.resolveEffectiveBodyFontId(fontId, uiFontId);
    return AppFontCatalog.supportsFontWeightForId(effectiveId, customFonts);
  }

  bool get supportsFontWeight =>
      AppFontCatalog.supportsFontWeightForId(fontId, const <CustomFontEntry>[]);

  FontWeight? get effectiveTextFontWeight =>
      supportsFontWeight ? textFontWeight : null;

  List<FontVariation>? get effectiveTextFontVariations =>
      supportsFontWeight ? textFontVariations : null;

  FontWeight get effectiveBoldFontWeight =>
      supportsFontWeight ? boldFontWeight : FontWeight.bold;

  List<FontVariation>? get effectiveBoldFontVariations =>
      supportsFontWeight ? boldFontVariations : null;

  FontWeight get effectiveHeadingFontWeight =>
      supportsFontWeight ? headingFontWeight : FontWeight.w600;

  List<FontVariation>? get effectiveHeadingFontVariations =>
      supportsFontWeight ? headingFontVariations : null;

  bool matchesDensityPreset(TypographySettings preset) {
    return (lineHeight - preset.lineHeight).abs() < 1e-6 &&
        (paragraphSpacingEm - preset.paragraphSpacingEm).abs() < 1e-6 &&
        (marginTop - preset.marginTop).abs() < 1e-6 &&
        (marginBottom - preset.marginBottom).abs() < 1e-6 &&
        (marginLeft - preset.marginLeft).abs() < 1e-6 &&
        (marginRight - preset.marginRight).abs() < 1e-6;
  }

  TypographySettings applyDensityPreset(TypographySettings preset) {
    return copyWith(
      lineHeight: preset.lineHeight,
      paragraphSpacingEm: preset.paragraphSpacingEm,
      marginTop: preset.marginTop,
      marginBottom: preset.marginBottom,
      marginLeft: preset.marginLeft,
      marginRight: preset.marginRight,
    );
  }

  TypographySettings copyWith({
    double? lineHeight,
    double? paragraphSpacingEm,
    double? letterSpacingEm,
    double? wordSpacingEm,
    int? fontWeight,
    FirstLineIndentMode? firstLineIndentMode,
    double? firstLineIndentEm,
    double? firstLineIndentFallbackEm,
    double? marginTop,
    double? marginBottom,
    double? marginLeft,
    double? marginRight,
    bool? syncHorizontalMargins,
    double? chapterSpacingLines,
    bool? hyphenation,
    TypographyAlignMode? alignMode,
    HeadingAlignMode? headingAlignMode,
    FirstLetterMode? firstLetterMode,
    ReaderFontFamily? fontFamily,
    String? fontId,
  }) {
    final nextFontId = fontId ??
        (fontFamily != null
            ? (fontFamily == ReaderFontFamily.serif
                  ? AppFontCatalog.systemSerifId
                  : fontFamily == ReaderFontFamily.sansSerif
                      ? AppFontCatalog.systemSansId
                      : AppFontCatalog.systemId)
            : this.fontId);
    return TypographySettings(
      lineHeight: lineHeight ?? this.lineHeight,
      paragraphSpacingEm: paragraphSpacingEm ?? this.paragraphSpacingEm,
      letterSpacingEm: letterSpacingEm ?? this.letterSpacingEm,
      wordSpacingEm: wordSpacingEm ?? this.wordSpacingEm,
      fontWeight: fontWeight ?? this.fontWeight,
      firstLineIndentMode:
          firstLineIndentMode ?? this.firstLineIndentMode,
      firstLineIndentEm: firstLineIndentEm ?? this.firstLineIndentEm,
      firstLineIndentFallbackEm:
          firstLineIndentFallbackEm ?? this.firstLineIndentFallbackEm,
      marginTop: marginTop ?? this.marginTop,
      marginBottom: marginBottom ?? this.marginBottom,
      marginLeft: marginLeft ?? this.marginLeft,
      marginRight: marginRight ?? this.marginRight,
      syncHorizontalMargins:
          syncHorizontalMargins ?? this.syncHorizontalMargins,
      chapterSpacingLines:
          chapterSpacingLines ?? this.chapterSpacingLines,
      hyphenation: hyphenation ?? this.hyphenation,
      alignMode: alignMode ?? this.alignMode,
      headingAlignMode: headingAlignMode ?? this.headingAlignMode,
      firstLetterMode: firstLetterMode ?? this.firstLetterMode,
      fontId: nextFontId,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'lineHeight': lineHeight,
        'paragraphSpacingEm': paragraphSpacingEm,
        'letterSpacingEm': letterSpacingEm,
        'wordSpacingEm': wordSpacingEm,
        'fontWeight': fontWeight,
        'firstLineIndentMode': firstLineIndentMode.name,
        'firstLineIndentEm': firstLineIndentEm,
        'firstLineIndentFallbackEm': firstLineIndentFallbackEm,
        'marginTop': marginTop,
        'marginBottom': marginBottom,
        'marginLeft': marginLeft,
        'marginRight': marginRight,
        'syncHorizontalMargins': syncHorizontalMargins,
        'chapterSpacingLines': chapterSpacingLines,
        'hyphenation': hyphenation,
        'alignMode': alignMode.name,
        'headingAlignMode': headingAlignMode.name,
        'firstLetterMode': firstLetterMode.name,
        'fontId': fontId,
        'fontFamily': fontFamily.name,
      };

  String encode() => jsonEncode(toJson());

  static TypographySettings parse(String? raw) {
    if (raw == null || raw.isEmpty) return defaults;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      double number(String key, double fallback) =>
          (json[key] as num?)?.toDouble() ?? fallback;
      int parseWeight() {
        final rawWeight = json['fontWeight'];
        if (rawWeight is! num) return defaults.fontWeight;
        return ((rawWeight.toDouble() / 100).round() * 100).clamp(100, 900);
      }
      T? enumValue<T extends Enum>(String key, List<T> values) {
        final name = json[key] as String?;
        for (final value in values) {
          if (value.name == name) return value;
        }
        return null;
      }

      return TypographySettings(
        lineHeight: number('lineHeight', defaults.lineHeight).clamp(1.2, 3.0),
        paragraphSpacingEm: number(
          'paragraphSpacingEm',
          defaults.paragraphSpacingEm,
        ).clamp(0, 4.0),
        letterSpacingEm: number(
          'letterSpacingEm',
          defaults.letterSpacingEm,
        ).clamp(-0.05, 0.2),
        wordSpacingEm: number(
          'wordSpacingEm',
          defaults.wordSpacingEm,
        ).clamp(0, 0.5),
        fontWeight: parseWeight(),
        firstLineIndentMode: enumValue(
              'firstLineIndentMode',
              FirstLineIndentMode.values,
            ) ??
            defaults.firstLineIndentMode,
        firstLineIndentEm: number(
          'firstLineIndentEm',
          defaults.firstLineIndentEm,
        ).clamp(0, 4),
        firstLineIndentFallbackEm: number(
          'firstLineIndentFallbackEm',
          defaults.firstLineIndentFallbackEm,
        ).clamp(0, 4),
        marginTop: number('marginTop', defaults.marginTop).clamp(0, 80),
        marginBottom: number(
          'marginBottom',
          defaults.marginBottom,
        ).clamp(0, 80),
        marginLeft: number('marginLeft', defaults.marginLeft).clamp(20, 80),
        marginRight: number('marginRight', defaults.marginRight).clamp(20, 80),
        syncHorizontalMargins:
            json['syncHorizontalMargins'] as bool? ??
            defaults.syncHorizontalMargins,
        chapterSpacingLines: number(
          'chapterSpacingLines',
          defaults.chapterSpacingLines,
        ).clamp(0.0, 6.0),
        hyphenation: json['hyphenation'] as bool? ?? defaults.hyphenation,
        alignMode: enumValue(
              'alignMode',
              TypographyAlignMode.values,
            ) ??
            defaults.alignMode,
        headingAlignMode: enumValue(
              'headingAlignMode',
              HeadingAlignMode.values,
            ) ??
            defaults.headingAlignMode,
        firstLetterMode: enumValue(
              'firstLetterMode',
              FirstLetterMode.values,
            ) ??
            defaults.firstLetterMode,
        fontId: AppFontCatalog.migrateLegacyFontId(
          (json['fontId'] as String?) ?? (json['fontFamily'] as String?),
          fallback: defaults.fontId,
        ),
      );
    } catch (_) {
      return defaults;
    }
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TypographySettings &&
        other.lineHeight == lineHeight &&
        other.paragraphSpacingEm == paragraphSpacingEm &&
        other.letterSpacingEm == letterSpacingEm &&
        other.wordSpacingEm == wordSpacingEm &&
        other.fontWeight == fontWeight &&
        other.firstLineIndentMode == firstLineIndentMode &&
        other.firstLineIndentEm == firstLineIndentEm &&
        other.firstLineIndentFallbackEm == firstLineIndentFallbackEm &&
        other.marginTop == marginTop &&
        other.marginBottom == marginBottom &&
        other.marginLeft == marginLeft &&
        other.marginRight == marginRight &&
        other.syncHorizontalMargins == syncHorizontalMargins &&
        other.chapterSpacingLines == chapterSpacingLines &&
        other.hyphenation == hyphenation &&
        other.alignMode == alignMode &&
        other.headingAlignMode == headingAlignMode &&
        other.firstLetterMode == firstLetterMode &&
        other.fontId == fontId;
  }

  @override
  int get hashCode => Object.hash(
        lineHeight,
        paragraphSpacingEm,
        letterSpacingEm,
        wordSpacingEm,
        fontWeight,
        firstLineIndentMode,
        firstLineIndentEm,
        firstLineIndentFallbackEm,
        marginTop,
        marginBottom,
        marginLeft,
        marginRight,
        syncHorizontalMargins,
        chapterSpacingLines,
        hyphenation,
        alignMode,
        headingAlignMode,
        firstLetterMode,
        fontId,
      );
}
