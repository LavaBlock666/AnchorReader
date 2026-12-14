import 'dart:convert';

import 'package:flutter/foundation.dart';

/// P2.6 翻译策略与显示格式配置：
/// - `sentenceSplitEnabled` / `maxTermsPerSentence` / `injectTermAttributes` /
///   `injectTermNotes` / `preserveInlineFormatTags` 影响提示词构造与缓存指纹；
/// - `sentenceInterleaveDisplay` 仅控制阅读器渲染形态，不进入翻译缓存键。
@immutable
class TranslationOptionsConfig {
  const TranslationOptionsConfig({
    this.sentenceSplitEnabled = true,
    this.sentenceInterleaveDisplay = false,
    this.maxTermsPerSentence = defaultMaxTermsPerSentence,
    this.injectTermAttributes = true,
    this.injectTermNotes = false,
    this.preserveInlineFormatTags = true,
  });

  static const defaults = TranslationOptionsConfig();
  static const defaultMaxTermsPerSentence = 12;
  static const minMaxTermsPerSentence = 5;
  static const maxMaxTermsPerSentence = 30;

  final bool sentenceSplitEnabled;
  final bool sentenceInterleaveDisplay;
  final int maxTermsPerSentence;
  final bool injectTermAttributes;
  final bool injectTermNotes;
  final bool preserveInlineFormatTags;

  factory TranslationOptionsConfig.parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return defaults;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return defaults;
      final rawMax = decoded['maxTermsPerSentence'];
      final maxTerms = rawMax is num
          ? rawMax.toInt().clamp(
                minMaxTermsPerSentence,
                maxMaxTermsPerSentence,
              )
          : defaultMaxTermsPerSentence;
      return TranslationOptionsConfig(
        sentenceSplitEnabled: decoded['sentenceSplitEnabled'] != false,
        sentenceInterleaveDisplay: decoded['sentenceInterleaveDisplay'] == true,
        maxTermsPerSentence: maxTerms,
        injectTermAttributes: decoded['injectTermAttributes'] != false,
        injectTermNotes: decoded['injectTermNotes'] == true,
        preserveInlineFormatTags: decoded['preserveInlineFormatTags'] != false,
      );
    } catch (_) {
      return defaults;
    }
  }

  String encode() => jsonEncode(<String, Object?>{
        'sentenceSplitEnabled': sentenceSplitEnabled,
        'sentenceInterleaveDisplay': sentenceInterleaveDisplay,
        'maxTermsPerSentence': maxTermsPerSentence.clamp(
          minMaxTermsPerSentence,
          maxMaxTermsPerSentence,
        ),
        'injectTermAttributes': injectTermAttributes,
        'injectTermNotes': injectTermNotes,
        'preserveInlineFormatTags': preserveInlineFormatTags,
      });

  TranslationOptionsConfig copyWith({
    bool? sentenceSplitEnabled,
    bool? sentenceInterleaveDisplay,
    int? maxTermsPerSentence,
    bool? injectTermAttributes,
    bool? injectTermNotes,
    bool? preserveInlineFormatTags,
  }) {
    return TranslationOptionsConfig(
      sentenceSplitEnabled: sentenceSplitEnabled ?? this.sentenceSplitEnabled,
      sentenceInterleaveDisplay:
          sentenceInterleaveDisplay ?? this.sentenceInterleaveDisplay,
      maxTermsPerSentence: (maxTermsPerSentence ?? this.maxTermsPerSentence)
          .clamp(minMaxTermsPerSentence, maxMaxTermsPerSentence),
      injectTermAttributes: injectTermAttributes ?? this.injectTermAttributes,
      injectTermNotes: injectTermNotes ?? this.injectTermNotes,
      preserveInlineFormatTags:
          preserveInlineFormatTags ?? this.preserveInlineFormatTags,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TranslationOptionsConfig &&
        other.sentenceSplitEnabled == sentenceSplitEnabled &&
        other.sentenceInterleaveDisplay == sentenceInterleaveDisplay &&
        other.maxTermsPerSentence == maxTermsPerSentence &&
        other.injectTermAttributes == injectTermAttributes &&
        other.injectTermNotes == injectTermNotes &&
        other.preserveInlineFormatTags == preserveInlineFormatTags;
  }

  @override
  int get hashCode => Object.hash(
        sentenceSplitEnabled,
        sentenceInterleaveDisplay,
        maxTermsPerSentence,
        injectTermAttributes,
        injectTermNotes,
        preserveInlineFormatTags,
      );
}
