import 'dart:convert';

import 'package:collection/collection.dart';

import 'model_profile.dart';
import 'sentence_splitter.dart';
import 'translation_style.dart';
import 'worldbook_config.dart';

/// 滑动上下文注入策略（P3.3 / 后续精简为仅原文开关）：
/// - `sourceOnly`（开启时唯一模式）：仅注入前文原文，防止上文错译连锁污染下文；
/// - `off`：关闭滑动上下文。
enum SlidingContextMode {
  sourceOnly('source_only', '仅原文', '只注入前几句原文，避免上文错译连锁污染下文'),
  sourceAndTarget('source_and_target', '仅原文', '已统一为仅注入原文（兼容旧配置）'),
  off('off', '关闭', '不注入滑动前文上下文');

  const SlidingContextMode(this.id, this.label, this.description);

  final String id;
  final String label;
  final String description;

  static SlidingContextMode fromId(String? raw, {bool? legacyEnabled}) {
    if (raw != null && raw.trim().isNotEmpty) {
      final clean = raw.trim();
      if (clean == off.id || clean == off.name) {
        return SlidingContextMode.off;
      }
      // Legacy `source_and_target` is unconditionally migrated to `sourceOnly`.
      if (clean == sourceOnly.id ||
          clean == sourceOnly.name ||
          clean == sourceAndTarget.id ||
          clean == sourceAndTarget.name) {
        return SlidingContextMode.sourceOnly;
      }
    }
    if (legacyEnabled == false) return SlidingContextMode.off;
    return SlidingContextMode.sourceOnly;
  }
}

/// P2.6/P2.7/P2.9/P3.3 翻译策略与显示格式配置：
/// - `sentenceSplitEnabled` / `sentenceMergeMode` / `maxTermsPerSentence` /
///   `injectTermAttributes` / `injectTermNotes` / `preserveInlineFormatTags` /
///   `slidingContextMode` / `slidingContextSentences` / `translationStyleId` /
///   `customPromptTemplate` 影响提示词构造与缓存指纹；
/// - `sentenceInterleaveDisplay`、`retranslateSingleSentence` 与 `temperature` 不进入翻译缓存键。
class TranslationOptionsConfig {
  const TranslationOptionsConfig({
    this.sentenceSplitEnabled = true,
    this.sentenceMergeMode = SentenceMergeMode.balanced,
    this.sentenceInterleaveDisplay = false,
    this.retranslateSingleSentence = false,
    this.maxTermsPerSentence = defaultMaxTermsPerSentence,
    this.injectTermAttributes = false,
    this.injectTermNotes = false,
    this.preserveInlineFormatTags = true,
    SlidingContextMode? slidingContextMode,
    bool? slidingContextEnabled,
    this.slidingContextSentences = defaultSlidingContextSentences,
    this.slidingContextMaxChars = defaultSlidingContextMaxChars,
    this.translationStyleId = defaultTranslationStyleId,
    this.temperature = defaultTemperature,
    this.customPromptTemplate = '',
    this.modelPromptTemplates = const <String, String>{},
    this.modelFamilyOverrides = const <String, String>{},
  }) : slidingContextMode =
            (slidingContextMode == SlidingContextMode.off ||
                    (slidingContextMode == null && slidingContextEnabled == false))
                ? SlidingContextMode.off
                : SlidingContextMode.sourceOnly;

  static const defaults = TranslationOptionsConfig();
  static const defaultModelKey = 'Hy-MT3-1.8B-Q8_0.gguf';
  static const defaultMaxTermsPerSentence = 12;
  static const minMaxTermsPerSentence = 5;
  static const maxMaxTermsPerSentence = 30;

  static const fixedWorldbookMaxCharsLimit = fixedWorldbookMaxChars;

  static const defaultSlidingContextSentences = 2;
  static const minSlidingContextSentences = 1;
  static const maxSlidingContextSentences = 6;

  static const defaultSlidingContextMaxChars = 300;
  static const minSlidingContextMaxChars = 100;
  static const maxSlidingContextMaxChars = 800;

  static const int optionsSchemaVersion = 2;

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
  final SlidingContextMode slidingContextMode;
  final int slidingContextSentences;
  final int slidingContextMaxChars;
  final String translationStyleId;
  final double temperature;
  final String customPromptTemplate;
  final Map<String, String> modelPromptTemplates;
  final Map<String, String> modelFamilyOverrides;

  ModelFamily? familyOverrideForModel(String modelKey) {
    final key = modelKey.trim().isEmpty ? defaultModelKey : modelKey.trim();
    return ModelFamily.tryFromId(modelFamilyOverrides[key]);
  }

  TranslationOptionsConfig withFamilyOverrideForModel(
    String modelKey,
    ModelFamily? family,
  ) {
    final key = modelKey.trim().isEmpty ? defaultModelKey : modelKey.trim();
    final nextMap = <String, String>{...modelFamilyOverrides};
    if (family == null) {
      nextMap.remove(key);
    } else {
      nextMap[key] = family.id;
    }
    return copyWith(
      modelFamilyOverrides: Map<String, String>.unmodifiable(nextMap),
    );
  }

