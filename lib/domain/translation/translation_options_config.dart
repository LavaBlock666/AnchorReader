import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'sentence_splitter.dart';
import 'translation_style.dart';
import 'worldbook_config.dart';

/// P2.6/P2.7/P2.9 翻译策略与显示格式配置：
/// - `sentenceSplitEnabled` / `sentenceMergeMode` / `maxTermsPerSentence` /
///   `injectTermAttributes` / `injectTermNotes` / `preserveInlineFormatTags` /
///   `slidingContextEnabled` / `slidingContextSentences` / `translationStyleId` /
///   `customPromptTemplate` 影响提示词构造与缓存指纹；
/// - `sentenceInterleaveDisplay`、`retranslateSingleSentence` 与 `temperature` 不进入翻译缓存键。
@immutable
class TranslationOptionsConfig {
  const TranslationOptionsConfig({
    this.sentenceSplitEnabled = true,
    this.sentenceMergeMode = SentenceMergeMode.balanced,
    this.sentenceInterleaveDisplay = false,
    this.retranslateSingleSentence = false,
    this.maxTermsPerSentence = defaultMaxTermsPerSentence,
    this.injectTermAttributes = true,
    this.injectTermNotes = false,
    this.preserveInlineFormatTags = true,
    this.slidingContextEnabled = true,
    this.slidingContextSentences = defaultSlidingContextSentences,
    this.translationStyleId = defaultTranslationStyleId,
    this.temperature = defaultTemperature,
    this.customPromptTemplate = '',
    this.modelPromptTemplates = const <String, String>{},
  });

  static const defaults = TranslationOptionsConfig();
  static const defaultModelKey = 'Hy-MT3-1.8B-Q8_0.gguf';
  static const defaultMaxTermsPerSentence = 12;
  static const minMaxTermsPerSentence = 5;
  static const maxMaxTermsPerSentence = 30;

  static const fixedWorldbookMaxCharsLimit = fixedWorldbookMaxChars;

  static const defaultSlidingContextSentences = 2;
  static const minSlidingContextSentences = 1;
  static const maxSlidingContextSentences = 3;

  static const defaultTranslationStyleId = 'literary';
  static const double minTemperature = 0.0;
  static const double maxTemperature = 1.0;
  static const double defaultTemperature = 0.0;

  static double snapTemperature(double raw) =>
      ((raw * 10).round() / 10.0).clamp(minTemperature, maxTemperature).toDouble();

  final bool sentenceSplitEnabled;
  final SentenceMergeMode sentenceMergeMode;
  final bool sentenceInterleaveDisplay;
  final bool retranslateSingleSentence;
  final int maxTermsPerSentence;
  final bool injectTermAttributes;
  final bool injectTermNotes;
  final bool preserveInlineFormatTags;
  final bool slidingContextEnabled;
  final int slidingContextSentences;
  final String translationStyleId;
  final double temperature;
  final String customPromptTemplate;
  final Map<String, String> modelPromptTemplates;

  int get worldbookMaxChars => fixedWorldbookMaxCharsLimit;
  TranslationStyle get translationStyle =>
      TranslationStyle.byId(translationStyleId);

  String promptTemplateForModel(String modelKey) {
    final key = modelKey.trim().isEmpty ? defaultModelKey : modelKey.trim();
    final direct = modelPromptTemplates[key];
    if (direct != null) return direct;
    if (key == defaultModelKey) return customPromptTemplate;
    return '';
  }

