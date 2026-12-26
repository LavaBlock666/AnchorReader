import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/glossary_xlsx_codec.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:anchor_reader/domain/reader/navigation/reading_notes_codec.dart';
import 'package:anchor_reader/domain/translation/inline_format_tags.dart';
import 'package:anchor_reader/domain/translation/model_profile.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/post_replace_rules.dart';
import 'package:anchor_reader/domain/translation/prompt_budget.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:anchor_reader/domain/translation/worldbook_config.dart';
import 'package:llamadart/llamadart.dart';
import 'package:path/path.dart' as p;

const String defaultHyMt3StopToken = '<｜hy_place▁holder▁no▁2｜>';
const String defaultAppGuidanceHeader = PromptBuilder.guidanceHeader;

/// Configurable shorthand markers typed by the user in the Playground and
/// automatically converted to the app's single-token wire markers (`「」`/`『』`)
/// before prompt building and inference.
class InputMarkupConfig {
  const InputMarkupConfig({
    this.enabled = true,
    this.italicOpen = '*',
    this.italicClose = '*',
    this.boldOpen = '**',
    this.boldClose = '**',
  });

  static const defaults = InputMarkupConfig();

  final bool enabled;
  final String italicOpen;
  final String italicClose;
  final String boldOpen;
  final String boldClose;

  InputMarkupConfig copyWith({
    bool? enabled,
    String? italicOpen,
    String? italicClose,
    String? boldOpen,
    String? boldClose,
  }) {
    return InputMarkupConfig(
      enabled: enabled ?? this.enabled,
      italicOpen: italicOpen ?? this.italicOpen,
      italicClose: italicClose ?? this.italicClose,
      boldOpen: boldOpen ?? this.boldOpen,
      boldClose: boldClose ?? this.boldClose,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'enabled': enabled,
    'italicOpen': italicOpen,
    'italicClose': italicClose,
    'boldOpen': boldOpen,
    'boldClose': boldClose,
  };

  factory InputMarkupConfig.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    return InputMarkupConfig(
      enabled: raw['enabled'] != false,
      italicOpen: (raw['italicOpen'] as String?) ?? '*',
      italicClose: (raw['italicClose'] as String?) ?? '*',
      boldOpen: (raw['boldOpen'] as String?) ?? '**',
      boldClose: (raw['boldClose'] as String?) ?? '**',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is InputMarkupConfig &&
          other.enabled == enabled &&
          other.italicOpen == italicOpen &&
          other.italicClose == italicClose &&
          other.boldOpen == boldOpen &&
          other.boldClose == boldClose);

  @override
  int get hashCode =>
      Object.hash(enabled, italicOpen, italicClose, boldOpen, boldClose);
}

bool _isWireMarkerLiteral(String open, String close) {
  return open.contains(inlineItalicWireOpen) ||
      open.contains(inlineItalicWireClose) ||
      open.contains(inlineBoldWireOpen) ||
      open.contains(inlineBoldWireClose) ||
      close.contains(inlineItalicWireOpen) ||
      close.contains(inlineItalicWireClose) ||
      close.contains(inlineBoldWireOpen) ||
      close.contains(inlineBoldWireClose);
}

/// Converts user-entered shorthand markers (e.g. `*italic*`, `**bold**`,
/// `***both***`, `[i]...[/i]`, `%...%`) into canonical single-token wire
/// markers (`「...」` / `『...』`) sent to the model.
({String text, bool convertedItalic, bool convertedBold})
    convertInputMarkupToWire(String input, InputMarkupConfig cfg) {
  if (!cfg.enabled || input.isEmpty) {
    return (text: input, convertedItalic: false, convertedBold: false);
  }

  final iOpen = cfg.italicOpen;
  final iClose = cfg.italicClose;
  final bOpen = cfg.boldOpen;
  final bClose = cfg.boldClose;
  final useItalic =
      iOpen.isNotEmpty && iClose.isNotEmpty && !_isWireMarkerLiteral(iOpen, iClose);
  final useBold =
      bOpen.isNotEmpty && bClose.isNotEmpty && !_isWireMarkerLiteral(bOpen, bClose);

  var out = input;
  var convertedItalic = false;
  var convertedBold = false;

  // Handle combined triple-marker shorthand such as Markdown `***both***`.
  if (useItalic &&
      useBold &&
      bOpen == '$iOpen$iOpen' &&
      bClose == '$iClose$iClose') {
    final tripleOpen = '$iOpen$bOpen';
    final tripleClose = '$bClose$iClose';
    final tripleRe = RegExp(
      '${RegExp.escape(tripleOpen)}([^\\n]+?)${RegExp.escape(tripleClose)}',
    );
    out = out.replaceAllMapped(tripleRe, (m) {
      final inner = m.group(1)!;
      if (inner.trim().isEmpty) return m.group(0)!;
      convertedBold = true;
      convertedItalic = true;
      return '$inlineBoldWireOpen$inlineItalicWireOpen$inner$inlineItalicWireClose$inlineBoldWireClose';
    });
  }

  ({String text, bool hit}) replacePair(
    String src,
    String open,
    String close,
    String wireOpen,
    String wireClose,
  ) {
    var hit = false;
    final re = RegExp(
      '${RegExp.escape(open)}([^\\n]+?)${RegExp.escape(close)}',
    );
    final replaced = src.replaceAllMapped(re, (m) {
      final inner = m.group(1)!;
      if (inner.trim().isEmpty) return m.group(0)!;
      hit = true;
      return '$wireOpen$inner$wireClose';
    });
    return (text: replaced, hit: hit);
  }

  final steps = <({
    bool isBold,
    String open,
    String close,
    String wireOpen,
    String wireClose,
  })>[
    if (useBold)
      (
        isBold: true,
        open: bOpen,
        close: bClose,
        wireOpen: inlineBoldWireOpen,
        wireClose: inlineBoldWireClose,
      ),
    if (useItalic)
      (
        isBold: false,
        open: iOpen,
        close: iClose,
        wireOpen: inlineItalicWireOpen,
        wireClose: inlineItalicWireClose,
      ),
  ]..sort((a, b) {
      final lenCmp = b.open.length.compareTo(a.open.length);
      if (lenCmp != 0) return lenCmp;
      if (a.isBold == b.isBold) return 0;
      return a.isBold ? -1 : 1;
    });

  for (final step in steps) {
    final res = replacePair(
      out,
      step.open,
      step.close,
      step.wireOpen,
      step.wireClose,
    );
    out = res.text;
    if (res.hit) {
      if (step.isBold) {
        convertedBold = true;
      } else {
        convertedItalic = true;
      }
    }
  }

  // Also convert literal HTML <i>/<b> pairs even when the shorthand preset is
  // Markdown/custom, so pasted EPUB snippets convert & fold seamlessly.
  if (out.contains('<')) {
    final htmlBold = replacePair(
      out,
      '<b>',
      '</b>',
      inlineBoldWireOpen,
      inlineBoldWireClose,
    );
    out = htmlBold.text;
    if (htmlBold.hit) convertedBold = true;
    final htmlItalic = replacePair(
      out,
      '<i>',
      '</i>',
      inlineItalicWireOpen,
      inlineItalicWireClose,
    );
    out = htmlItalic.text;
    if (htmlItalic.hit) convertedItalic = true;
  }

  return (
    text: out,
    convertedItalic: convertedItalic,
    convertedBold: convertedBold,
  );
}

class SamplingConfig {
  const SamplingConfig({
    this.temp = 0.0,
    this.topP = 0.6,
    this.topK = 20,
    this.penalty = 1.05,
    this.maxTokens = 1024,
    this.stopSequences = const <String>[defaultHyMt3StopToken],
    this.foreignScriptRetry = true,
  });

  static const defaults = SamplingConfig();

  final double temp;
  final double topP;
  final int topK;
  final double penalty;
  final int maxTokens;
  final List<String> stopSequences;
  final bool foreignScriptRetry;