  bool get slidingContextEnabled =>
      slidingContextMode != SlidingContextMode.off;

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
      final rawCtxChars = decoded['slidingContextMaxChars'];
      final ctxMaxChars = rawCtxChars is num
          ? rawCtxChars.toInt().clamp(
                minSlidingContextMaxChars,
                maxSlidingContextMaxChars,
              )
          : (rawCtx is num
                ? (ctxSentences * 150).clamp(
                    minSlidingContextMaxChars,
                    maxSlidingContextMaxChars,
                  )
                : defaultSlidingContextMaxChars);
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
      final parsedFamilyOverrides = <String, String>{};
      final rawFamilyMap = decoded['modelFamilyOverrides'];
      if (rawFamilyMap is Map) {
        for (final entry in rawFamilyMap.entries) {
          final k = '${entry.key}'.trim();
          final resolved = ModelFamily.tryFromId('${entry.value}');
          if (k.isNotEmpty && resolved != null) {
            parsedFamilyOverrides[k] = resolved.id;
          }
        }
      }
      final rawSchemaVersion = decoded['schemaVersion'];
      final isV2 = rawSchemaVersion is num && rawSchemaVersion.toInt() >= optionsSchemaVersion;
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
        // Migrate legacy v1 persisted settings away from term attribute injection.
        injectTermAttributes: isV2 && decoded['injectTermAttributes'] == true,
        injectTermNotes: isV2 && decoded['injectTermNotes'] == true,
        preserveInlineFormatTags: decoded['preserveInlineFormatTags'] != false,
        slidingContextMode: SlidingContextMode.fromId(
          decoded['slidingContextMode'] as String?,
          legacyEnabled: decoded['slidingContextEnabled'] as bool?,
        ),
        slidingContextSentences: ctxSentences,
        slidingContextMaxChars: ctxMaxChars,
        translationStyleId:
            TranslationStyle.byId(decoded['translationStyleId'] as String?).id,
        temperature: snappedTemp,
        customPromptTemplate:
            parsedModelTemplates[defaultModelKey] ?? legacyTemplate,
        modelPromptTemplates: Map<String, String>.unmodifiable(
          parsedModelTemplates,
        ),
        modelFamilyOverrides: Map<String, String>.unmodifiable(
          parsedFamilyOverrides,
        ),
      );
    } catch (_) {
      return defaults;
    }
  }

  String encode() => jsonEncode(<String, Object?>{
        'schemaVersion': optionsSchemaVersion,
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
        'slidingContextMode': slidingContextMode.id,
        'slidingContextEnabled': slidingContextEnabled,
        'slidingContextSentences': slidingContextSentences.clamp(
          minSlidingContextSentences,
          maxSlidingContextSentences,
        ),
        'slidingContextMaxChars': slidingContextMaxChars.clamp(
          minSlidingContextMaxChars,
          maxSlidingContextMaxChars,
        ),
        'translationStyleId': translationStyle.id,
        'temperature': snapTemperature(temperature),
        'customPromptTemplate': promptTemplateForModel(defaultModelKey),
        'modelPromptTemplates': modelPromptTemplates,
        if (modelFamilyOverrides.isNotEmpty)
          'modelFamilyOverrides': modelFamilyOverrides,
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
    SlidingContextMode? slidingContextMode,
    bool? slidingContextEnabled,
    int? slidingContextSentences,
    int? slidingContextMaxChars,
    String? translationStyleId,
    double? temperature,
    String? customPromptTemplate,
    Map<String, String>? modelPromptTemplates,
    Map<String, String>? modelFamilyOverrides,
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
      slidingContextMode: slidingContextMode ??
          (slidingContextEnabled == null
              ? this.slidingContextMode
              : (slidingContextEnabled
                  ? (this.slidingContextMode == SlidingContextMode.off
                      ? SlidingContextMode.sourceOnly
                      : this.slidingContextMode)
                  : SlidingContextMode.off)),
      slidingContextSentences:
          (slidingContextSentences ?? this.slidingContextSentences).clamp(
            minSlidingContextSentences,
            maxSlidingContextSentences,
          ),
      slidingContextMaxChars:
          (slidingContextMaxChars ?? this.slidingContextMaxChars).clamp(
            minSlidingContextMaxChars,
            maxSlidingContextMaxChars,
          ),
      translationStyleId:
          TranslationStyle.byId(translationStyleId ?? this.translationStyleId)
              .id,
      temperature: snapTemperature(temperature ?? this.temperature),
      customPromptTemplate: customPromptTemplate ?? this.customPromptTemplate,
      modelPromptTemplates:
          modelPromptTemplates ?? this.modelPromptTemplates,
      modelFamilyOverrides:
          modelFamilyOverrides ?? this.modelFamilyOverrides,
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
        other.slidingContextMode == slidingContextMode &&
        other.slidingContextSentences == slidingContextSentences &&
        other.slidingContextMaxChars == slidingContextMaxChars &&
        other.translationStyleId == translationStyleId &&
        (other.temperature - temperature).abs() < 1e-6 &&
        other.customPromptTemplate == customPromptTemplate &&
        const MapEquality<String, String>()
            .equals(other.modelPromptTemplates, modelPromptTemplates) &&
        const MapEquality<String, String>()
            .equals(other.modelFamilyOverrides, modelFamilyOverrides);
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
        slidingContextMode,
        slidingContextSentences,
        slidingContextMaxChars,
        translationStyleId,
        (temperature * 10).round(),
        customPromptTemplate,
        Object.hashAllUnordered(
          modelPromptTemplates.entries.map((e) => Object.hash(e.key, e.value)),
        ),
        Object.hashAllUnordered(
          modelFamilyOverrides.entries.map((e) => Object.hash(e.key, e.value)),
        ),
      );
}