  TranslationOptionsConfig withPromptTemplateForModel(
    String modelKey,
    String template,
  ) {
    final key = modelKey.trim().isEmpty ? defaultModelKey : modelKey.trim();
    final nextMap = <String, String>{...modelPromptTemplates};
    if (nextMap.isEmpty &&
        customPromptTemplate.trim().isNotEmpty &&
        key != defaultModelKey) {
      nextMap[defaultModelKey] = customPromptTemplate;
    }
    if (template.trim().isEmpty) {
      nextMap.remove(key);
    } else {
      nextMap[key] = template;
    }
    final nextDefault = nextMap[defaultModelKey] ??
        (key == defaultModelKey ? '' : customPromptTemplate);
    return copyWith(
      customPromptTemplate: nextDefault,
      modelPromptTemplates: Map<String, String>.unmodifiable(nextMap),
    );
  }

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
      final rawCtx = decoded['slidingContextSentences'];
      final ctxSentences = rawCtx is num
          ? rawCtx.toInt().clamp(
                minSlidingContextSentences,
                maxSlidingContextSentences,
              )
          : defaultSlidingContextSentences;
      final rawTemplate = decoded['customPromptTemplate'];
      final legacyTemplate = rawTemplate is String ? rawTemplate : '';
      final parsedModelTemplates = <String, String>{};
      final rawMap = decoded['modelPromptTemplates'];
      if (rawMap is Map) {
        for (final entry in rawMap.entries) {
          final k = '${entry.key}'.trim();
          final v = entry.value;
          if (k.isNotEmpty && v is String && v.trim().isNotEmpty) {
            parsedModelTemplates[k] = v;
          }
        }
      } else if (legacyTemplate.trim().isNotEmpty) {
        parsedModelTemplates[defaultModelKey] = legacyTemplate;
      }
      final rawTemp = decoded['temperature'];
      final snappedTemp = rawTemp is num
          ? snapTemperature(rawTemp.toDouble())
          : defaultTemperature;
      return TranslationOptionsConfig(
        sentenceSplitEnabled: decoded['sentenceSplitEnabled'] != false,
        sentenceMergeMode: SentenceMergeMode.fromId(
          decoded['sentenceMergeMode'] as String?,
        ),
        sentenceInterleaveDisplay: decoded['sentenceInterleaveDisplay'] == true,
        retranslateSingleSentence:
            decoded['retranslateSingleSentence'] == true,
        maxTermsPerSentence: maxTerms,
        injectTermAttributes: decoded['injectTermAttributes'] != false,
        injectTermNotes: decoded['injectTermNotes'] == true,
        preserveInlineFormatTags: decoded['preserveInlineFormatTags'] != false,
        slidingContextEnabled: decoded['slidingContextEnabled'] != false,
        slidingContextSentences: ctxSentences,
        translationStyleId:
            TranslationStyle.byId(decoded['translationStyleId'] as String?).id,
        temperature: snappedTemp,
        customPromptTemplate:
            parsedModelTemplates[defaultModelKey] ?? legacyTemplate,
        modelPromptTemplates: Map<String, String>.unmodifiable(
          parsedModelTemplates,
        ),
      );
    } catch (_) {
      return defaults;
    }
  }

  String encode() => jsonEncode(<String, Object?>{
        'sentenceSplitEnabled': sentenceSplitEnabled,
        'sentenceMergeMode': sentenceMergeMode.id,
        'sentenceInterleaveDisplay': sentenceInterleaveDisplay,
        'retranslateSingleSentence': retranslateSingleSentence,
        'maxTermsPerSentence': maxTermsPerSentence.clamp(
          minMaxTermsPerSentence,
          maxMaxTermsPerSentence,
        ),
        'injectTermAttributes': injectTermAttributes,
        'injectTermNotes': injectTermNotes,
        'preserveInlineFormatTags': preserveInlineFormatTags,
        'slidingContextEnabled': slidingContextEnabled,
        'slidingContextSentences': slidingContextSentences.clamp(
          minSlidingContextSentences,
          maxSlidingContextSentences,
        ),
        'translationStyleId': translationStyle.id,
        'temperature': snapTemperature(temperature),
        'customPromptTemplate': promptTemplateForModel(defaultModelKey),
        'modelPromptTemplates': modelPromptTemplates,
      });

  TranslationOptionsConfig copyWith({
    bool? sentenceSplitEnabled,
    SentenceMergeMode? sentenceMergeMode,
    bool? sentenceInterleaveDisplay,
    bool? retranslateSingleSentence,
    int? maxTermsPerSentence,
    bool? injectTermAttributes,
    bool? injectTermNotes,
    bool? preserveInlineFormatTags,
    bool? slidingContextEnabled,
    int? slidingContextSentences,
    String? translationStyleId,
    double? temperature,
    String? customPromptTemplate,
    Map<String, String>? modelPromptTemplates,
  }) {
    return TranslationOptionsConfig(
      sentenceSplitEnabled: sentenceSplitEnabled ?? this.sentenceSplitEnabled,
      sentenceMergeMode: sentenceMergeMode ?? this.sentenceMergeMode,
      sentenceInterleaveDisplay:
          sentenceInterleaveDisplay ?? this.sentenceInterleaveDisplay,
      retranslateSingleSentence:
          retranslateSingleSentence ?? this.retranslateSingleSentence,
      maxTermsPerSentence: (maxTermsPerSentence ?? this.maxTermsPerSentence)
          .clamp(minMaxTermsPerSentence, maxMaxTermsPerSentence),
      injectTermAttributes: injectTermAttributes ?? this.injectTermAttributes,
      injectTermNotes: injectTermNotes ?? this.injectTermNotes,
      preserveInlineFormatTags:
          preserveInlineFormatTags ?? this.preserveInlineFormatTags,
      slidingContextEnabled:
          slidingContextEnabled ?? this.slidingContextEnabled,
      slidingContextSentences:
          (slidingContextSentences ?? this.slidingContextSentences).clamp(
            minSlidingContextSentences,
            maxSlidingContextSentences,
          ),
      translationStyleId:
          TranslationStyle.byId(translationStyleId ?? this.translationStyleId)
              .id,
      temperature: snapTemperature(temperature ?? this.temperature),
      customPromptTemplate: customPromptTemplate ?? this.customPromptTemplate,
      modelPromptTemplates:
          modelPromptTemplates ?? this.modelPromptTemplates,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TranslationOptionsConfig &&
        other.sentenceSplitEnabled == sentenceSplitEnabled &&
        other.sentenceMergeMode == sentenceMergeMode &&
        other.sentenceInterleaveDisplay == sentenceInterleaveDisplay &&
        other.retranslateSingleSentence == retranslateSingleSentence &&
        other.maxTermsPerSentence == maxTermsPerSentence &&
        other.injectTermAttributes == injectTermAttributes &&
        other.injectTermNotes == injectTermNotes &&
        other.preserveInlineFormatTags == preserveInlineFormatTags &&
        other.slidingContextEnabled == slidingContextEnabled &&
        other.slidingContextSentences == slidingContextSentences &&
        other.translationStyleId == translationStyleId &&
        (other.temperature - temperature).abs() < 1e-6 &&
        other.customPromptTemplate == customPromptTemplate &&
        mapEquals(other.modelPromptTemplates, modelPromptTemplates);
  }

  @override
  int get hashCode => Object.hash(
        sentenceSplitEnabled,
        sentenceMergeMode,
        sentenceInterleaveDisplay,
        retranslateSingleSentence,
        maxTermsPerSentence,
        injectTermAttributes,
        injectTermNotes,
        preserveInlineFormatTags,
        slidingContextEnabled,
        slidingContextSentences,
        translationStyleId,
        (temperature * 10).round(),
        customPromptTemplate,
        Object.hashAllUnordered(
          modelPromptTemplates.entries.map((e) => Object.hash(e.key, e.value)),
        ),
      );
}