  SamplingConfig copyWith({
    double? temp,
    double? topP,
    int? topK,
    double? penalty,
    int? maxTokens,
    List<String>? stopSequences,
    bool? foreignScriptRetry,
  }) {
    return SamplingConfig(
      temp: temp ?? this.temp,
      topP: topP ?? this.topP,
      topK: topK ?? this.topK,
      penalty: penalty ?? this.penalty,
      maxTokens: maxTokens ?? this.maxTokens,
      stopSequences: stopSequences ?? this.stopSequences,
      foreignScriptRetry: foreignScriptRetry ?? this.foreignScriptRetry,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'temp': temp,
    'topP': topP,
    'topK': topK,
    'penalty': penalty,
    'maxTokens': maxTokens,
    'stopSequences': stopSequences,
    'foreignScriptRetry': foreignScriptRetry,
  };

  factory SamplingConfig.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final stops = raw['stopSequences'];
    final stopList = stops is List
        ? stops
              .map((e) => '$e')
              .where((e) => e.isNotEmpty)
              .toList(growable: false)
        : const <String>[defaultHyMt3StopToken];
    return SamplingConfig(
      temp: ((raw['temp'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 2.0),
      topP: ((raw['topP'] as num?)?.toDouble() ?? 0.6).clamp(0.01, 1.0),
      topK: ((raw['topK'] as num?)?.toInt() ?? 20).clamp(1, 200),
      penalty: ((raw['penalty'] as num?)?.toDouble() ?? 1.05).clamp(0.8, 2.0),
      maxTokens: ((raw['maxTokens'] as num?)?.toInt() ?? 1024).clamp(32, 4096),
      stopSequences: stopList,
      foreignScriptRetry: raw['foreignScriptRetry'] != false,
    );
  }
}

class PlaygroundGlossaryEntry {
  const PlaygroundGlossaryEntry({
    required this.id,
    required this.source,
    required this.target,
    this.mode = GlossaryTermMode.fixed,
    this.typeKey = 'character',
    this.typeLabel = '角色名',
    this.attributes = const <String, String>{},
    this.note = '',
    this.priority = 10,
    this.active = true,
    this.caseSensitive = false,
    this.groupName = '',
    this.scope = GlossaryScope.book,
    this.sourceAliases = const <String>[],
    this.variants = const <String>[],
  });

  final String id;
  final String source;
  final String target;
  final GlossaryTermMode mode;
  final String typeKey;
  final String typeLabel;
  final Map<String, String> attributes;
  final String note;
  final int priority;
  final bool active;
  final bool caseSensitive;
  final String groupName;
  final GlossaryScope scope;
  final List<String> sourceAliases;
  final List<String> variants;

  GlossaryTerm toGlossaryTerm({String bookId = 'playground'}) {
    final now = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    final isCol = scope == GlossaryScope.collection;
    return GlossaryTerm(
      id: id,
      bookId: isCol ? null : bookId,
      collectionId: isCol ? 'playground_collection' : null,
      source: source,
      target: target,
      typeKey: typeKey,
      typeLabel: typeLabel.trim().isEmpty ? termTypeLabelFor(typeKey) : typeLabel,
      mode: mode,
      groupName: groupName,
      note: note,
      priority: priority,
      active: active,
      caseSensitive: caseSensitive,
      attributes: attributes,
      createdAt: now,
      updatedAt: now,
      sourceAliases: sourceAliases,
      variants: variants,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'source': source,
    'target': target,
    'mode': mode.id,
    'typeKey': typeKey,
    'typeLabel': typeLabel,
    'attributes': attributes,
    'note': note,
    'priority': priority,
    'active': active,
    'caseSensitive': caseSensitive,
    'groupName': groupName,
    'scope': scope == GlossaryScope.collection ? 'collection' : 'book',
    'sourceAliases': sourceAliases,
    'variants': variants,
  };

  factory PlaygroundGlossaryEntry.fromJson(Object? raw, {int fallbackIdx = 0}) {
    if (raw is! Map) {
      return PlaygroundGlossaryEntry(
        id: 't$fallbackIdx',
        source: '',
        target: '',
      );
    }
    final rawAttrs = raw['attributes'];
    final attrs = <String, String>{};
    if (rawAttrs is Map) {
      for (final e in rawAttrs.entries) {
        final k = '${e.key}'.trim();
        final v = '${e.value}'.trim();
        if (k.isNotEmpty && v.isNotEmpty) attrs[k] = v;
      }
    }
    final rawAliases = raw['sourceAliases'];
    final sourceAliases = rawAliases is List
        ? rawAliases
              .map((e) => '$e'.trim())
              .where((e) => e.isNotEmpty)
              .toList(growable: false)
        : const <String>[];
    final rawVariants = raw['variants'];
    final variants = rawVariants is List
        ? rawVariants
              .map((e) => '$e'.trim())
              .where((e) => e.isNotEmpty)
              .toList(growable: false)
        : const <String>[];
    final typeKey = (raw['typeKey'] as String?)?.trim().isNotEmpty == true
        ? (raw['typeKey'] as String).trim()
        : 'character';
    final typeLabel = (raw['typeLabel'] as String?)?.trim().isNotEmpty == true
        ? (raw['typeLabel'] as String).trim()
        : termTypeLabelFor(typeKey);
    final rawScope = ((raw['scope'] as String?) ?? '').trim().toLowerCase();
    final scope =
        (rawScope == 'collection' || rawScope == '本合集' || rawScope == '合集')
        ? GlossaryScope.collection
        : GlossaryScope.book;
    return PlaygroundGlossaryEntry(
      id: (raw['id'] as String?)?.trim().isNotEmpty == true
          ? (raw['id'] as String).trim()
          : 't$fallbackIdx',
      source: (raw['source'] as String?)?.trim() ?? '',
      target: (raw['target'] as String?)?.trim() ?? '',
      mode: GlossaryTermMode.fromId(raw['mode'] as String?),
      typeKey: typeKey,
      typeLabel: typeLabel,
      attributes: attrs,
      note: (raw['note'] as String?)?.trim() ?? '',
      priority: (raw['priority'] as num?)?.toInt() ?? 10,
      active: raw['active'] != false,
      caseSensitive: raw['caseSensitive'] == true,
      groupName: (raw['groupName'] as String?)?.trim() ?? '',
      scope: scope,
      sourceAliases: sourceAliases,
      variants: variants,
    );
  }
}

/// Controls optional in-playground paragraph sentence splitting simulation.
class PlaygroundSplitConfig {
  const PlaygroundSplitConfig({
    this.mode = 'off',
    this.targetMergeChars = 180,
    this.maxSentenceChars = 320,
    this.minFragmentChars = SentenceSplitter.defaultMinFragmentChars,
    this.maxTermsPerChunk = SentenceSplitter.defaultSafeTermsPerChunk,
  });

  static const defaults = PlaygroundSplitConfig();

  /// `'off'` | `'app_current'` | `'term_capped'` | `'single_fixed'` (alias) | `'no_isolation'` | `'fine'` | `'long_chunk'`.
  final String mode;
  final int targetMergeChars;
  final int maxSentenceChars;
  final int minFragmentChars;
  final int maxTermsPerChunk;

  PlaygroundSplitConfig copyWith({
    String? mode,
    int? targetMergeChars,
    int? maxSentenceChars,
    int? minFragmentChars,
    int? maxTermsPerChunk,
  }) =>
      PlaygroundSplitConfig(
        mode: mode ?? this.mode,
        targetMergeChars: targetMergeChars ?? this.targetMergeChars,
        maxSentenceChars: maxSentenceChars ?? this.maxSentenceChars,
        minFragmentChars: minFragmentChars ?? this.minFragmentChars,
        maxTermsPerChunk: maxTermsPerChunk ?? this.maxTermsPerChunk,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode,
    'targetMergeChars': targetMergeChars,
    'maxSentenceChars': maxSentenceChars,
    'minFragmentChars': minFragmentChars,
    'maxTermsPerChunk': maxTermsPerChunk,
  };

  factory PlaygroundSplitConfig.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final rawMode = (raw['mode'] as String?)?.trim() ?? 'off';
    final mode = switch (rawMode) {
      'app_current' || 'term_capped' || 'no_isolation' || 'fine' || 'long_chunk' => rawMode,
      'single_fixed' => 'term_capped',
      _ => 'off',
    };
    return PlaygroundSplitConfig(
      mode: mode,
      targetMergeChars: ((raw['targetMergeChars'] as num?)?.toInt() ?? 180)
          .clamp(60, 2000),
      maxSentenceChars: ((raw['maxSentenceChars'] as num?)?.toInt() ?? 320)
          .clamp(120, 4000),
      minFragmentChars: ((raw['minFragmentChars'] as num?)?.toInt() ??
              SentenceSplitter.defaultMinFragmentChars)
          .clamp(0, 60),
      maxTermsPerChunk: ((raw['maxTermsPerChunk'] as num?)?.toInt() ??
              SentenceSplitter.defaultSafeTermsPerChunk)
          .clamp(0, 30),
    );
  }
}

/// Controls optional lookahead (`nextContext`) injection for A/B experiments.
class PlaygroundLookaheadConfig {
  const PlaygroundLookaheadConfig({
    this.mode = 'off',
    this.header = defaultHeader,
    this.maxChars = 320,
  });

  static const String defaultHeader = '后文参考（仅作语境参考，切勿翻译）：';
  static const defaults = PlaygroundLookaheadConfig();

  /// `'off'` | `'fallback_when_no_prev'` | `'always'`.
  final String mode;
  final String header;
  final int maxChars;

  PlaygroundLookaheadConfig copyWith({
    String? mode,
    String? header,
    int? maxChars,
  }) =>
      PlaygroundLookaheadConfig(
        mode: mode ?? this.mode,
        header: header ?? this.header,
        maxChars: maxChars ?? this.maxChars,
      );

  Map<String, Object?> toJson() => <String, Object?>{
    'mode': mode,
    'header': header,
    'maxChars': maxChars,
  };

  factory PlaygroundLookaheadConfig.fromJson(Object? raw) {
    if (raw is! Map) return defaults;
    final rawMode = (raw['mode'] as String?)?.trim() ?? 'off';
    final mode = switch (rawMode) {
      'fallback_when_no_prev' || 'always' => rawMode,
      _ => 'off',
    };
    final header = (raw['header'] as String?)?.trim();
    return PlaygroundLookaheadConfig(
      mode: mode,
      header: (header == null || header.isEmpty) ? defaultHeader : header,
      maxChars: ((raw['maxChars'] as num?)?.toInt() ?? 320).clamp(40, 1200),
    );
  }
}

class PlaygroundCase {
  const PlaygroundCase({
    required this.id,
    required this.label,
    required this.source,
    this.group = '',
    this.contextEntries = const <ContextSentenceEntry>[],
    this.nextContext = '',
    this.rawPromptOverride,
    this.expectItalic = false,
    this.expectBold = false,
    this.invertItalic = false,
    this.expectedOutput = '',
    this.reviewNote = '',
    this.preferencesOverride,
    this.glossaryOverride,
    this.customPromptTemplateOverride,
    this.guidanceHeaderOverride,
    this.contextMaxCharsOverride,
    this.contextSizeOverride,
    this.injectTermAttributesOverride,
    this.injectTermNotesOverride,
    this.slidingContextModeOverride,
    this.meta = const <String, Object?>{},
  });

  final String id;
  final String label;
  final String source;
  final String group;
  final List<ContextSentenceEntry> contextEntries;
  final String nextContext;
  final String? rawPromptOverride;
  final bool expectItalic;
  final bool expectBold;
  final bool invertItalic;
  final String expectedOutput;
  final String reviewNote;
  final List<String>? preferencesOverride;
  final List<PlaygroundGlossaryEntry>? glossaryOverride;
  final String? customPromptTemplateOverride;
  final String? guidanceHeaderOverride;
  final int? contextMaxCharsOverride;
  final int? contextSizeOverride;
  final bool? injectTermAttributesOverride;
  final bool? injectTermNotesOverride;
  final SlidingContextMode? slidingContextModeOverride;
  final Map<String, Object?> meta;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'label': label,
    'source': source,
    if (group.isNotEmpty) 'group': group,
    'contextEntries': [
      for (final e in contextEntries)
        <String, Object?>{
          'source': e.source,
          if (e.target != null && e.target!.trim().isNotEmpty)
            'target': e.target,
        },
    ],
    if (nextContext.trim().isNotEmpty) 'nextContext': nextContext,
    if (rawPromptOverride != null) 'rawPromptOverride': rawPromptOverride,
    'expectItalic': expectItalic,
    'expectBold': expectBold,
    'invertItalic': invertItalic,
    if (expectedOutput.isNotEmpty) 'expectedOutput': expectedOutput,
    if (reviewNote.isNotEmpty) 'reviewNote': reviewNote,
    if (preferencesOverride != null) 'preferencesOverride': preferencesOverride,
    if (glossaryOverride != null)
      'glossaryOverride': [for (final g in glossaryOverride!) g.toJson()],
    if (customPromptTemplateOverride != null)
      'customPromptTemplateOverride': customPromptTemplateOverride,
    if (guidanceHeaderOverride != null)
      'guidanceHeaderOverride': guidanceHeaderOverride,
    if (contextMaxCharsOverride != null)
      'contextMaxCharsOverride': contextMaxCharsOverride,
    if (contextSizeOverride != null) 'contextSizeOverride': contextSizeOverride,
    if (injectTermAttributesOverride != null)
      'injectTermAttributesOverride': injectTermAttributesOverride,
    if (injectTermNotesOverride != null)
      'injectTermNotesOverride': injectTermNotesOverride,
    if (slidingContextModeOverride != null)
      'slidingContextModeOverride': slidingContextModeOverride!.id,
    if (meta.isNotEmpty) 'meta': meta,
  };

  factory PlaygroundCase.fromJson(Object? raw, {int fallbackIdx = 0}) {
    if (raw is! Map) {
      return PlaygroundCase(id: 'c$fallbackIdx', label: '样例', source: '');
    }
    final ctxList = _decodeContextEntries(raw['contextEntries']);
    final prefsOverride = raw['preferencesOverride'] is List
        ? (raw['preferencesOverride'] as List)
              .map((e) => '$e')
              .where((e) => e.trim().isNotEmpty)
              .toList(growable: false)
        : null;
    final glossaryOverride = raw['glossaryOverride'] is List
        ? [
            for (var i = 0; i < (raw['glossaryOverride'] as List).length; i++)
              PlaygroundGlossaryEntry.fromJson(
                (raw['glossaryOverride'] as List)[i],
                fallbackIdx: i,
              ),
          ]
        : null;
    final rawMeta = raw['meta'];
    return PlaygroundCase(
      id: (raw['id'] as String?)?.trim().isNotEmpty == true
          ? (raw['id'] as String).trim()
          : 'c$fallbackIdx',
      label: (raw['label'] as String?)?.trim().isNotEmpty == true
          ? (raw['label'] as String).trim()
          : '样例 ${fallbackIdx + 1}',
      source: (raw['source'] as String?) ?? '',
      group: (raw['group'] as String?)?.trim() ?? '',
      contextEntries: ctxList,
      nextContext: (raw['nextContext'] as String?) ?? '',
      rawPromptOverride: raw['rawPromptOverride'] as String?,
      expectItalic: raw['expectItalic'] == true,
      expectBold: raw['expectBold'] == true,
      invertItalic: raw['invertItalic'] == true,
      expectedOutput: (raw['expectedOutput'] as String?) ?? '',
      reviewNote: (raw['reviewNote'] as String?) ?? '',
      preferencesOverride: prefsOverride,
      glossaryOverride: glossaryOverride,
      customPromptTemplateOverride:
          raw['customPromptTemplateOverride'] as String?,
      guidanceHeaderOverride: raw['guidanceHeaderOverride'] as String?,
      contextMaxCharsOverride: (raw['contextMaxCharsOverride'] as num?)?.toInt(),
      contextSizeOverride: (raw['contextSizeOverride'] as num?)?.toInt(),
      injectTermAttributesOverride:
          raw['injectTermAttributesOverride'] as bool?,
      injectTermNotesOverride: raw['injectTermNotesOverride'] as bool?,
      slidingContextModeOverride: raw['slidingContextModeOverride'] is String
          ? SlidingContextMode.fromId(
              raw['slidingContextModeOverride'] as String,
            )
          : null,
      meta: rawMeta is Map
          ? Map<String, Object?>.from(rawMeta)
          : const <String, Object?>{},
    );
  }
}

List<ContextSentenceEntry> _decodeContextEntries(Object? raw) {
  if (raw is! List) return const <ContextSentenceEntry>[];
  final out = <ContextSentenceEntry>[];
  for (final item in raw) {
    if (item is String) {
      final clean = item.trim();
      if (clean.isNotEmpty) out.add(ContextSentenceEntry(source: clean));
    } else if (item is Map) {
      final src = (item['source'] as String?)?.trim() ?? '';
      if (src.isEmpty) continue;
      final tgt = (item['target'] as String?)?.trim();
      out.add(
        ContextSentenceEntry(
          source: src,
          target: (tgt == null || tgt.isEmpty) ? null : tgt,
        ),
      );
    }
  }
  return out;
}

class PlaygroundSessionConfig {
  const PlaygroundSessionConfig({
    this.modelPath = defaultModelPath,
    this.runtimeConfig = ModelRuntimeConfig.defaults,
    this.translationOptions = TranslationOptionsConfig.defaults,
    this.sampling = SamplingConfig.defaults,
    this.worldbook = '',
    this.preferences = const <String>[],
    this.postReplace = PostReplaceBundle.empty,
    this.contextEntries = const <ContextSentenceEntry>[],
    this.glossary = const <PlaygroundGlossaryEntry>[],
    this.rawPromptMode = false,
    this.rawPromptText = '',
    this.contextMaxChars = PromptBudget.slidingContextMaxChars,
    this.inputMarkup = InputMarkupConfig.defaults,
    this.splitConfig = PlaygroundSplitConfig.defaults,
    this.lookaheadConfig = PlaygroundLookaheadConfig.defaults,
    this.cases = const <PlaygroundCase>[],
    this.splitCases = const <PlaygroundCase>[],
  });

