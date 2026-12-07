import 'dart:convert';

enum FirstLineIndentMode { followBook, custom }

enum TypographyAlignMode { followBook, start, justify }

enum ReaderFontFamily { system, serif, sansSerif }

class TypographySettings {
  const TypographySettings({
    this.lineHeight = 1.7,
    this.paragraphSpacingEm = 0.6,
    this.letterSpacingEm = 0,
    this.wordSpacingEm = 0,
    this.firstLineIndentMode = FirstLineIndentMode.followBook,
    this.firstLineIndentEm = 0,
    this.firstLineIndentFallbackEm = 1.5,
    this.marginTop = 12,
    this.marginBottom = 12,
    this.marginLeft = 20,
    this.marginRight = 20,
    this.hyphenation = false,
    this.alignMode = TypographyAlignMode.followBook,
    this.fontFamily = ReaderFontFamily.system,
  });

  final double lineHeight;
  final double paragraphSpacingEm;
  final double letterSpacingEm;
  final double wordSpacingEm;
  final FirstLineIndentMode firstLineIndentMode;
  final double firstLineIndentEm;
  final double firstLineIndentFallbackEm;
  final double marginTop;
  final double marginBottom;
  final double marginLeft;
  final double marginRight;
  final bool hyphenation;
  final TypographyAlignMode alignMode;
  final ReaderFontFamily fontFamily;

  static const defaults = TypographySettings();

  static const compact = TypographySettings(
    lineHeight: 1.45,
    paragraphSpacingEm: 0.3,
    marginTop: 8,
    marginBottom: 8,
    marginLeft: 12,
    marginRight: 12,
  );

  static const loose = TypographySettings(
    lineHeight: 1.95,
    paragraphSpacingEm: 1.0,
    marginTop: 20,
    marginBottom: 20,
    marginLeft: 28,
    marginRight: 28,
  );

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
    FirstLineIndentMode? firstLineIndentMode,
    double? firstLineIndentEm,
    double? firstLineIndentFallbackEm,
    double? marginTop,
    double? marginBottom,
    double? marginLeft,
    double? marginRight,
    bool? hyphenation,
    TypographyAlignMode? alignMode,
    ReaderFontFamily? fontFamily,
  }) {
    return TypographySettings(
      lineHeight: lineHeight ?? this.lineHeight,
      paragraphSpacingEm: paragraphSpacingEm ?? this.paragraphSpacingEm,
      letterSpacingEm: letterSpacingEm ?? this.letterSpacingEm,
      wordSpacingEm: wordSpacingEm ?? this.wordSpacingEm,
      firstLineIndentMode:
          firstLineIndentMode ?? this.firstLineIndentMode,
      firstLineIndentEm: firstLineIndentEm ?? this.firstLineIndentEm,
      firstLineIndentFallbackEm:
          firstLineIndentFallbackEm ?? this.firstLineIndentFallbackEm,
      marginTop: marginTop ?? this.marginTop,
      marginBottom: marginBottom ?? this.marginBottom,
      marginLeft: marginLeft ?? this.marginLeft,
      marginRight: marginRight ?? this.marginRight,
      hyphenation: hyphenation ?? this.hyphenation,
      alignMode: alignMode ?? this.alignMode,
      fontFamily: fontFamily ?? this.fontFamily,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'lineHeight': lineHeight,
        'paragraphSpacingEm': paragraphSpacingEm,
        'letterSpacingEm': letterSpacingEm,
        'wordSpacingEm': wordSpacingEm,
        'firstLineIndentMode': firstLineIndentMode.name,
        'firstLineIndentEm': firstLineIndentEm,
        'firstLineIndentFallbackEm': firstLineIndentFallbackEm,
        'marginTop': marginTop,
        'marginBottom': marginBottom,
        'marginLeft': marginLeft,
        'marginRight': marginRight,
        'hyphenation': hyphenation,
        'alignMode': alignMode.name,
        'fontFamily': fontFamily.name,
      };

  String encode() => jsonEncode(toJson());

  static TypographySettings parse(String? raw) {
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

      return TypographySettings(
        lineHeight: number('lineHeight', defaults.lineHeight).clamp(1.2, 2.5),
        paragraphSpacingEm: number(
          'paragraphSpacingEm',
          defaults.paragraphSpacingEm,
        ).clamp(0, 3),
        letterSpacingEm: number(
          'letterSpacingEm',
          defaults.letterSpacingEm,
        ).clamp(-0.05, 0.2),
        wordSpacingEm: number(
          'wordSpacingEm',
          defaults.wordSpacingEm,
        ).clamp(0, 0.5),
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
        marginLeft: number('marginLeft', defaults.marginLeft).clamp(0, 80),
        marginRight: number('marginRight', defaults.marginRight).clamp(0, 80),
        hyphenation: json['hyphenation'] as bool? ?? defaults.hyphenation,
        alignMode: enumValue(
              'alignMode',
              TypographyAlignMode.values,
            ) ??
            defaults.alignMode,
        fontFamily: enumValue(
              'fontFamily',
              ReaderFontFamily.values,
            ) ??
            defaults.fontFamily,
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
        other.firstLineIndentMode == firstLineIndentMode &&
        other.firstLineIndentEm == firstLineIndentEm &&
        other.firstLineIndentFallbackEm == firstLineIndentFallbackEm &&
        other.marginTop == marginTop &&
        other.marginBottom == marginBottom &&
        other.marginLeft == marginLeft &&
        other.marginRight == marginRight &&
        other.hyphenation == hyphenation &&
        other.alignMode == alignMode &&
        other.fontFamily == fontFamily;
  }

  @override
  int get hashCode => Object.hash(
        lineHeight,
        paragraphSpacingEm,
        letterSpacingEm,
        wordSpacingEm,
        firstLineIndentMode,
        firstLineIndentEm,
        firstLineIndentFallbackEm,
        marginTop,
        marginBottom,
        marginLeft,
        marginRight,
        hyphenation,
        alignMode,
        fontFamily,
      );
}
