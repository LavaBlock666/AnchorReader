import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'worldbook_config.dart';

/// P2.6/P2.7 翻译策略与显示格式配置：
/// - `sentenceSplitEnabled` / `maxTermsPerSentence` / `injectTermAttributes` /
///   `injectTermNotes` / `preserveInlineFormatTags` / `worldbookMaxChars` /
///   `slidingContextEnabled` / `slidingContextSentences` /
///   `customPromptTemplate` 影响提示词构造与缓存指纹；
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
    this.worldbookMaxChars = defaultWorldbookMaxCharsLimit,
    this.slidingContextEnabled = true,
    this.slidingContextSentences = defaultSlidingContextSentences,
    this.customPromptTemplate = '',
  });

  static const defaults = TranslationOptionsConfig();
  static const defaultMaxTermsPerSentence = 12;
  static const minMaxTermsPerSentence = 5;
  static const maxMaxTermsPerSentence = 30;

  static const defaultWorldbookMaxCharsLimit = defaultWorldbookMaxChars;
  static const minWorldbookMaxCharsLimit = minWorldbookMaxChars;
  static const maxWorldbookMaxCharsLimit = maxWorldbookMaxChars;

  static const defaultSlidingContextSentences = 2;
  static const minSlidingContextSentences = 1;
  static const maxSlidingContextSentences = 3;

  final bool sentenceSplitEnabled;
  final bool sentenceInterleaveDisplay;
  final int maxTermsPerSentence;
  final bool injectTermAttributes;
  final bool injectTermNotes;
  final bool preserveInlineFormatTags;
  final int worldbookMaxChars;
  final bool slidingContextEnabled;
  final int slidingContextSentences;
  final String customPromptTemplate;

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
      final rawWorldbookMax = decoded['worldbookMaxChars'];
      final worldbookMax = rawWorldbookMax is num
          ? rawWorldbookMax.toInt().clamp(
                minWorldbookMaxCharsLimit,
                maxWorldbookMaxCharsLimit,
              )
          : defaultWorldbookMaxCharsLimit;
      final rawCtx = decoded['slidingContextSentences'];
      final ctxSentences = rawCtx is num
          ? rawCtx.toInt().clamp(
                minSlidingContextSentences,
                maxSlidingContextSentences,
              )
          : defaultSlidingContextSentences;
      final rawTemplate = decoded['customPromptTemplate'];
      return TranslationOptionsConfig(
        sentenceSplitEnabled: decoded['sentenceSplitEnabled'] != false,
        sentenceInterleaveDisplay: decoded['sentenceInterleaveDisplay'] == true,
        maxTermsPerSentence: maxTerms,
        injectTermAttributes: decoded['injectTermAttributes'] != false,
        injectTermNotes: decoded['injectTermNotes'] == true,
        preserveInlineFormatTags: decoded['preserveInlineFormatTags'] != false,
        worldbookMaxChars: worldbookMax,
        slidingContextEnabled: decoded['slidingContextEnabled'] != false,
        slidingContextSentences: ctxSentences,
        customPromptTemplate: rawTemplate is String ? rawTemplate : '',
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
        'worldbookMaxChars': worldbookMaxChars.clamp(
          minWorldbookMaxCharsLimit,
          maxWorldbookMaxCharsLimit,
        ),
        'slidingContextEnabled': slidingContextEnabled,
        'slidingContextSentences': slidingContextSentences.clamp(
          minSlidingContextSentences,
          maxSlidingContextSentences,
        ),
        'customPromptTemplate': customPromptTemplate,
      });

  TranslationOptionsConfig copyWith({
    bool? sentenceSplitEnabled,
    bool? sentenceInterleaveDisplay,
    int? maxTermsPerSentence,
    bool? injectTermAttributes,
    bool? injectTermNotes,
    bool? preserveInlineFormatTags,
    int? worldbookMaxChars,
    bool? slidingContextEnabled,
    int? slidingContextSentences,
    String? customPromptTemplate,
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
      worldbookMaxChars: (worldbookMaxChars ?? this.worldbookMaxChars).clamp(
        minWorldbookMaxCharsLimit,
        maxWorldbookMaxCharsLimit,
      ),
      slidingContextEnabled:
          slidingContextEnabled ?? this.slidingContextEnabled,
      slidingContextSentences:
          (slidingContextSentences ?? this.slidingContextSentences).clamp(
            minSlidingContextSentences,
            maxSlidingContextSentences,
          ),
      customPromptTemplate: customPromptTemplate ?? this.customPromptTemplate,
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
        other.preserveInlineFormatTags == preserveInlineFormatTags &&
        other.worldbookMaxChars == worldbookMaxChars &&
        other.slidingContextEnabled == slidingContextEnabled &&
        other.slidingContextSentences == slidingContextSentences &&
        other.customPromptTemplate == customPromptTemplate;
  }

  @override
  int get hashCode => Object.hash(
        sentenceSplitEnabled,
        sentenceInterleaveDisplay,
        maxTermsPerSentence,
        injectTermAttributes,
        injectTermNotes,
        preserveInlineFormatTags,
        worldbookMaxChars,
        slidingContextEnabled,
        slidingContextSentences,
        customPromptTemplate,
      );
}