  static const String defaultModelPath = 'models/Hy-MT3-1.8B-Q8_0.gguf';

  final String modelPath;
  final ModelRuntimeConfig runtimeConfig;
  final TranslationOptionsConfig translationOptions;
  final SamplingConfig sampling;
  final String worldbook;
  final List<String> preferences;
  final PostReplaceBundle postReplace;
  final List<ContextSentenceEntry> contextEntries;
  final List<PlaygroundGlossaryEntry> glossary;
  final bool rawPromptMode;
  final String rawPromptText;
  final int contextMaxChars;
  final InputMarkupConfig inputMarkup;
  final PlaygroundSplitConfig splitConfig;
  final PlaygroundLookaheadConfig lookaheadConfig;
  final List<PlaygroundCase> cases;
  final List<PlaygroundCase> splitCases;

  PlaygroundSessionConfig copyWith({
    String? modelPath,
    ModelRuntimeConfig? runtimeConfig,
    TranslationOptionsConfig? translationOptions,
    SamplingConfig? sampling,
    String? worldbook,
    List<String>? preferences,
    PostReplaceBundle? postReplace,
    List<ContextSentenceEntry>? contextEntries,
    List<PlaygroundGlossaryEntry>? glossary,
    bool? rawPromptMode,
    String? rawPromptText,
    int? contextMaxChars,
    InputMarkupConfig? inputMarkup,
    PlaygroundSplitConfig? splitConfig,
    PlaygroundLookaheadConfig? lookaheadConfig,
    List<PlaygroundCase>? cases,
    List<PlaygroundCase>? splitCases,
  }) {
    return PlaygroundSessionConfig(
      modelPath: modelPath ?? this.modelPath,
      runtimeConfig: runtimeConfig ?? this.runtimeConfig,
      translationOptions: translationOptions ?? this.translationOptions,
      sampling: sampling ?? this.sampling,
      worldbook: worldbook ?? this.worldbook,
      preferences: preferences ?? this.preferences,
      postReplace: postReplace ?? this.postReplace,
      contextEntries: contextEntries ?? this.contextEntries,
      glossary: glossary ?? this.glossary,
      rawPromptMode: rawPromptMode ?? this.rawPromptMode,
      rawPromptText: rawPromptText ?? this.rawPromptText,
      contextMaxChars: contextMaxChars ?? this.contextMaxChars,
      inputMarkup: inputMarkup ?? this.inputMarkup,
      splitConfig: splitConfig ?? this.splitConfig,
      lookaheadConfig: lookaheadConfig ?? this.lookaheadConfig,
      cases: cases ?? this.cases,
      splitCases: splitCases ?? this.splitCases,
    );
  }

  Map<String, Object?> toJson() => <String, Object?>{
    'modelPath': modelPath,
    'runtimeConfig': runtimeConfig.toJson(),
    'translationOptions': jsonDecode(translationOptions.encode()),
    'sampling': sampling.toJson(),
    'worldbook': worldbook,
    'preferences': preferences,
    if (!postReplace.isEmpty) 'postReplace': postReplace.toJson(),
    'contextEntries': [
      for (final e in contextEntries)
        <String, Object?>{
          'source': e.source,
          if (e.target != null && e.target!.trim().isNotEmpty)
            'target': e.target,
        },
    ],
    'glossary': [for (final g in glossary) g.toJson()],
    'rawPromptMode': rawPromptMode,
    'rawPromptText': rawPromptText,
    'contextMaxChars': contextMaxChars,
    'inputMarkup': inputMarkup.toJson(),
    'splitConfig': splitConfig.toJson(),
    'lookaheadConfig': lookaheadConfig.toJson(),
    'cases': [for (final c in cases) c.toJson()],
    if (splitCases.isNotEmpty)
      'splitCases': [for (final c in splitCases) c.toJson()],
  };

  factory PlaygroundSessionConfig.fromJson(Object? raw) {
    if (raw is! Map) return const PlaygroundSessionConfig();
    final rtRaw = raw['runtimeConfig'];
    final runtime = rtRaw is Map
        ? ModelRuntimeConfig.parse(jsonEncode(rtRaw))
        : rtRaw is String
        ? ModelRuntimeConfig.parse(rtRaw)
        : ModelRuntimeConfig.defaults;
    final optRaw = raw['translationOptions'];
    final options = optRaw is Map
        ? TranslationOptionsConfig.parse(jsonEncode(optRaw))
        : optRaw is String
        ? TranslationOptionsConfig.parse(optRaw)
        : TranslationOptionsConfig.defaults;
    final prefs = raw['preferences'] is List
        ? (raw['preferences'] as List)
              .map((e) => '$e'.trim())
              .where((e) => e.isNotEmpty)
              .toList(growable: false)
        : const <String>[];
    final glossary = raw['glossary'] is List
        ? [
            for (var i = 0; i < (raw['glossary'] as List).length; i++)
              PlaygroundGlossaryEntry.fromJson(
                (raw['glossary'] as List)[i],
                fallbackIdx: i,
              ),
          ]
        : const <PlaygroundGlossaryEntry>[];
    final cases = raw['cases'] is List
        ? [
            for (var i = 0; i < (raw['cases'] as List).length; i++)
              PlaygroundCase.fromJson(
                (raw['cases'] as List)[i],
                fallbackIdx: i,
              ),
          ]
        : const <PlaygroundCase>[];
    final splitCases = raw['splitCases'] is List
        ? [
            for (var i = 0; i < (raw['splitCases'] as List).length; i++)
              PlaygroundCase.fromJson(
                (raw['splitCases'] as List)[i],
                fallbackIdx: i,
              ),
          ]
        : const <PlaygroundCase>[];
    final modelPath = (raw['modelPath'] as String?)?.trim().isNotEmpty == true
        ? (raw['modelPath'] as String).trim()
        : defaultModelPath;
    return PlaygroundSessionConfig(
      modelPath: modelPath,
      runtimeConfig: runtime,
      translationOptions: options,
      sampling: SamplingConfig.fromJson(raw['sampling']),
      worldbook: (raw['worldbook'] as String?) ?? '',
      preferences: prefs,
      postReplace: PostReplaceBundle.fromJson(raw['postReplace']),
      contextEntries: _decodeContextEntries(raw['contextEntries']),
      glossary: glossary,
      rawPromptMode: raw['rawPromptMode'] == true,
      rawPromptText: (raw['rawPromptText'] as String?) ?? '',
      contextMaxChars: ((raw['contextMaxChars'] as num?)?.toInt() ??
              PromptBudget.slidingContextMaxChars)
          .clamp(80, 2000),
      inputMarkup: InputMarkupConfig.fromJson(raw['inputMarkup']),
      splitConfig: PlaygroundSplitConfig.fromJson(raw['splitConfig']),
      lookaheadConfig:
          PlaygroundLookaheadConfig.fromJson(raw['lookaheadConfig']),
      cases: cases,
      splitCases: splitCases,
    );
  }
}

/// Parses JSON copied from App's `TranslationDebugRecord.toPrettyJson()`.
PlaygroundSessionConfig importFromAppDebugJson(String rawJson) {
  final decoded = jsonDecode(rawJson);
  if (decoded is! Map) {
    throw const FormatException('调试 JSON 根节点必须是对象');
  }
  final sourceText = (decoded['sourceText'] as String?) ?? '';
  final taggedSource = (decoded['taggedSourceText'] as String?) ?? sourceText;
  final promptUser = (decoded['promptUser'] as String?) ?? '';
  final styleId = (decoded['styleId'] as String?) ?? 'literary';
  final temp = ((decoded['temperature'] as num?)?.toDouble() ?? 0.0);
  final topP = ((decoded['topP'] as num?)?.toDouble() ?? 0.6);
  final topK = ((decoded['topK'] as num?)?.toInt() ?? 20);
  final penalty = ((decoded['penalty'] as num?)?.toDouble() ?? 1.05);
  final maxTokens = ((decoded['maxTokens'] as num?)?.toInt() ?? 1024);
  final contextSize = ((decoded['contextSize'] as num?)?.toInt() ?? 2048);

  final ctxRaw = decoded['contextEntries'];
  final ctxEntries = <ContextSentenceEntry>[];
  if (ctxRaw is List) {
    for (final item in ctxRaw) {
      if (item is String && item.trim().isNotEmpty) {
        final parts = item.split(' —— ');
        if (parts.length >= 2) {
          ctxEntries.add(
            ContextSentenceEntry(
              source: parts.first.trim(),
              target: parts.sublist(1).join(' —— ').trim(),
            ),
          );
        } else {
          ctxEntries.add(ContextSentenceEntry(source: item.trim()));
        }
      } else if (item is Map) {
        final src = (item['source'] as String?)?.trim() ?? '';
        if (src.isNotEmpty) {
          ctxEntries.add(
            ContextSentenceEntry(
              source: src,
              target: (item['target'] as String?)?.trim(),
            ),
          );
        }
      }
    }
  }

  final hasItalic =
      taggedSource.contains(inlineItalicWireOpen) ||
      taggedSource.contains(inlineItalicWireClose) ||
      taggedSource.contains('<i>') ||
      taggedSource.contains('<I>');
  final hasBold =
      taggedSource.contains(inlineBoldWireOpen) ||
      taggedSource.contains(inlineBoldWireClose) ||
      taggedSource.contains('<b>') ||
      taggedSource.contains('<B>');

  final blockKey = (decoded['blockKey'] as String?) ?? 'debug_import';
  final id = decoded['id'] ?? '';
  final runtime = ModelRuntimeConfig.defaults.copyWith(
    contextSize: contextSize,
  );
  final options = TranslationOptionsConfig.defaults.copyWith(
    translationStyleId: styleId,
    temperature: temp,
    slidingContextMode: ctxEntries.isEmpty
        ? SlidingContextMode.off
        : SlidingContextMode.sourceOnly,
  );

  return PlaygroundSessionConfig(
    runtimeConfig: runtime,
    translationOptions: options,
    sampling: SamplingConfig(
      temp: temp,
      topP: topP,
      topK: topK,
      penalty: penalty,
      maxTokens: maxTokens,
    ),
    contextEntries: ctxEntries,
    rawPromptMode: promptUser.trim().isNotEmpty,
    rawPromptText: promptUser,
    cases: [
      PlaygroundCase(
        id: 'debug_${id == '' ? '1' : id}',
        label: '导入调试记录 ($blockKey)',
        source: taggedSource.isNotEmpty ? taggedSource : sourceText,
        contextEntries: ctxEntries,
        expectItalic: hasItalic,
        expectBold: hasBold,
        rawPromptOverride: promptUser.trim().isNotEmpty ? promptUser : null,
      ),
    ],
  );
}

/// Parsed result from an AnchorReader-format `.xlsx` glossary workbook.
class PlaygroundXlsxImportResult {
  const PlaygroundXlsxImportResult({
    required this.entries,
    required this.worldbook,
    this.worldbookEnabled = true,
    required this.preferences,
    this.postReplace = PostReplaceBundle.empty,
    required this.hasExtras,
    required this.skippedLines,
    required this.warnings,
  });

  final List<PlaygroundGlossaryEntry> entries;
  final String worldbook;
  final bool worldbookEnabled;
  final List<String> preferences;
  final PostReplaceBundle postReplace;
  final bool hasExtras;
  final int skippedLines;
  final List<String> warnings;

  int get withAliasesCount =>
      entries.where((e) => e.sourceAliases.isNotEmpty).length;
  int get withVariantsCount =>
      entries.where((e) => e.variants.isNotEmpty).length;
  int get withAttributesCount =>
      entries.where((e) => e.attributes.isNotEmpty).length;
  int get guidanceCount =>
      entries.where((e) => e.mode == GlossaryTermMode.guidance).length;
  int get inactiveCount => entries.where((e) => !e.active).length;

  Map<String, Object?> toJson() => <String, Object?>{
    'entries': [for (final e in entries) e.toJson()],
    'worldbook': worldbook,
    'worldbookEnabled': worldbookEnabled,
    'preferences': preferences,
    'postReplace': postReplace.toJson(),
    'hasExtras': hasExtras,
    'importedCount': entries.length,
    'withAliasesCount': withAliasesCount,
    'withVariantsCount': withVariantsCount,
    'withAttributesCount': withAttributesCount,
    'guidanceCount': guidanceCount,
    'inactiveCount': inactiveCount,
    'skippedLines': skippedLines,
    'warnings': warnings,
  };
}

/// Imports glossary entries plus optional Sheet 2 worldbook/preferences from
/// an AnchorReader `.xlsx` workbook using the app's exact `parseGlossaryXlsx`.
PlaygroundXlsxImportResult importGlossaryFromXlsxBytes(Uint8List bytes) {
  final parsed = parseGlossaryXlsx(bytes, defaultScope: GlossaryScope.book);
  final entries = <PlaygroundGlossaryEntry>[];
  for (var i = 0; i < parsed.entries.length; i++) {
    final d = parsed.entries[i].draft;
    entries.add(
      PlaygroundGlossaryEntry(
        id: 'xlsx_${i}_${d.source.hashCode.abs()}',
        source: d.source,
        target: d.target,
        mode: d.mode,
        typeKey: d.typeKey,
        typeLabel: d.typeLabel,
        attributes: d.attributes,
        note: d.note,
        priority: d.priority,
        active: d.active,
        caseSensitive: d.caseSensitive,
        groupName: d.groupName,
        scope: d.scope,
        sourceAliases: d.sourceAliases,
        variants: d.variants,
      ),
    );
  }
  final extras = parsed.extras;
  final wb = extras?.worldbook;
  final worldbookEnabled = wb == null ? true : wb.enabledForBook;
  final worldbook = wb == null
      ? ''
      : composeWorldbookText(
          collectionText: wb.collectionText,
          bookText: wb.bookText,
        ).text;
  final preferences = extras == null
      ? const <String>[]
      : [
          for (final pItem in extras.preferences)
            if (pItem.enabled && pItem.text.trim().isNotEmpty) pItem.text.trim(),
        ];
  final postReplace = extras == null
      ? PostReplaceBundle.empty
      : PostReplaceBundle(
          collection: PostReplaceScopeData(
            rules: extras.postReplaceRules
                .where((r) => r.scope == PostReplaceScope.collection)
                .toList(growable: false),
            excludeSourceWords: extras.collectionExcludeSourceWords,
            subjectPack: extras.collectionSubjectPack,
          ),
          book: PostReplaceScopeData(
            rules: extras.postReplaceRules
                .where((r) => r.scope == PostReplaceScope.book)
                .toList(growable: false),
            excludeSourceWords: extras.bookExcludeSourceWords,
            subjectPack: extras.bookSubjectPack,
          ),
        );
  return PlaygroundXlsxImportResult(
    entries: entries,
    worldbook: worldbook,
    worldbookEnabled: worldbookEnabled,
    preferences: preferences,
    postReplace: postReplace,
    hasExtras: extras?.hasAnyContent == true,
    skippedLines: parsed.skippedLines,
    warnings: parsed.warnings,
  );
}

/// Merges [incoming] glossary entries into [existing], replacing matches with
/// the same `(source [respecting caseSensitive], mode.id)`.
List<PlaygroundGlossaryEntry> mergePlaygroundGlossary(
  List<PlaygroundGlossaryEntry> existing,
  List<PlaygroundGlossaryEntry> incoming,
) {
  String keyFor(PlaygroundGlossaryEntry e) {
    final norm = e.caseSensitive
        ? e.source.trim()
        : e.source.trim().toLowerCase();
    return '$norm|${e.mode.id}';
  }

  final out = <PlaygroundGlossaryEntry>[...existing];
  final idxByKey = <String, int>{
    for (var i = 0; i < out.length; i++) keyFor(out[i]): i,
  };
  for (final item in incoming) {
    final key = keyFor(item);
    final existingIdx = idxByKey[key];
    if (existingIdx != null) {
      out[existingIdx] = item;
    } else {
      idxByKey[key] = out.length;
      out.add(item);
    }
  }
  return out;
}

/// Builds a compact evaluation results payload (`playground_eval_results_v2`)
/// without dumping the full glossary table or verbatim prompt text.
Map<String, Object?> buildCompactEvalResultsJson({
  required PlaygroundSessionConfig cfg,
  required List<Object?> rawResults,
  Map<Object?, Object?> rawBaseline = const <Object?, Object?>{},
  DateTime? savedAt,
}) {
  final caseById = <String, PlaygroundCase>{
    for (final c in cfg.cases) c.id: c,
  };
  final modelKey = p.basename(cfg.modelPath);
  final effectiveTemplate = cfg.translationOptions.promptTemplateForModel(
    modelKey.isEmpty ? TranslationOptionsConfig.defaultModelKey : modelKey,
  );

  List<String> strList(Object? raw) {
    if (raw is! List) return const <String>[];
    return [
      for (final e in raw)
        if ('$e'.trim().isNotEmpty) '$e'.trim(),
    ];
  }

  final items = <Map<String, Object?>>[];
  for (final raw in rawResults) {
    if (raw is! Map) continue;
    final caseId = (raw['caseId'] as String?) ?? '';
    final tc = caseById[caseId];
    final contextEntries = (tc != null && tc.contextEntries.isNotEmpty)
        ? tc.contextEntries
        : cfg.contextEntries;
    final contextLines = [
      for (final e in contextEntries)
        if (e.source.trim().isNotEmpty) e.source.trim(),
    ];
    final source = tc != null && tc.source.trim().isNotEmpty
        ? tc.source.trim()
        : ((raw['sourceText'] as String?) ?? '').trim();
    final wireSource = ((raw['sourceText'] as String?) ?? '').trim();
    final output = ((raw['finalOutput'] as String?) ?? '').trim();
    final rawOutput = ((raw['rawOutput'] as String?) ?? '').trim();
    final expected = (tc != null && tc.expectedOutput.isNotEmpty)
        ? tc.expectedOutput
        : ((raw['expectedOutput'] as String?) ?? '');
    final reviewNote = (tc != null && tc.reviewNote.isNotEmpty)
        ? tc.reviewNote
        : ((raw['reviewNote'] as String?) ?? '');
    final matchedFixed = strList(raw['matchedFixedTerms']);
    final matchedGuidance = strList(raw['matchedGuidanceTerms']);
    final warnings = strList(raw['warnings']);
    final repairs = strList(raw['repairs']);
    final baseEntry = rawBaseline[caseId];
    final baselineOutput = baseEntry is Map
        ? ((baseEntry['finalOutput'] as String?) ?? '').trim()
        : '';

    items.add(<String, Object?>{
      'caseId': caseId,
      'label': ((raw['label'] as String?) ?? tc?.label ?? caseId).trim(),
      'context': contextLines,
      'source': source,
      if (wireSource.isNotEmpty && wireSource != source)
        'wireSource': wireSource,
      if (matchedFixed.isNotEmpty) 'matchedFixedTerms': matchedFixed,
      if (matchedGuidance.isNotEmpty) 'matchedGuidanceTerms': matchedGuidance,
      'output': output,
      if (rawOutput.isNotEmpty && rawOutput != output) 'rawOutput': rawOutput,
      'expected': expected,
      if (reviewNote.trim().isNotEmpty) 'reviewNote': reviewNote,
      if (warnings.isNotEmpty) 'warnings': warnings,
      if (repairs.isNotEmpty) 'repairs': repairs,
      if (baselineOutput.isNotEmpty) 'baselineOutput': baselineOutput,
      'metrics': <String, Object?>{
        'ms': raw['elapsedMs'],
        'in': raw['promptTokens'],
        'cache': raw['cachedPromptTokens'],
        'out': raw['outputTokens'],
      },
    });
  }

  return <String, Object?>{
    'type': 'playground_eval_results_v2',
    'savedAt': (savedAt ?? DateTime.now()).toUtc().toIso8601String(),
    'summary': <String, Object?>{
      'modelPath': cfg.modelPath,
      'contextSize': cfg.runtimeConfig.contextSize,
      'temp': cfg.sampling.temp,
      'topP': cfg.sampling.topP,
      'topK': cfg.sampling.topK,
      'penalty': cfg.sampling.penalty,
      'styleId': cfg.translationOptions.translationStyleId,
      'injectTermAttributes': cfg.translationOptions.injectTermAttributes,
      'injectTermNotes': cfg.translationOptions.injectTermNotes,
      if (cfg.worldbook.trim().isNotEmpty) 'worldbook': cfg.worldbook,
      if (cfg.preferences.isNotEmpty) 'preferences': cfg.preferences,
      if (effectiveTemplate.trim().isNotEmpty)
        'customPromptTemplate': effectiveTemplate,
      'glossaryCount': cfg.glossary.length,
    },
    'items': items,
  };
}

/// Exports a JSON bundle directly compatible with AnchorReader config schemas.
Map<String, Object?> exportAppCompatibleBundle(PlaygroundSessionConfig cfg) {
  final modelKey = p.basename(cfg.modelPath);
  return <String, Object?>{
    'schema': 'anchor_reader_playground_export_v1',
    'modelKey': modelKey,
    'modelRuntimeConfig': cfg.runtimeConfig.toJson(),
    'translationOptionsConfig': jsonDecode(cfg.translationOptions.encode()),
    'sampling': cfg.sampling.toJson(),
    'customPromptTemplate': cfg.translationOptions.promptTemplateForModel(
      modelKey.isEmpty ? TranslationOptionsConfig.defaultModelKey : modelKey,
    ),
    'worldbook': cfg.worldbook,
    'preferences': cfg.preferences,
    'glossary': [for (final g in cfg.glossary) g.toJson()],
  };
}

class PlaygroundPreviewResult {
  const PlaygroundPreviewResult({
    this.promptSystem = '',
    required this.promptUser,
    required this.sourceText,
    required this.matchedFixedTerms,
    required this.matchedGuidanceTerms,
    required this.matchedGlossaryTerms,
    required this.variantsByTerm,
    required this.report,
    required this.effectiveContextSize,
    required this.usedRawPrompt,
    this.splitSlices = const <String>[],
    this.effectiveInvertItalic = false,
    this.effectiveInvertBold = false,
    this.effectiveCoupledBoldToItalic = false,
  });

  final String promptSystem;
  final String promptUser;
  final String sourceText;
  final List<String> matchedFixedTerms;
  final List<String> matchedGuidanceTerms;
  final List<GlossaryTerm> matchedGlossaryTerms;
  final Map<String, List<String>> variantsByTerm;
  final PromptBudgetReport report;
  final int effectiveContextSize;
  final bool usedRawPrompt;
  final List<String> splitSlices;
  final bool effectiveInvertItalic;
  final bool effectiveInvertBold;
  final bool effectiveCoupledBoldToItalic;

  Map<String, Object?> toJson() => <String, Object?>{
    'promptUser': promptUser,
    'sourceText': sourceText,
    'matchedFixedTerms': matchedFixedTerms,
    'matchedGuidanceTerms': matchedGuidanceTerms,
    'effectiveContextSize': effectiveContextSize,
    'usedRawPrompt': usedRawPrompt,
    'effectiveInvertItalic': effectiveInvertItalic,
    'effectiveInvertBold': effectiveInvertBold,
    'effectiveCoupledBoldToItalic': effectiveCoupledBoldToItalic,
    'splitSlices': splitSlices,
    'report': report.toJson(),
  };
}

class PlaygroundRunResult {
  const PlaygroundRunResult({
    required this.caseId,
    required this.label,
    required this.group,
    required this.sourceText,
    required this.promptUser,
    required this.rawOutput,
    required this.finalOutput,
    this.expectedOutput = '',
    this.reviewNote = '',
    required this.repairs,
    required this.warnings,
    required this.promptTokens,
    required this.cachedPromptTokens,
    required this.outputTokens,
    required this.elapsedMs,
    required this.foreignScriptRetried,
    required this.backendLabel,
    required this.effectiveContextSize,
    required this.matchedFixedTerms,
    required this.matchedGuidanceTerms,
    required this.report,
    this.fallbackNote,
    this.meta = const <String, Object?>{},
    this.errorMessage,
  });

  final String caseId;
  final String label;
  final String group;
  final String sourceText;
  final String promptUser;
  final String rawOutput;
  final String finalOutput;
  final String expectedOutput;
  final String reviewNote;
  final List<String> repairs;
  final List<String> warnings;
  final int? promptTokens;
  final int? cachedPromptTokens;
  final int? outputTokens;
  final int elapsedMs;
  final bool foreignScriptRetried;
  final String backendLabel;
  final String? fallbackNote;
  final int effectiveContextSize;
  final List<String> matchedFixedTerms;
  final List<String> matchedGuidanceTerms;
  final PromptBudgetReport report;
  final Map<String, Object?> meta;
  final String? errorMessage;

  Map<String, Object?> toJson() => <String, Object?>{
    'caseId': caseId,
    'label': label,
    if (group.isNotEmpty) 'group': group,
    'sourceText': sourceText,
    'promptUser': promptUser,
    'rawOutput': rawOutput,
    'finalOutput': finalOutput,
    if (expectedOutput.isNotEmpty) 'expectedOutput': expectedOutput,
    if (reviewNote.isNotEmpty) 'reviewNote': reviewNote,
    'repairs': repairs,
    'warnings': warnings,
    'promptTokens': promptTokens,
    'cachedPromptTokens': cachedPromptTokens,
    'outputTokens': outputTokens,
    'elapsedMs': elapsedMs,
    'foreignScriptRetried': foreignScriptRetried,
    'backendLabel': backendLabel,
    if (fallbackNote != null) 'fallbackNote': fallbackNote,
    'effectiveContextSize': effectiveContextSize,
    'matchedFixedTerms': matchedFixedTerms,
    'matchedGuidanceTerms': matchedGuidanceTerms,
    'report': report.toJson(),
    if (meta.isNotEmpty) 'meta': meta,
    if (errorMessage != null) 'errorMessage': errorMessage,
  };
}

/// Splits [sourceText] according to [cfg.splitConfig] for A/B debugging.
List<String> splitPlaygroundSource(
  String sourceText,
  PlaygroundSessionConfig cfg, {
  PlaygroundCase? testCase,
}) {
  final clean = sourceText.trim();
  if (clean.isEmpty) return const <String>[];
  final splitCfg = cfg.splitConfig;
  if (splitCfg.mode == 'off') return <String>[clean];

  final glossaryEntries = testCase?.glossaryOverride ?? cfg.glossary;
  final glossaryTerms = [
    for (final g in glossaryEntries)
      if (g.active && g.source.trim().isNotEmpty && g.target.trim().isNotEmpty)
        g.toGlossaryTerm(),
  ];
  final converted = convertInputMarkupToWire(clean, cfg.inputMarkup);
  final extracted = extractStyleSpansFromWireText(converted.text);
  final splitText = extracted.styleSpans.isEmpty ? clean : extracted.plainText;
  final useTermCap = splitCfg.mode != 'no_isolation';
  final termCap = switch (splitCfg.mode) {
    'app_current' => SentenceSplitter.defaultSafeTermsPerChunk,
    'no_isolation' => 0,
    _ => splitCfg.maxTermsPerChunk.clamp(0, 30),
  };
  final fixedOccs = (useTermCap && termCap > 0)
      ? fixedTermOccurrencesForText(splitText, glossaryTerms)
      : const <({int start, int end, String termId})>[];
  final mergeMode = switch (splitCfg.mode) {
    'fine' => SentenceMergeMode.fine,
    'long_chunk' => SentenceMergeMode.longChunk,
    _ => SentenceMergeMode.balanced,
  };
  final targetChars = switch (splitCfg.mode) {
    'app_current' => SentenceMergeMode.balanced.targetMergeChars,
    'fine' => SentenceMergeMode.fine.targetMergeChars,
    _ => splitCfg.targetMergeChars,
  };
  final maxChars = splitCfg.mode == 'app_current'
      ? SentenceMergeMode.balanced.maxSentenceChars
      : splitCfg.maxSentenceChars;
  final slices = SentenceSplitter.split(
    splitText,
    mergeMode: mergeMode,
    minFragmentChars: splitCfg.mode == 'app_current'
        ? SentenceSplitter.defaultMinFragmentChars
        : splitCfg.minFragmentChars,
    targetMergeChars: targetChars,
    maxSentenceChars: maxChars,
    fixedTermOccurrences: fixedOccs,
    maxTermsPerChunk: termCap,
    styleSpans: extracted.styleSpans,
  );
  return slices.isEmpty
      ? <String>[splitText]
      : slices.map((s) => s.text).toList(growable: false);
}

/// Builds an instant, zero-model sentence-splitting inspection & strategy
/// comparison report for the Playground's 「拆句测试」 tab.
Map<String, Object?> buildSplitPlaygroundPreview(
  PlaygroundSessionConfig cfg, {
  required PlaygroundCase splitCase,
}) {
  final matcher = TermMatcher();
  final clean = splitCase.source.trim();
  final glossaryEntries = splitCase.glossaryOverride ?? cfg.glossary;
  final glossaryTerms = [
    for (final g in glossaryEntries)
      if (g.active && g.source.trim().isNotEmpty && g.target.trim().isNotEmpty)
        g.toGlossaryTerm(),
  ];

  String labelFor(PlaygroundSplitConfig sc) => switch (sc.mode) {
        'app_current' => '现行 (安全上限6+目标180)',
        'term_capped' || 'single_fixed' =>
          '术语上限${sc.maxTermsPerChunk}+目标${sc.targetMergeChars}',
        'no_isolation' => '无上限 ${sc.targetMergeChars}',
        'fine' => '细粒度逐句',
        'long_chunk' => '长块合并 ${sc.targetMergeChars}',
        _ => '整段不拆',
      };

  Map<String, Object?> describe(
    PlaygroundSplitConfig sc, {
    String? labelOverride,
  }) {
    final slices = splitPlaygroundSource(
      clean,
      cfg.copyWith(splitConfig: sc),
      testCase: splitCase,
    );
    var maxLen = 0;
    var minLen = slices.isEmpty ? 0 : slices.first.length;
    final sliceRows = <Map<String, Object?>>[];
    for (var i = 0; i < slices.length; i++) {
      final text = slices[i];
      if (text.length > maxLen) maxLen = text.length;
      if (text.length < minLen) minLen = text.length;
      final fixedHits = <String>{
        for (final m in matcher.match(text, glossaryTerms))
          if (!m.term.isGuidance) m.matchedText,
      }.toList(growable: false);
      final distinctIds = <String>{
        for (final m in matcher.match(text, glossaryTerms))
          if (!m.term.isGuidance) m.term.id,
      };
      sliceRows.add(<String, Object?>{
        'index': i + 1,
        'text': text,
        'length': text.length,
        'fixedTerms': fixedHits,
        'distinctFixedTerms': distinctIds.length,
      });
    }
    return <String, Object?>{
      'mode': sc.mode,
      'label': labelOverride ?? labelFor(sc),
      'targetMergeChars': sc.targetMergeChars,
      'maxSentenceChars': sc.maxSentenceChars,
      'minFragmentChars': sc.minFragmentChars,
      'maxTermsPerChunk': sc.maxTermsPerChunk,
      'count': slices.length,
      'maxLen': maxLen,
      'minLen': minLen,
      'slices': sliceRows,
    };
  }

  final activeDesc = describe(cfg.splitConfig);
  final minFrag = cfg.splitConfig.minFragmentChars;
  final comparisons = <Map<String, Object?>>[
    describe(
      const PlaygroundSplitConfig(
        mode: 'app_current',
        targetMergeChars: 180,
        maxSentenceChars: 320,
        maxTermsPerChunk: 6,
      ),
      labelOverride: '现行 (安全上限6+目标180)',
    ),
    describe(
      PlaygroundSplitConfig(
        mode: 'term_capped',
        targetMergeChars: 280,
        maxSentenceChars: 360,
        minFragmentChars: minFrag,
        maxTermsPerChunk: 6,
      ),
      labelOverride: '术语上限6+目标280',
    ),
    describe(
      PlaygroundSplitConfig(
        mode: 'term_capped',
        targetMergeChars: 180,
        maxSentenceChars: 320,
        minFragmentChars: minFrag,
        maxTermsPerChunk: 4,
      ),
      labelOverride: '术语上限4+目标180',
    ),
    describe(
      PlaygroundSplitConfig(
        mode: 'no_isolation',
        targetMergeChars: 180,
        maxSentenceChars: 320,
        minFragmentChars: minFrag,
        maxTermsPerChunk: 0,
      ),
      labelOverride: '无上限 180',
    ),
    describe(
      PlaygroundSplitConfig(
        mode: 'no_isolation',
        targetMergeChars: 350,
        maxSentenceChars: 420,
        minFragmentChars: minFrag,
        maxTermsPerChunk: 0,
      ),
      labelOverride: '无上限 350',
    ),
    describe(
      PlaygroundSplitConfig(
        mode: 'fine',
        targetMergeChars: 8,
        maxSentenceChars: 320,
        minFragmentChars: minFrag,
        maxTermsPerChunk: 0,
      ),
      labelOverride: '细粒度逐句',
    ),
    describe(
      const PlaygroundSplitConfig(mode: 'off', maxTermsPerChunk: 0),
      labelOverride: '整段不拆',
    ),
  ];

  return <String, Object?>{
    'source': clean,
    'active': activeDesc,
    'comparisons': comparisons,
  };
}

/// Converts plain-text reading notes into Playground cases for batch debugging.
List<PlaygroundCase> importCasesFromReadingNotesText(String rawText) {
  final records = ReadingNotesCodec.decode(rawText);
  return [
    for (var i = 0; i < records.length; i++)
      PlaygroundCase(
        id: 'note_${i + 1}',
        label: records[i].note.trim().isNotEmpty
            ? '笔记 ${i + 1}：${records[i].note.trim().length > 18 ? '${records[i].note.trim().substring(0, 18)}…' : records[i].note.trim()}'
            : '笔记 ${i + 1}',
        source: records[i].selectedText,
        reviewNote: records[i].note,
        group: 'imported_notes',
      ),
  ];
}

String _injectLookaheadBlock(
  String promptUser,
  String lookaheadBlock,
) {
  const markers = <String>[
    '把下面的文本翻译成中文',
    '将以下文本翻译为中文',
    '待翻译文本',
  ];
  for (final marker in markers) {
    final idx = promptUser.indexOf(marker);
    if (idx >= 0) {
      final before = promptUser.substring(0, idx).trimRight();
      final after = promptUser.substring(idx);
      if (before.isEmpty) return '$lookaheadBlock\n\n$after';
      return '$before\n\n$lookaheadBlock\n\n$after';
    }
  }
  return '$lookaheadBlock\n\n$promptUser';
}

/// Builds a prompt preview identically to AnchorReader's `PromptBuilder`.
PlaygroundPreviewResult buildPlaygroundPreview(
  PlaygroundSessionConfig cfg, {
  PlaygroundCase? testCase,
}) {
  final matcher = TermMatcher();
  final builder = PromptBuilder();

  final sourceText = (testCase?.source ?? '').trim();
  final effectiveContextSize =
      testCase?.contextSizeOverride ?? cfg.runtimeConfig.contextSize;

  final useRaw =
      (testCase?.rawPromptOverride != null &&
          testCase!.rawPromptOverride!.trim().isNotEmpty) ||
      (cfg.rawPromptMode && cfg.rawPromptText.trim().isNotEmpty);

  if (useRaw) {
    final prompt = (testCase?.rawPromptOverride != null &&
            testCase!.rawPromptOverride!.trim().isNotEmpty)
        ? testCase.rawPromptOverride!
        : cfg.rawPromptText;
    return PlaygroundPreviewResult(
      promptUser: prompt,
      sourceText: sourceText,
      matchedFixedTerms: const <String>[],
      matchedGuidanceTerms: const <String>[],
      matchedGlossaryTerms: const <GlossaryTerm>[],
      variantsByTerm: const <String, List<String>>{},
      effectiveContextSize: effectiveContextSize,
      usedRawPrompt: true,
      report: PromptBudgetReport(
        systemChars: 0,
        sourceChars: sourceText.length,
        glossaryChars: 0,
        termCount: 0,
        promptChars: prompt.length,
        truncated: false,
        estimatedTokens: PromptBudget.estimatePromptTokens(prompt),
        contextSize: effectiveContextSize,
      ),
    );
  }

  final glossaryEntries = testCase?.glossaryOverride ?? cfg.glossary;
  final glossaryTerms = [
    for (final g in glossaryEntries)
      if (g.active && g.source.trim().isNotEmpty && g.target.trim().isNotEmpty)
        g.toGlossaryTerm(),
  ];
  final variantsByTerm = <String, List<String>>{
    for (final g in glossaryEntries)
      if (g.variants.isNotEmpty) g.id: g.variants,
  };

  final converted = convertInputMarkupToWire(sourceText, cfg.inputMarkup);
  // #18 parity: strip intra-word markers when they split a matched glossary term.
  final strippedWire = stripIntraWordWireMarkersForMatchedTerms(
    converted.text,
    glossaryTerms,
  );
  // Auto-fold majority-italic / majority-bold sentences and couple identical
  // compound markers into single-pair wire delimiters unless explicitly forced.
  final folded = foldInvertedFormatWireMarkers(strippedWire);
  final wireSource = testCase?.invertItalic == true && !folded.invertItalic
      ? strippedWire
      : folded.text;
  final effectiveInvertItalic =
      testCase?.invertItalic == true || folded.invertItalic;
  final effectiveInvertBold = folded.invertBold;
  final effectiveCoupledBoldToItalic = folded.coupledBoldToItalic;

  final matches = matcher.match(
    stripWireInlineMarkers(wireSource),
    glossaryTerms,
  );
  final effectiveCtxMode =
      testCase?.slidingContextModeOverride ??
      cfg.translationOptions.slidingContextMode;
  final rawCtx = (testCase != null && testCase.contextEntries.isNotEmpty)
      ? testCase.contextEntries
      : cfg.contextEntries;
  final effectiveCtx = effectiveCtxMode == SlidingContextMode.off
      ? const <ContextSentenceEntry>[]
      : [
          for (final e in rawCtx)
            ContextSentenceEntry(source: e.source),
        ];

  final modelKey = p.basename(cfg.modelPath);
  final effectiveTemplate =
      testCase?.customPromptTemplateOverride ??
      cfg.translationOptions.promptTemplateForModel(
        modelKey.isEmpty ? TranslationOptionsConfig.defaultModelKey : modelKey,
      );

  final effectivePrefs = testCase?.preferencesOverride ?? cfg.preferences;
  final effectiveAttrs =
      testCase?.injectTermAttributesOverride ??
      cfg.translationOptions.injectTermAttributes;
  final effectiveNotes =
      testCase?.injectTermNotesOverride ??
      cfg.translationOptions.injectTermNotes;
  final effectiveCtxMaxChars =
      testCase?.contextMaxCharsOverride ?? cfg.contextMaxChars;

  final hasItalic =
      testCase?.expectItalic == true ||
      folded.hasItalicTags ||
      wireSource.contains(inlineItalicWireOpen) ||
      wireSource.contains(inlineItalicWireClose) ||
      wireSource.contains('<i>') ||
      wireSource.contains('<I>');
  final hasBold =
      !effectiveCoupledBoldToItalic &&
      (testCase?.expectBold == true ||
          folded.hasBoldTags ||
          wireSource.contains(inlineBoldWireOpen) ||
          wireSource.contains(inlineBoldWireClose) ||
          wireSource.contains('<b>') ||
          wireSource.contains('<B>'));

  final activeProfile = ModelProfile.resolve(
    modelKey: modelKey,
    familyOverride: cfg.translationOptions.familyOverrideForModel(modelKey),
  );
  final buildRes = builder.build(
    sourceText: wireSource,
    matches: matches,
    style: TranslationStyle.byId(cfg.translationOptions.translationStyleId),
    maxTerms: cfg.translationOptions.maxTermsPerSentence,
    injectTermAttributes: effectiveAttrs,
    injectTermNotes: effectiveNotes,
    hasItalicTags: hasItalic,
    hasBoldTags: hasBold,
    worldbookText: cfg.worldbook,
    worldbookMaxChars: cfg.translationOptions.worldbookMaxChars,
    contextEntries: effectiveCtx,
    contextMaxChars: effectiveCtxMaxChars,
    preferences: effectivePrefs,
    customPromptTemplate: effectiveTemplate,
    contextSize: effectiveContextSize,
    modelProfile: activeProfile,
  );

  var promptUser = buildRes.user;
  final lookaheadCfg = cfg.lookaheadConfig;
  final rawNext = (testCase?.nextContext ?? '').trim();
  final shouldInjectLookahead = rawNext.isNotEmpty &&
      (lookaheadCfg.mode == 'always' ||
          (lookaheadCfg.mode == 'fallback_when_no_prev' &&
              effectiveCtx.isEmpty));
  if (shouldInjectLookahead) {
    final clippedNext = PromptBudget.truncate(
      rawNext.replaceAll(RegExp(r'\s+'), ' ').trim(),
      lookaheadCfg.maxChars,
    );
    if (clippedNext.isNotEmpty) {
      promptUser = _injectLookaheadBlock(
        promptUser,
        '${lookaheadCfg.header.trim()}\n$clippedNext',
      );
    }
  }

  final customHeader = testCase?.guidanceHeaderOverride;
  if (customHeader != null &&
      customHeader.isNotEmpty &&
      promptUser.contains(defaultAppGuidanceHeader)) {
    promptUser = promptUser.replaceFirst(
      defaultAppGuidanceHeader,
      customHeader,
    );
  }

  final fixedNames = <String>[
    for (final m in buildRes.matches)
      if (!m.term.isGuidance) '${m.matchedText} → ${m.term.target}',
  ];
  final guidanceNames = <String>[
    for (final m in buildRes.matches)
      if (m.term.isGuidance) '${m.matchedText}：${m.term.target}',
  ];

  final report = (shouldInjectLookahead ||
          (customHeader != null && customHeader != defaultAppGuidanceHeader))
      ? PromptBudgetReport(
          systemChars: buildRes.report.systemChars,
          sourceChars: buildRes.report.sourceChars,
          glossaryChars: buildRes.report.glossaryChars,
          termCount: buildRes.report.termCount,
          promptChars: promptUser.length,
          truncated: buildRes.report.truncated,
          worldbookChars: buildRes.report.worldbookChars,
          contextChars: buildRes.report.contextChars,
          guidanceCount: buildRes.report.guidanceCount,
          guidanceChars: buildRes.report.guidanceChars,
          preferencesChars: buildRes.report.preferencesChars,
          estimatedTokens: PromptBudget.estimatePromptTokens(promptUser),
          contextSize: buildRes.report.contextSize,
          trimmedSections: buildRes.report.trimmedSections,
          usedCustomTemplate: buildRes.report.usedCustomTemplate,
        )
      : buildRes.report;

  final splitSlices = splitPlaygroundSource(
    sourceText,
    cfg,
    testCase: testCase,
  );

  return PlaygroundPreviewResult(
    promptSystem: buildRes.system,
    promptUser: promptUser,
    sourceText: wireSource,
    matchedFixedTerms: fixedNames,
    matchedGuidanceTerms: guidanceNames,
    matchedGlossaryTerms: [for (final m in buildRes.matches) m.term],
    variantsByTerm: variantsByTerm,
    report: report,
    effectiveContextSize: effectiveContextSize,
    usedRawPrompt: false,
    splitSlices: splitSlices,
    effectiveInvertItalic: effectiveInvertItalic,
    effectiveInvertBold: effectiveInvertBold,
    effectiveCoupledBoldToItalic: effectiveCoupledBoldToItalic,
  );
}

List<String> scanModels(String rootDir) {
  final modelsDir = Directory(p.join(rootDir, 'models'));
  if (!modelsDir.existsSync()) return const <String>[];
  final out = <String>[];
  for (final entity in modelsDir.listSync()) {
    if (entity is File && entity.path.toLowerCase().endsWith('.gguf')) {
      final rel = p.relative(entity.path, from: rootDir).replaceAll('\\', '/');
      out.add(rel);
    }
  }
  out.sort();
  return out;
}

/// Manages a cached, strictly serialized `LlamaEngine` instance mirroring
/// AnchorReader's `LlamaTranslationEngine`.
class PlaygroundEngineHost {
  PlaygroundEngineHost({this.rootDir = '.'});

  final String rootDir;

  LlamaEngine? _engine;
  String? _loadedModelPath;
  String? _loadedSignature;
  String _state = 'unloaded';
  String _backendLabel = '未加载';
  String? _fallbackNote;
  String? _lastError;
  double? _loadProgress;
  Future<void> _pending = Future<void>.value();

  Map<String, Object?> get statusJson => <String, Object?>{
    'state': _state,
    'backendLabel': _backendLabel,
    'loadedModelPath': _loadedModelPath,
    'loadedSignature': _loadedSignature,
    'loadProgress': _loadProgress,
    'fallbackNote': _fallbackNote,
    'lastError': _lastError,
  };

  Future<T> _serialize<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _pending = _pending.then((_) async {
      try {
        completer.complete(await action());
      } catch (err, st) {
        completer.completeError(err, st);
      }
    });
    return completer.future;
  }

  ModelParams _buildParams(
    ModelRuntimeConfig config, {
    required bool tryGpu,
  }) {
    return ModelParams(
      contextSize: config.contextSize,
      device: tryGpu ? ComputeDevice.gpu : ComputeDevice.cpu,
      gpuLayers: tryGpu ? ModelParams.maxGpuLayers : 0,
      numberOfThreads: config.threads,
      numberOfThreadsBatch: config.effectiveBatchThreads,
      batchSize: config.batchSize,
      microBatchSize: config.effectiveMicroBatchSize,
      useMmap: true,
      flashAttention: config.effectiveFlashAttention
          ? FlashAttention.enabled
          : FlashAttention.disabled,
      cacheTypeK: config.kvCacheQuantized ? KvCacheType.q8_0 : KvCacheType.f16,
      cacheTypeV: config.kvCacheQuantized ? KvCacheType.q8_0 : KvCacheType.f16,
    );
  }

  Future<void> _ensureLoadedLocked(
    String modelPath,
    ModelRuntimeConfig runtimeConfig,
  ) async {
    final resolvedPath = p.isAbsolute(modelPath)
        ? modelPath
        : p.normalize(p.join(rootDir, modelPath));
    final sig = runtimeConfig.engineSignature;
    if (_engine != null &&
        _loadedModelPath == resolvedPath &&
        _loadedSignature == sig) {
      return;
    }
    await _disposeLocked();

    final file = File(resolvedPath);
    if (!file.existsSync()) {
      _state = 'error';
      _backendLabel = '加载失败';
      _lastError = '模型文件不存在: $resolvedPath';
      throw FileSystemException('Model file not found', resolvedPath);
    }

    _state = 'loading';
    _backendLabel = '加载中';
    _fallbackNote = null;
    _lastError = null;
    _loadProgress = 0;

    try {
      if (runtimeConfig.experimentalVulkanGpu) {
        try {
          _engine = await LlamaEngine.load(
            LlamaModel(ModelSource.path(file.absolute.path)),
            params: _buildParams(runtimeConfig, tryGpu: true),
            onProgress: (progress) {
              _loadProgress = progress.fraction;
            },
          );
          _backendLabel = 'Vulkan GPU';
        } catch (gpuError) {
          await _engine?.dispose();
          _engine = null;
          final rawMsg = '$gpuError'.trim();
          final shortMsg = rawMsg.length > 80
              ? '${rawMsg.substring(0, 80)}…'
              : rawMsg;
          _fallbackNote = 'Vulkan GPU 不可用（$shortMsg），已自动回退 CPU';
          _engine = await LlamaEngine.load(
            LlamaModel(ModelSource.path(file.absolute.path)),
            params: _buildParams(runtimeConfig, tryGpu: false),
            onProgress: (progress) {
              _loadProgress = progress.fraction;
            },
          );
          _backendLabel = 'CPU (Vulkan 回退)';
        }
      } else {
        _engine = await LlamaEngine.load(
          LlamaModel(ModelSource.path(file.absolute.path)),
          params: _buildParams(runtimeConfig, tryGpu: false),
          onProgress: (progress) {
            _loadProgress = progress.fraction;
          },
        );
        _backendLabel = 'CPU';
      }
      _loadedModelPath = resolvedPath;
      _loadedSignature = sig;
      _state = 'loaded';
      _loadProgress = 1.0;
    } catch (error) {
      _engine = null;
      _loadedModelPath = null;
      _loadedSignature = null;
      _state = 'error';
      _backendLabel = '加载失败';
      _lastError = '$error';
      rethrow;
    }
  }

  Future<PlaygroundRunResult> _runSingleSliceLocked(
    PlaygroundSessionConfig cfg,
    PlaygroundCase testCase, {
    required int effectiveCtx,
    required ModelRuntimeConfig effectiveRuntime,
  }) async {
    final preview = buildPlaygroundPreview(cfg, testCase: testCase);
    final engine = _engine!;
    final modelKey = p.basename(cfg.modelPath);
    final activeProfile = ModelProfile.resolve(
      modelKey: modelKey,
      familyOverride: cfg.translationOptions.familyOverrideForModel(modelKey),
    );
    final effectiveStops = (activeProfile.family != ModelFamily.hyMt &&
            cfg.sampling.stopSequences.length == 1 &&
            cfg.sampling.stopSequences.single == defaultHyMt3StopToken)
        ? activeProfile.stopSequences
        : cfg.sampling.stopSequences;
    final effectiveMaxTokens = math.min(
      cfg.sampling.maxTokens,
      math.max(128, effectiveRuntime.contextSize - 256),
    );

    final sw = Stopwatch()..start();
    final completion = await engine
        .create(
          <LlamaChatMessage>[
            if (preview.promptSystem.trim().isNotEmpty)
              LlamaChatMessage.fromText(
                role: LlamaChatRole.system,
                text: preview.promptSystem.trim(),
              ),
            LlamaChatMessage.fromText(
              role: LlamaChatRole.user,
              text: preview.promptUser,
            ),
          ],
          params: GenerationParams(
            temp: cfg.sampling.temp,
            topP: cfg.sampling.topP,
            topK: cfg.sampling.topK,
            penalty: cfg.sampling.penalty,
            maxTokens: effectiveMaxTokens,
            stopSequences: effectiveStops,
          ),
        )
        .collect();

    var raw = completion.text;
    var retried = false;
    final plainSourceForCheck = stripWireInlineMarkers(preview.sourceText);
    if (cfg.sampling.foreignScriptRetry &&
        raw.trim().isNotEmpty &&
        hasUnexpectedForeignScript(plainSourceForCheck, raw)) {
      retried = true;
      final retryPrompt = cfg.sampling.temp > 0
          ? preview.promptUser
          : '${preview.promptUser}\n\n注意：仅使用简体中文输出，严禁夹杂任何其他语种文字。';
      final second = await engine
          .create(
            <LlamaChatMessage>[
              if (preview.promptSystem.trim().isNotEmpty)
                LlamaChatMessage.fromText(
                  role: LlamaChatRole.system,
                  text: preview.promptSystem.trim(),
                ),
              LlamaChatMessage.fromText(
                role: LlamaChatRole.user,
                text: retryPrompt,
              ),
            ],
            params: GenerationParams(
              temp: 0.0,
              topP: cfg.sampling.topP,
              topK: cfg.sampling.topK,
              penalty: cfg.sampling.penalty,
              maxTokens: effectiveMaxTokens,
              stopSequences: effectiveStops,
            ),
          )
          .collect();
      if (second.text.trim().isNotEmpty &&
          (!hasUnexpectedForeignScript(plainSourceForCheck, second.text) ||
              countUnexpectedForeignChars(plainSourceForCheck, second.text) <
                  countUnexpectedForeignChars(plainSourceForCheck, raw))) {
        raw = second.text;
      }
    }
    sw.stop();

    final processed = TranslationPostprocessor().apply(
      translated: raw,
      matchedTerms: preview.matchedGlossaryTerms,
      variantsByTerm: preview.variantsByTerm,
      expectItalicTags:
          testCase.expectItalic ||
          preview.sourceText.contains(inlineItalicWireOpen) ||
          preview.sourceText.contains('<i>'),
      expectBoldTags:
          testCase.expectBold ||
          preview.sourceText.contains(inlineBoldWireOpen) ||
          preview.sourceText.contains('<b>'),
      invertItalic: preview.effectiveInvertItalic,
      invertBold: preview.effectiveInvertBold,
      coupledBoldToItalic: preview.effectiveCoupledBoldToItalic,
      sourceText: plainSourceForCheck,
      stripThinking: activeProfile.stripThinkingTags,
    );
    final finalOutput = cfg.postReplace.isEmpty
        ? processed.text
        : applyPostReplaceRules(
            translated: processed.text,
            sourceText: plainSourceForCheck,
            bundle: cfg.postReplace,
          );

    final usage = completion.usage;
    return PlaygroundRunResult(
      caseId: testCase.id,
      label: testCase.label,
      group: testCase.group,
      sourceText: preview.sourceText,
      promptUser: preview.promptUser,
      rawOutput: raw.trim(),
      finalOutput: finalOutput,
      expectedOutput: testCase.expectedOutput,
      reviewNote: testCase.reviewNote,
      repairs: [
        for (final r in processed.repairs) '${r.wrongText} → ${r.correctText}',
      ],
      warnings: [
        ...processed.warnings,
        if (hasUnexpectedForeignScript(plainSourceForCheck, finalOutput))
          '检测到异常非中文字符，已尝试低温重译',
      ],
      promptTokens: usage?.promptTokens,
      cachedPromptTokens: usage?.cachedPromptTokens,
      outputTokens: usage?.completionTokens,
      elapsedMs: sw.elapsedMilliseconds,
      foreignScriptRetried: retried,
      backendLabel: _backendLabel,
      fallbackNote: _fallbackNote,
      effectiveContextSize: effectiveCtx,
      matchedFixedTerms: preview.matchedFixedTerms,
      matchedGuidanceTerms: preview.matchedGuidanceTerms,
      report: preview.report,
      meta: testCase.meta,
    );
  }

  Future<PlaygroundRunResult> runCase(
    PlaygroundSessionConfig cfg,
    PlaygroundCase testCase,
  ) {
    return _serialize(() async {
      final effectiveCtx =
          testCase.contextSizeOverride ?? cfg.runtimeConfig.contextSize;
      final effectiveRuntime = cfg.runtimeConfig.copyWith(
        contextSize: effectiveCtx,
      );
      await _ensureLoadedLocked(cfg.modelPath, effectiveRuntime);

      final useRaw =
          (testCase.rawPromptOverride != null &&
              testCase.rawPromptOverride!.trim().isNotEmpty) ||
          (cfg.rawPromptMode && cfg.rawPromptText.trim().isNotEmpty);
      final slices = useRaw
          ? const <String>[]
          : splitPlaygroundSource(testCase.source, cfg, testCase: testCase);
      if (useRaw || slices.length <= 1) {
        return _runSingleSliceLocked(
          cfg,
          testCase,
          effectiveCtx: effectiveCtx,
          effectiveRuntime: effectiveRuntime,
        );
      }

      // Multi-slice rolling simulation mirroring TranslationService.
      final maxCtxCount = cfg.translationOptions.slidingContextSentences.clamp(
        TranslationOptionsConfig.minSlidingContextSentences,
        TranslationOptionsConfig.maxSlidingContextSentences,
      );
      final rolling = <ContextSentenceEntry>[
        if (testCase.contextEntries.isNotEmpty)
          ...testCase.contextEntries
        else
          ...cfg.contextEntries,
      ];
      final sliceResults = <PlaygroundRunResult>[];
      final sliceCfg = cfg.copyWith(splitConfig: PlaygroundSplitConfig.defaults);

      for (var i = 0; i < slices.length; i++) {
        final ctxSlice = rolling.length > maxCtxCount
            ? rolling.sublist(rolling.length - maxCtxCount)
            : List<ContextSentenceEntry>.from(rolling);
        final nextCtx = i + 1 < slices.length
            ? slices[i + 1]
            : testCase.nextContext;
        final subCase = PlaygroundCase(
          id: '${testCase.id}_s${i + 1}',
          label: '${testCase.label} [${i + 1}/${slices.length}]',
          source: slices[i],
          group: testCase.group,
          contextEntries: ctxSlice,
          nextContext: nextCtx,
          expectItalic: testCase.expectItalic,
          expectBold: testCase.expectBold,
          invertItalic: testCase.invertItalic,
          preferencesOverride: testCase.preferencesOverride,
          glossaryOverride: testCase.glossaryOverride,
          customPromptTemplateOverride: testCase.customPromptTemplateOverride,
          guidanceHeaderOverride: testCase.guidanceHeaderOverride,
          contextMaxCharsOverride: testCase.contextMaxCharsOverride,
          contextSizeOverride: testCase.contextSizeOverride,
          injectTermAttributesOverride: testCase.injectTermAttributesOverride,
          injectTermNotesOverride: testCase.injectTermNotesOverride,
          slidingContextModeOverride: testCase.slidingContextModeOverride,
        );
        final r = await _runSingleSliceLocked(
          sliceCfg,
          subCase,
          effectiveCtx: effectiveCtx,
          effectiveRuntime: effectiveRuntime,
        );
        sliceResults.add(r);
        rolling.add(ContextSentenceEntry(source: slices[i]));
      }

      var totalPrompt = 0;
      var totalCached = 0;
      var totalOut = 0;
      var totalMs = 0;
      var anyTokens = false;
      final fixedSet = <String>{};
      final guidanceSet = <String>{};
      final warnings = <String>[];
      final repairs = <String>[];
      for (final r in sliceResults) {
        totalMs += r.elapsedMs;
        if (r.promptTokens != null) {
          anyTokens = true;
          totalPrompt += r.promptTokens!;
        }
        if (r.cachedPromptTokens != null) totalCached += r.cachedPromptTokens!;
        if (r.outputTokens != null) totalOut += r.outputTokens!;
        fixedSet.addAll(r.matchedFixedTerms);
        guidanceSet.addAll(r.matchedGuidanceTerms);
        warnings.addAll(r.warnings);
        repairs.addAll(r.repairs);
      }

      return PlaygroundRunResult(
        caseId: testCase.id,
        label: testCase.label,
        group: testCase.group,
        sourceText: testCase.source,
        promptUser: sliceResults
            .asMap()
            .entries
            .map((e) => '=== 切片 ${e.key + 1}/${sliceResults.length} ===\n${e.value.promptUser}')
            .join('\n\n'),
        rawOutput: sliceResults.map((r) => r.rawOutput).join('\n'),
        finalOutput: sliceResults.map((r) => r.finalOutput).join(''),
        expectedOutput: testCase.expectedOutput,
        reviewNote: testCase.reviewNote,
        repairs: repairs,
        warnings: warnings,
        promptTokens: anyTokens ? totalPrompt : null,
        cachedPromptTokens: anyTokens ? totalCached : null,
        outputTokens: anyTokens ? totalOut : null,
        elapsedMs: totalMs,
        foreignScriptRetried: sliceResults.any((r) => r.foreignScriptRetried),
        backendLabel: _backendLabel,
        fallbackNote: _fallbackNote,
        effectiveContextSize: effectiveCtx,
        matchedFixedTerms: fixedSet.toList(growable: false),
        matchedGuidanceTerms: guidanceSet.toList(growable: false),
        report: sliceResults.first.report,
        meta: <String, Object?>{
          ...testCase.meta,
          'splitSlices': slices,
          'sliceOutputs': sliceResults.map((r) => r.finalOutput).toList(growable: false),
        },
      );
    });
  }

  Future<void> unload() => _serialize(_disposeLocked);

  Future<void> _disposeLocked() async {
    final prev = _engine;
    _engine = null;
    _loadedModelPath = null;
    _loadedSignature = null;
    _loadProgress = null;
    _state = 'unloaded';
    _backendLabel = '未加载';
    if (prev != null) {
      await prev.dispose();
    }
  }

  Future<void> dispose() => unload();
}
