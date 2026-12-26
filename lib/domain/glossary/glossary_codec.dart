import 'dart:convert';
import 'dart:math' as math;

import '../translation/post_replace_rules.dart';
import '../translation/translation_preference.dart';
import '../translation/worldbook_config.dart';
import 'glossary_term.dart';
import 'term_type.dart';

enum GlossaryImportConflictPolicy {
  skip('跳过已有'),
  overwrite('覆盖已有');

  const GlossaryImportConflictPolicy(this.label);

  final String label;
}

class GlossaryImportEntry {
  const GlossaryImportEntry({
    required this.draft,
    this.rawScope,
  });

  final GlossaryTermDraft draft;
  final String? rawScope;
}

class GlossaryPreferenceRecord {
  const GlossaryPreferenceRecord({
    required this.scope,
    required this.enabled,
    required this.text,
  });

  final TranslationPreferenceScope scope;
  final bool enabled;
  final String text;
}

class GlossaryExtrasSnapshot {
  const GlossaryExtrasSnapshot({
    this.worldbook,
    this.preferences = const <GlossaryPreferenceRecord>[],
    this.postReplaceRules = const <PostReplaceRule>[],
    this.bookExcludeSourceWords = const <String>[],
    this.collectionExcludeSourceWords = const <String>[],
    this.bookSubjectPack,
    this.collectionSubjectPack,
  });

  final WorldbookData? worldbook;
  final List<GlossaryPreferenceRecord> preferences;
  final List<PostReplaceRule> postReplaceRules;
  final List<String> bookExcludeSourceWords;
  final List<String> collectionExcludeSourceWords;
  final SubjectReplacePack? bookSubjectPack;
  final SubjectReplacePack? collectionSubjectPack;

  bool get hasAnyContent {
    final wb = worldbook;
    final hasWb = wb != null &&
        (wb.bookText.trim().isNotEmpty ||
            wb.collectionText.trim().isNotEmpty ||
            !wb.enabledForBook);
    return hasWb ||
        preferences.isNotEmpty ||
        postReplaceRules.isNotEmpty ||
        bookExcludeSourceWords.isNotEmpty ||
        collectionExcludeSourceWords.isNotEmpty ||
        (bookSubjectPack != null && bookSubjectPack!.isConfigured) ||
        (collectionSubjectPack != null && collectionSubjectPack!.isConfigured);
  }
}

class GlossaryParseResult {
  const GlossaryParseResult({
    required this.entries,
    required this.skippedLines,
    required this.warnings,
    required this.detectedFormat,
    this.settings,
    this.extras,
  });

  final List<GlossaryImportEntry> entries;
  final int skippedLines;
  final List<String> warnings;
  final String detectedFormat;
  final GlossaryBookSettingsSnapshot? settings;
  final GlossaryExtrasSnapshot? extras;

  String get formatLabel => switch (detectedFormat) {
    'xlsx' => 'XLSX',
    'csv' => 'CSV',
    _ => '文本',
  };
}

const List<String> glossaryFixedHeaders = <String>[
  'source',
  'target',
  'type',
  'sourceAliases',
  'caseSensitive',
  'variants',
  'note',
  'active',
  'scope',
  'group',
  'mode',
];

const List<String> glossaryChineseFixedHeaders = <String>[
  '原文',
  '译名',
  '类型',
  '英文别名',
  '区分大小写',
  '错误变体',
  '备注',
  '是否启用',
  '适用范围',
  '分组',
  '条目模式',
];

const List<String> glossaryExtrasSheetHeaders = <String>[
  '类别',
  '范围',
  '是否启用',
  '内容',
];

const String glossarySettingPrefix = '#SETTING';

List<List<String>> glossaryExtrasToSheetRows({
  GlossaryExtrasSnapshot? extras,
  bool templateOnly = false,
}) {
  final rows = <List<String>>[
    glossaryExtrasSheetHeaders,
  ];
  if (templateOnly || extras == null) {
    return rows;
  }
  final wb = extras.worldbook;
  if (wb != null) {
    if (wb.collectionText.trim().isNotEmpty) {
      rows.add(<String>[
        '世界书',
        '本合集',
        wb.enabledForBook ? '是' : '否',
        wb.collectionText.trim(),
      ]);
    }
    if (wb.bookText.trim().isNotEmpty || !wb.enabledForBook) {
      rows.add(<String>[
        '世界书',
        '本书',
        wb.enabledForBook ? '是' : '否',
        wb.bookText.trim(),
      ]);
    }
  }
  for (final pref in extras.preferences) {
    if (pref.text.trim().isEmpty) continue;
    rows.add(<String>[
      '翻译偏好',
      pref.scope.label,
      pref.enabled ? '是' : '否',
      pref.text.trim(),
    ]);
  }
  if (extras.collectionExcludeSourceWords.isNotEmpty) {
    rows.add(<String>[
      '替换排除词',
      '本合集',
      '是',
      extras.collectionExcludeSourceWords.join('|'),
    ]);
  }
  if (extras.bookExcludeSourceWords.isNotEmpty) {
    rows.add(<String>[
      '替换排除词',
      '本书',
      '是',
      extras.bookExcludeSourceWords.join('|'),
    ]);
  }
  if (extras.collectionSubjectPack != null &&
      extras.collectionSubjectPack!.isConfigured) {
    final p = extras.collectionSubjectPack!;
    rows.add(<String>[
      '主体替换包',
      '本合集',
      p.enabled ? '是' : '否',
      _encodeSubjectPackPayload(p),
    ]);
  }
  if (extras.bookSubjectPack != null && extras.bookSubjectPack!.isConfigured) {
    final p = extras.bookSubjectPack!;
    rows.add(<String>[
      '主体替换包',
      '本书',
      p.enabled ? '是' : '否',
      _encodeSubjectPackPayload(p),
    ]);
  }
  for (final rule in extras.postReplaceRules) {
    if (rule.from.trim().isEmpty) continue;
    rows.add(<String>[
      '译文替换',
      rule.scope.label,
      rule.enabled ? '是' : '否',
      '${rule.from.trim()} => ${rule.to}',
    ]);
  }
  return rows;
}

List<List<String>> encodeSettingRows(
  GlossaryBookSettingsSnapshot settings, {
  GlossaryExtrasSnapshot? extras,
}) {
  final rows = <List<String>>[
    <String>[
      glossarySettingPrefix,
      'defaults',
      'type=${settings.defaultTypeLabel}',
      'caseSensitive=${settings.defaults.caseSensitive}',
      'active=${settings.defaults.active}',
      'defaultCollection=${settings.defaults.scope == GlossaryScope.collection}',
    ],
  ];
  if (settings.customTypes.isNotEmpty) {
    rows.add(<String>[
      glossarySettingPrefix,
      'types',
      ...settings.customTypes,
    ]);
  }
  for (final entry in settings.optionsByTypeLabel.entries) {
    if (entry.value.isEmpty) continue;
    rows.add(<String>[
      glossarySettingPrefix,
      'options',
      entry.key,
      for (final opt in entry.value) '${opt.label}=${opt.defaultValue}',
    ]);
  }
  if (extras != null) {
    final wb = extras.worldbook;
    if (wb != null) {
      if (wb.collectionText.trim().isNotEmpty) {
        rows.add(<String>[
          glossarySettingPrefix,
          'worldbook',
          'collection',
          wb.enabledForBook ? 'true' : 'false',
          wb.collectionText.trim(),
        ]);
      }
      if (wb.bookText.trim().isNotEmpty || !wb.enabledForBook) {
        rows.add(<String>[
          glossarySettingPrefix,
          'worldbook',
          'book',
          wb.enabledForBook ? 'true' : 'false',
          wb.bookText.trim(),
        ]);
      }
    }
    for (final pref in extras.preferences) {
      if (pref.text.trim().isEmpty) continue;
      rows.add(<String>[
        glossarySettingPrefix,
        'preference',
        pref.scope.id,
        pref.enabled ? 'true' : 'false',
        pref.text.trim(),
      ]);
    }
    if (extras.collectionExcludeSourceWords.isNotEmpty) {
      rows.add(<String>[
        glossarySettingPrefix,
        'post_replace_exclude',
        'collection',
        'true',
        extras.collectionExcludeSourceWords.join('|'),
      ]);
    }
    if (extras.bookExcludeSourceWords.isNotEmpty) {
      rows.add(<String>[
        glossarySettingPrefix,
        'post_replace_exclude',
        'book',
        'true',
        extras.bookExcludeSourceWords.join('|'),
      ]);
    }
    if (extras.collectionSubjectPack != null &&
        extras.collectionSubjectPack!.isConfigured) {
      final p = extras.collectionSubjectPack!;
      rows.add(<String>[
        glossarySettingPrefix,
        'subject_replace_pack',
        'collection',
        p.enabled ? 'true' : 'false',
        _encodeSubjectPackPayload(p),
      ]);
    }
    if (extras.bookSubjectPack != null &&
        extras.bookSubjectPack!.isConfigured) {
      final p = extras.bookSubjectPack!;
      rows.add(<String>[
        glossarySettingPrefix,
        'subject_replace_pack',
        'book',
        p.enabled ? 'true' : 'false',
        _encodeSubjectPackPayload(p),
      ]);
    }
    for (final rule in extras.postReplaceRules) {
      if (rule.from.trim().isEmpty) continue;
      rows.add(<String>[
        glossarySettingPrefix,
        'post_replace',
        rule.scope.id,
        rule.enabled ? 'true' : 'false',
        rule.from.trim(),
        rule.to,
      ]);
    }
  }
  return rows;
}

List<List<String>> glossaryTermsToTableRows(
  List<GlossaryTerm> terms, {
  GlossaryBookSettingsSnapshot? settings,
  GlossaryExtrasSnapshot? csvExtras,
  bool templateOnly = false,
  bool chineseHeaders = false,
  bool chineseValues = false,
}) {
  final rows = <List<String>>[];
  if (settings != null) {
    rows.addAll(encodeSettingRows(settings, extras: csvExtras));
  } else if (csvExtras != null) {
    rows.addAll(encodeExtrasOnlySettingRows(csvExtras));
  }

  final maxAttrPairs = terms.fold<int>(
    0,
    (maxLen, term) => math.max(maxLen, term.visibleAttributes.length),
  );
  final pairCount = templateOnly
      ? math.max(maxAttrPairs, 2)
      : math.max(maxAttrPairs, 1);

  rows.add(<String>[
    ...(chineseHeaders ? glossaryChineseFixedHeaders : glossaryFixedHeaders),
    for (var i = 1; i <= pairCount; i++) ...<String>[
      chineseHeaders ? '属性$i名称' : 'attr${i}_name',
      chineseHeaders ? '属性$i值' : 'attr${i}_value',
    ],
  ]);

  if (templateOnly) return rows;

  for (final term in terms) {
    final typeText = term.typeLabel.trim().isNotEmpty
        ? term.typeLabel.trim()
        : term.typeKey;
    rows.add(<String>[
      term.source,
      term.target,
      typeText,
      term.sourceAliases.join('|'),
      chineseValues
          ? (term.caseSensitive ? '是' : '否')
          : (term.caseSensitive ? 'true' : 'false'),
      term.variants.join('|'),
      term.note,
      chineseValues
          ? (term.active ? '是' : '否')
          : (term.active ? 'true' : 'false'),
      chineseValues ? _chineseScopeLabel(term.scope) : _scopeToken(term.scope),
      term.groupName,
      chineseValues ? term.mode.label : term.mode.id,
      for (final attr in term.visibleAttributes) ...<String>[
        attr.key,
        attr.value,
      ],
    ]);
  }
  return rows;
}

List<List<String>> encodeExtrasOnlySettingRows(GlossaryExtrasSnapshot extras) {
  final rows = <List<String>>[];
  final wb = extras.worldbook;
  if (wb != null) {
    if (wb.collectionText.trim().isNotEmpty) {
      rows.add(<String>[
        glossarySettingPrefix,
        'worldbook',
        'collection',
        wb.enabledForBook ? 'true' : 'false',
        wb.collectionText.trim(),
      ]);
    }
    if (wb.bookText.trim().isNotEmpty || !wb.enabledForBook) {
      rows.add(<String>[
        glossarySettingPrefix,
        'worldbook',
        'book',
        wb.enabledForBook ? 'true' : 'false',
        wb.bookText.trim(),
      ]);
    }
  }
  for (final pref in extras.preferences) {
    if (pref.text.trim().isEmpty) continue;
    rows.add(<String>[
      glossarySettingPrefix,
      'preference',
      pref.scope.id,
      pref.enabled ? 'true' : 'false',
      pref.text.trim(),
    ]);
  }
  if (extras.collectionExcludeSourceWords.isNotEmpty) {
    rows.add(<String>[
      glossarySettingPrefix,
      'post_replace_exclude',
      'collection',
      'true',
      extras.collectionExcludeSourceWords.join('|'),
    ]);
  }
  if (extras.bookExcludeSourceWords.isNotEmpty) {
    rows.add(<String>[
      glossarySettingPrefix,
      'post_replace_exclude',
      'book',
      'true',
      extras.bookExcludeSourceWords.join('|'),
    ]);
  }
  if (extras.collectionSubjectPack != null &&
      extras.collectionSubjectPack!.isConfigured) {
    final p = extras.collectionSubjectPack!;
    rows.add(<String>[
      glossarySettingPrefix,
      'subject_replace_pack',
      'collection',
      p.enabled ? 'true' : 'false',
      _encodeSubjectPackPayload(p),
    ]);
  }
  if (extras.bookSubjectPack != null && extras.bookSubjectPack!.isConfigured) {
    final p = extras.bookSubjectPack!;
    rows.add(<String>[
      glossarySettingPrefix,
      'subject_replace_pack',
      'book',
      p.enabled ? 'true' : 'false',
      _encodeSubjectPackPayload(p),
    ]);
  }
  for (final rule in extras.postReplaceRules) {
    if (rule.from.trim().isEmpty) continue;
    rows.add(<String>[
      glossarySettingPrefix,
      'post_replace',
      rule.scope.id,
      rule.enabled ? 'true' : 'false',
      rule.from.trim(),
      rule.to,
    ]);
  }
  return rows;
}

String encodeGlossaryCsv(
  List<GlossaryTerm> terms, {
  GlossaryBookSettingsSnapshot? settings,
  GlossaryExtrasSnapshot? extras,
  bool includeBom = true,
  bool templateOnly = false,
}) {
  final buffer = StringBuffer();
  if (includeBom) buffer.write('\uFEFF');
  for (final row in glossaryTermsToTableRows(
    terms,
    settings: settings,
    csvExtras: extras,
    templateOnly: templateOnly,
  )) {
    buffer.writeln(row.map(_escapeCsvField).join(','));
  }
  return buffer.toString();
}

String _chineseScopeLabel(GlossaryScope scope) => switch (scope) {
  GlossaryScope.collection => '本合集',
  GlossaryScope.book => '本书',
  GlossaryScope.global => '本书',
};

String _scopeToken(GlossaryScope scope) => switch (scope) {
  GlossaryScope.collection => 'collection',
  GlossaryScope.book => 'book',
  GlossaryScope.global => 'book',
};

String _escapeCsvField(String value) {
  final needsQuote = value.contains(',') ||
      value.contains('"') ||
      value.contains('\n') ||
      value.contains('\r');
  if (!needsQuote) return value;
  return '"${value.replaceAll('"', '""')}"';
}

GlossaryParseResult parseGlossaryImport(
  String raw, {
  required GlossaryScope defaultScope,
  bool defaultCaseSensitive = true,
}) {
  var text = raw;
  if (text.startsWith('\uFEFF')) {
    text = text.substring(1);
  }
  final trimmed = text.trim();
  if (trimmed.isEmpty) {
    return const GlossaryParseResult(
      entries: <GlossaryImportEntry>[],
      skippedLines: 0,
      warnings: <String>[],
      detectedFormat: 'text',
    );
  }

  final csvRows = _parseCsvRows(trimmed);
  final nonEmptyCsvRows = csvRows
      .where((row) => row.any((cell) => cell.trim().isNotEmpty))
      .toList(growable: false);
  final hasSettingRow = nonEmptyCsvRows.any(_isSettingRow);
  if (nonEmptyCsvRows.isNotEmpty &&
      (hasSettingRow ||
          _looksLikeHeader(nonEmptyCsvRows.first) ||
          nonEmptyCsvRows.any((row) => row.length >= 2))) {
    return parseGlossaryTabularRows(
      nonEmptyCsvRows,
      defaultScope: defaultScope,
      defaultCaseSensitive: defaultCaseSensitive,
      detectedFormat: 'csv',
    );
  }

  return _parseLineTextImport(
    trimmed,
    defaultScope: defaultScope,
    defaultCaseSensitive: defaultCaseSensitive,
  );
}

bool _isSettingRow(List<String> row) =>
    row.isNotEmpty && row.first.trim().toUpperCase() == glossarySettingPrefix;

GlossaryBookSettingsSnapshot? _parseSettingsRows(List<List<String>> settingRows) {
  final filtered = settingRows.where((r) {
    if (r.length < 2) return false;
    final sec = r[1].trim().toLowerCase();
    return sec == 'defaults' || sec == 'types' || sec == 'options';
  }).toList(growable: false);
  if (filtered.isEmpty) return null;
  var defaultTypeLabel = '角色名';
  var defaultCaseSensitive = true;
  var defaultActive = true;
  var defaultScope = GlossaryScope.book;
  final customTypes = <String>[];
  final optionsByTypeLabel = <String, List<GlossaryAttributeOptionDef>>{};

  for (final row in filtered) {
    if (row.length < 2) continue;
    final section = row[1].trim().toLowerCase();
    if (section == 'defaults') {
      for (var i = 2; i < row.length; i++) {
        final item = row[i].trim();
        final eq = item.indexOf('=');
        if (eq <= 0) continue;
        final k = item.substring(0, eq).trim().toLowerCase();
        final v = item.substring(eq + 1).trim();
        switch (k) {
          case 'type':
            if (v.isNotEmpty) defaultTypeLabel = v;
          case 'casesensitive':
            defaultCaseSensitive = _readBool(v, defaultValue: true);
          case 'active':
            defaultActive = _readBool(v, defaultValue: true);
          case 'defaultcollection':
            defaultScope = _readBool(v, defaultValue: false)
                ? GlossaryScope.collection
                : GlossaryScope.book;
        }
      }
    } else if (section == 'types') {
      for (var i = 2; i < row.length; i++) {
        final label = row[i].trim();
        if (label.isNotEmpty && !customTypes.contains(label)) {
          customTypes.add(label);
        }
      }
    } else if (section == 'options' && row.length >= 3) {
      final typeLabel = row[2].trim();
      if (typeLabel.isEmpty) continue;
      final defs = optionsByTypeLabel.putIfAbsent(
        typeLabel,
        () => <GlossaryAttributeOptionDef>[],
      );
      for (var i = 3; i < row.length; i++) {
        final rawOpt = row[i].trim();
        if (rawOpt.isEmpty) continue;
        final eq = rawOpt.indexOf('=');
        final label = (eq >= 0 ? rawOpt.substring(0, eq) : rawOpt).trim();
        final defVal = eq >= 0 ? rawOpt.substring(eq + 1).trim() : '';
        if (label.isEmpty) continue;
        final idx = defs.indexWhere((d) => d.label == label);
        final opt = GlossaryAttributeOptionDef(
          label: label,
          defaultValue: defVal,
        );
        if (idx >= 0) {
          defs[idx] = opt;
        } else {
          defs.add(opt);
        }
      }
    }
  }

  return GlossaryBookSettingsSnapshot(
    defaults: GlossaryDefaults(
      typeKey: _resolveType('', defaultTypeLabel).$1,
      caseSensitive: defaultCaseSensitive,
      active: defaultActive,
      scope: defaultScope,
    ),
    defaultTypeLabel: defaultTypeLabel,
    customTypes: customTypes,
    optionsByTypeLabel: optionsByTypeLabel,
  );
}

GlossaryExtrasSnapshot? _parseExtrasFromSettingRows(
  List<List<String>> settingRows,
) {
  String bookWb = '';
  String colWb = '';
  var wbEnabled = true;
  var hasWb = false;
  final prefs = <GlossaryPreferenceRecord>[];
  final replaceRules = <PostReplaceRule>[];
  final bookExcludes = <String>[];
  final colExcludes = <String>[];
  SubjectReplacePack? bookSubjectPack;
  SubjectReplacePack? colSubjectPack;

  for (final row in settingRows) {
    if (row.length < 2) continue;
    final section = row[1].trim().toLowerCase();
    if (section == 'worldbook') {
      final scopeTok = row.length >= 3 ? row[2].trim().toLowerCase() : 'book';
      final enabled = row.length >= 4
          ? _readBool(row[3], defaultValue: true)
          : true;
      final content = row.length >= 5 ? row[4].trim() : '';
      hasWb = true;
      wbEnabled = enabled;
      if (scopeTok == 'collection' || scopeTok == '合集' || scopeTok == '本合集') {
        colWb = content;
      } else {
        bookWb = content;
      }
    } else if (section == 'preference') {
      final scopeTok = row.length >= 3 ? row[2].trim().toLowerCase() : 'book';
      final enabled = row.length >= 4
          ? _readBool(row[3], defaultValue: true)
          : true;
      final text = row.length >= 5 ? row[4].trim() : '';
      if (text.isEmpty) continue;
      prefs.add(
        GlossaryPreferenceRecord(
          scope: _parsePrefScope(scopeTok),
          enabled: enabled,
          text: text,
        ),
      );
    } else if (section == 'post_replace') {
      final scopeTok = row.length >= 3 ? row[2].trim().toLowerCase() : 'book';
      final enabled = row.length >= 4
          ? _readBool(row[3], defaultValue: true)
          : true;
      final fromCol = row.length >= 5 ? row[4].trim() : '';
      final toCol = row.length >= 6 ? row[5] : null;
      final parsed = _parsePostReplacePair(
        content: fromCol,
        explicitTo: toCol,
        scope: PostReplaceScope.fromId(scopeTok),
        enabled: enabled,
        index: replaceRules.length,
      );
      if (parsed != null) replaceRules.add(parsed);
    } else if (section == 'post_replace_exclude') {
      final scopeTok = row.length >= 3 ? row[2].trim().toLowerCase() : 'book';
      final words = PostReplaceScopeData.parseExcludeWords(
        row.length >= 5 ? row[4] : '',
      );
      if (PostReplaceScope.fromId(scopeTok) == PostReplaceScope.collection) {
        colExcludes.addAll(words);
      } else {
        bookExcludes.addAll(words);
      }
    } else if (section == 'subject_replace_pack') {
      final scopeTok = row.length >= 3 ? row[2].trim().toLowerCase() : 'book';
      final enabled = row.length >= 4
          ? _readBool(row[3], defaultValue: true)
          : true;
      final payload = row.length >= 5 ? row[4] : '';
      final parsed = _parseSubjectPackPayload(payload, enabled: enabled);
      if (parsed != null) {
        if (PostReplaceScope.fromId(scopeTok) == PostReplaceScope.collection) {
          colSubjectPack = parsed;
        } else {
          bookSubjectPack = parsed;
        }
      }
    }
  }

  if (!hasWb &&
      prefs.isEmpty &&
      replaceRules.isEmpty &&
      bookExcludes.isEmpty &&
      colExcludes.isEmpty &&
      bookSubjectPack == null &&
      colSubjectPack == null) {
    return null;
  }
  return GlossaryExtrasSnapshot(
    worldbook: hasWb
        ? WorldbookData(
            bookText: bookWb,
            collectionText: colWb,
            enabledForBook: wbEnabled,
          )
        : null,
    preferences: List<GlossaryPreferenceRecord>.unmodifiable(prefs),
    postReplaceRules: List<PostReplaceRule>.unmodifiable(replaceRules),
    bookExcludeSourceWords: PostReplaceScopeData.parseExcludeWords(
      bookExcludes.join('|'),
    ),
    collectionExcludeSourceWords: PostReplaceScopeData.parseExcludeWords(
      colExcludes.join('|'),
    ),
    bookSubjectPack: bookSubjectPack,
    collectionSubjectPack: colSubjectPack,
  );
}

GlossaryExtrasSnapshot? parseGlossaryExtrasSheetRows(List<List<String>> rows) {
  final nonEmpty = rows
      .where((row) => row.any((cell) => cell.trim().isNotEmpty))
      .toList(growable: false);
  if (nonEmpty.isEmpty) return null;

  var start = 0;
  var kindCol = 0;
  var scopeCol = 1;
  var enabledCol = 2;
  var contentCol = 3;

  final firstLower = nonEmpty.first.map((c) => c.trim().toLowerCase()).toList();
  if (firstLower.contains('类别') ||
      firstLower.contains('kind') ||
      firstLower.contains('type') ||
      firstLower.contains('内容') ||
      firstLower.contains('content')) {
    start = 1;
    final foundKind = _findCol(firstLower, const ['类别', 'kind', 'type', '类型']);
    final foundScope = _findCol(firstLower, const ['范围', 'scope', '适用范围']);
    final foundEnabled = _findCol(firstLower, const ['是否启用', '启用', 'enabled', 'active']);
    final foundContent = _findCol(firstLower, const ['内容', 'content', 'text', '文本']);
    if (foundKind >= 0) kindCol = foundKind;
    if (foundScope >= 0) scopeCol = foundScope;
    if (foundEnabled >= 0) enabledCol = foundEnabled;
    if (foundContent >= 0) contentCol = foundContent;
  }

  String bookWb = '';
  String colWb = '';
  var wbEnabled = true;
  var hasWb = false;
  final prefs = <GlossaryPreferenceRecord>[];
  final replaceRules = <PostReplaceRule>[];
  final bookExcludes = <String>[];
  final colExcludes = <String>[];
  SubjectReplacePack? bookSubjectPack;
  SubjectReplacePack? colSubjectPack;

  for (var i = start; i < nonEmpty.length; i++) {
    final row = nonEmpty[i];
    final kind = _cellAt(row, kindCol).trim().toLowerCase();
    final scopeRaw = _cellAt(row, scopeCol).trim().toLowerCase();
    final enabled = _readBool(_cellAt(row, enabledCol), defaultValue: true);
    final content = _cellAt(row, contentCol).trim();
    if (kind == '世界书' || kind == 'worldbook') {
      hasWb = true;
      wbEnabled = enabled;
      if (scopeRaw == '本合集' || scopeRaw == '合集' || scopeRaw == 'collection') {
        colWb = content;
      } else {
        bookWb = content;
      }
    } else if (kind == '翻译偏好' || kind == 'preference' || kind == '偏好') {
      if (content.isEmpty) continue;
      prefs.add(
        GlossaryPreferenceRecord(
          scope: _parsePrefScope(scopeRaw),
          enabled: enabled,
          text: content,
        ),
      );
    } else if (kind == '译文替换' || kind == 'post_replace' || kind == '后处理替换') {
      final explicitTo =
          row.length > contentCol + 1 ? row[contentCol + 1] : null;
      final parsed = _parsePostReplacePair(
        content: content,
        explicitTo: explicitTo,
        scope: PostReplaceScope.fromId(scopeRaw),
        enabled: enabled,
        index: replaceRules.length,
      );
      if (parsed != null) replaceRules.add(parsed);
    } else if (kind == '替换排除词' ||
        kind == 'post_replace_exclude' ||
        kind == '排除词') {
      final words = PostReplaceScopeData.parseExcludeWords(content);
      if (PostReplaceScope.fromId(scopeRaw) == PostReplaceScope.collection) {
        colExcludes.addAll(words);
      } else {
        bookExcludes.addAll(words);
      }
    } else if (kind == '主体替换包' || kind == 'subject_replace_pack') {
      final parsed = _parseSubjectPackPayload(content, enabled: enabled);
      if (parsed != null) {
        if (PostReplaceScope.fromId(scopeRaw) == PostReplaceScope.collection) {
          colSubjectPack = parsed;
        } else {
          bookSubjectPack = parsed;
        }
      }
    }
  }

  if (!hasWb &&
      prefs.isEmpty &&
      replaceRules.isEmpty &&
      bookExcludes.isEmpty &&
      colExcludes.isEmpty &&
      bookSubjectPack == null &&
      colSubjectPack == null) {
    return null;
  }
  return GlossaryExtrasSnapshot(
    worldbook: hasWb
        ? WorldbookData(
            bookText: bookWb,
            collectionText: colWb,
            enabledForBook: wbEnabled,
          )
        : null,
    preferences: List<GlossaryPreferenceRecord>.unmodifiable(prefs),
    postReplaceRules: List<PostReplaceRule>.unmodifiable(replaceRules),
    bookExcludeSourceWords: PostReplaceScopeData.parseExcludeWords(
      bookExcludes.join('|'),
    ),
    collectionExcludeSourceWords: PostReplaceScopeData.parseExcludeWords(
      colExcludes.join('|'),
    ),
    bookSubjectPack: bookSubjectPack,
    collectionSubjectPack: colSubjectPack,
  );
}

String _encodeSubjectPackPayload(SubjectReplacePack pack) =>
    '${pack.noun.trim()}|${pack.effectiveClassifier}|${pack.disabledKeys.join(',')}';

SubjectReplacePack? _parseSubjectPackPayload(
  String raw, {
  required bool enabled,
}) {
  final parts = raw.split(RegExp(r'[|｜]'));
  final noun = parts.isNotEmpty ? parts[0].trim() : '';
  if (noun.isEmpty) return null;
  final classifier =
      parts.length >= 2 && parts[1].trim().isNotEmpty ? parts[1].trim() : '个';
  final disabled = parts.length >= 3
      ? parts[2]
            .split(RegExp(r'[,，;\s]+'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false)
      : SubjectReplacePack.defaultDisabledKeys;
  return SubjectReplacePack(
    enabled: enabled,
    noun: noun,
    classifier: classifier,
    disabledKeys: List<String>.unmodifiable(disabled),
  );
}

PostReplaceRule? _parsePostReplacePair({
  required String content,
  required String? explicitTo,
  required PostReplaceScope scope,
  required bool enabled,
  required int index,
}) {
  if (explicitTo != null && content.trim().isNotEmpty) {
    return PostReplaceRule(
      id: 'imp_${scope.id}_$index',
      from: content.trim(),
      to: explicitTo,
      enabled: enabled,
      scope: scope,
    );
  }
  for (final sep in const <String>['=>', '->', '→']) {
    final idx = content.indexOf(sep);
    if (idx > 0) {
      final from = content.substring(0, idx).trim();
      final to = content.substring(idx + sep.length).trim();
      if (from.isNotEmpty) {
        return PostReplaceRule(
          id: 'imp_${scope.id}_$index',
          from: from,
          to: to,
          enabled: enabled,
          scope: scope,
        );
      }
    }
  }
  return null;
}

TranslationPreferenceScope _parsePrefScope(String lower) {
  if (lower == 'global' || lower == '全局') {
    return TranslationPreferenceScope.global;
  }
  if (lower == 'collection' || lower == '本合集' || lower == '合集') {
    return TranslationPreferenceScope.collection;
  }
  return TranslationPreferenceScope.book;
}

GlossaryParseResult parseGlossaryTabularRows(
  List<List<String>> rows, {
  required GlossaryScope defaultScope,
  bool defaultCaseSensitive = true,
  required String detectedFormat,
  GlossaryExtrasSnapshot? sheetExtras,
}) {
  final nonEmpty = rows
      .where((row) => row.any((cell) => cell.trim().isNotEmpty))
      .toList(growable: false);
  if (nonEmpty.isEmpty && (sheetExtras == null || !sheetExtras.hasAnyContent)) {
    return GlossaryParseResult(
      entries: const <GlossaryImportEntry>[],
      skippedLines: 0,
      warnings: const <String>[],
      detectedFormat: detectedFormat,
    );
  }

  final settingRows = <List<String>>[];
  final dataRows = <List<String>>[];
  for (final row in nonEmpty) {
    if (_isSettingRow(row)) {
      settingRows.add(row);
    } else {
      dataRows.add(row);
    }
  }
  final settings = _parseSettingsRows(settingRows);
  final effectiveExtras =
      sheetExtras ?? _parseExtrasFromSettingRows(settingRows);

  if (dataRows.isEmpty) {
    return GlossaryParseResult(
      entries: const <GlossaryImportEntry>[],
      skippedLines: 0,
      warnings: const <String>[],
      detectedFormat: detectedFormat,
      settings: settings,
      extras: effectiveExtras,
    );
  }

  final warnings = <String>[];
  final entries = <GlossaryImportEntry>[];
  var skipped = 0;

  var startIndex = 0;
  var sourceCol = 0;
  var targetCol = 1;
  var typeCol = 2;
  var aliasesCol = 3;
  var caseCol = 4;
  var variantsCol = 5;
  var noteCol = 6;
  var activeCol = 7;
  var scopeCol = 8;
  var groupCol = -1;
  var modeCol = -1;
  var legacyAttrsCol = -1;
  var trailingStartCol = 9;

  if (_looksLikeHeader(dataRows.first)) {
    startIndex = 1;
    final header = dataRows.first
        .map((cell) => cell.trim().toLowerCase())
        .toList(growable: false);
    sourceCol = _findCol(header, const ['source', 'word', '原文', '源词', '英文源词']);
    targetCol = _findCol(header, const ['target', 'translation', '译名', '目标译名']);
    typeCol = _findCol(header, const ['type', 'typekey', 'typelabel', '类型']);
    aliasesCol = _findCol(
      header,
      const ['sourcealiases', 'source_aliases', 'aliases', '英文别名', '译名变体', '别名'],
    );
    caseCol = _findCol(
      header,
      const ['casesensitive', 'case_sensitive', '区分大小写', '强制匹配大小写', '大小写'],
    );
    variantsCol = _findCol(header, const ['variants', '错误变体', '变体']);
    noteCol = _findCol(header, const ['note', '备注', '笔记']);
    activeCol = _findCol(header, const ['active', 'enabled', '是否启用', '启用']);
    scopeCol = _findCol(header, const ['scope', '适用范围', '范围']);
    groupCol = _findCol(header, const ['group', 'groupname', 'group_name', '分组']);
    modeCol = _findCol(header, const ['mode', '模式', '条目模式', '词条模式']);
    legacyAttrsCol = _findCol(
      header,
      const ['attributes', 'attrs', '附加选项', '属性'],
    );

    if (sourceCol < 0 || targetCol < 0) {
      warnings.add('表格表头缺少 source/target 列');
      return GlossaryParseResult(
        entries: const <GlossaryImportEntry>[],
        skippedLines: dataRows.length,
        warnings: warnings,
        detectedFormat: detectedFormat,
        settings: settings,
        extras: effectiveExtras,
      );
    }

    trailingStartCol = <int>[
      sourceCol,
      targetCol,
      typeCol,
      aliasesCol,
      caseCol,
      variantsCol,
      noteCol,
      activeCol,
      scopeCol,
      groupCol,
      modeCol,
      legacyAttrsCol,
    ].fold<int>(-1, math.max) + 1;
  }

  for (var i = startIndex; i < dataRows.length; i++) {
    final row = dataRows[i];
    final source = _cellAt(row, sourceCol).trim();
    final target = _cellAt(row, targetCol).trim();
    if (source.isEmpty || target.isEmpty) {
      skipped++;
      continue;
    }
    final typeRaw = _cellAt(row, typeCol).trim();
    final type = _resolveType(typeRaw, typeRaw);
    final rawScope = _normalizeScopeToken(_cellAt(row, scopeCol).trim());
    final scope = _resolveScope(rawScope, defaultScope);
    final activeText = _cellAt(row, activeCol).trim();
    final active = activeText.isEmpty
        ? (settings?.defaults.active ?? true)
        : _readBool(activeText, defaultValue: true);
    final caseText = _cellAt(row, caseCol).trim();
    final effectiveDefaultCase =
        settings?.defaults.caseSensitive ?? defaultCaseSensitive;
    final caseSensitive = caseText.isEmpty
        ? effectiveDefaultCase
        : _readBool(caseText, defaultValue: effectiveDefaultCase);
    final sourceAliases = _parseTokenList(_cellAt(row, aliasesCol));
    final variants = _parseTokenList(_cellAt(row, variantsCol));
    final note = _cellAt(row, noteCol).trim();
    final groupName = _cellAt(row, groupCol).trim();
    final mode = GlossaryTermMode.fromId(_cellAt(row, modeCol));

    final attributes = <String, String>{};
    if (legacyAttrsCol >= 0) {
      attributes.addAll(_parseAttributes(_cellAt(row, legacyAttrsCol)));
    }
    var col = trailingStartCol;
    while (col < row.length) {
      final key = row[col].trim();
      if (key.isEmpty) {
        col++;
        continue;
      }
      final val = col + 1 < row.length ? row[col + 1].trim() : '';
      if (val.isNotEmpty) {
        attributes[key] = val;
      }
      col += 2;
    }

    entries.add(
      GlossaryImportEntry(
        rawScope: rawScope,
        draft: GlossaryTermDraft(
          source: source,
          target: target,
          typeKey: type.$1,
          typeLabel: type.$2,
          mode: mode,
          scope: scope,
          groupName: groupName,
          note: note,
          active: active,
          caseSensitive: caseSensitive,
          attributes: attributes,
          sourceAliases: sourceAliases,
          variants: variants,
        ),
      ),
    );
  }

  return GlossaryParseResult(
    entries: _dedupeEntries(entries),
    skippedLines: skipped,
    warnings: warnings,
    detectedFormat: detectedFormat,
    settings: settings,
    extras: effectiveExtras,
  );
}

GlossaryParseResult _parseLineTextImport(
  String text, {
  required GlossaryScope defaultScope,
  required bool defaultCaseSensitive,
}) {
  final entries = <GlossaryImportEntry>[];
  var skipped = 0;

  for (final rawLine in text.split(RegExp(r'\r?\n'))) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) {
      continue;
    }
    final pair = _splitKeyValueLine(line);
    if (pair == null) {
      skipped++;
      continue;
    }
    entries.add(
      GlossaryImportEntry(
        draft: GlossaryTermDraft(
          source: pair.$1,
          target: pair.$2,
          typeKey: 'term',
          typeLabel: termTypeLabelFor('term'),
          scope: defaultScope,
          caseSensitive: defaultCaseSensitive,
        ),
      ),
    );
  }

  return GlossaryParseResult(
    entries: _dedupeEntries(entries),
    skippedLines: skipped,
    warnings: const <String>[],
    detectedFormat: 'text',
  );
}

(String, String)? _splitKeyValueLine(String line) {
  for (final sep in const <String>['\t', '->', '=>', '=', '：', ':']) {
    final idx = line.indexOf(sep);
    if (idx <= 0) continue;
    final left = line.substring(0, idx).trim();
    final right = line.substring(idx + sep.length).trim();
    if (left.isNotEmpty && right.isNotEmpty) {
      return (left, right);
    }
  }
  return null;
}

List<GlossaryImportEntry> _dedupeEntries(List<GlossaryImportEntry> entries) {
  final byKey = <String, GlossaryImportEntry>{};
  for (final entry in entries) {
    final scope = entry.rawScope ?? _scopeToken(entry.draft.scope);
    final key = '$scope|${entry.draft.source.toLowerCase()}';
    byKey[key] = entry;
  }
  return byKey.values.toList(growable: false);
}

List<List<String>> _parseCsvRows(String input) {
  final rows = <List<String>>[];
  var currentRow = <String>[];
  final cell = StringBuffer();
  var inQuotes = false;

  for (var i = 0; i < input.length; i++) {
    final ch = input[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < input.length && input[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        cell.write(ch);
      }
      continue;
    }

    if (ch == '"') {
      if (cell.isEmpty) {
        inQuotes = true;
      } else {
        cell.write(ch);
      }
    } else if (ch == ',') {
      currentRow.add(cell.toString());
      cell.clear();
    } else if (ch == '\r') {
      if (i + 1 < input.length && input[i + 1] == '\n') i++;
      currentRow.add(cell.toString());
      cell.clear();
      rows.add(currentRow);
      currentRow = <String>[];
    } else if (ch == '\n') {
      currentRow.add(cell.toString());
      cell.clear();
      rows.add(currentRow);
      currentRow = <String>[];
    } else {
      cell.write(ch);
    }
  }

  if (cell.isNotEmpty || currentRow.isNotEmpty) {
    currentRow.add(cell.toString());
    rows.add(currentRow);
  }
  return rows;
}

bool _looksLikeHeader(List<String> row) {
  final lower = row.map((cell) => cell.trim().toLowerCase()).toSet();
  final hasSource =
      lower.contains('source') ||
      lower.contains('原文') ||
      lower.contains('源词') ||
      lower.contains('英文源词');
  final hasTarget =
      lower.contains('target') ||
      lower.contains('译名') ||
      lower.contains('目标译名');
  return hasSource && hasTarget;
}

int _findCol(List<String> header, List<String> candidates) {
  for (var i = 0; i < header.length; i++) {
    if (candidates.contains(header[i])) return i;
  }
  return -1;
}

String _cellAt(List<String> row, int col) =>
    (col >= 0 && col < row.length) ? row[col] : '';

(String, String) _resolveType(String keyRaw, String labelRaw) {
  final k = keyRaw.trim();
  final l = labelRaw.trim();
  for (final builtIn in builtInTermTypes) {
    if (k.toLowerCase() == builtIn.key.toLowerCase() ||
        l == builtIn.label ||
        k == builtIn.label) {
      return (builtIn.key, builtIn.label);
    }
  }
  if (k.isNotEmpty && l.isNotEmpty) return (k, l);
  if (k.isNotEmpty) return (k, termTypeLabelFor(k));
  if (l.isNotEmpty) return (l, l);
  return ('term', termTypeLabelFor('term'));
}

String? _normalizeScopeToken(String raw) {
  final lower = raw.trim().toLowerCase();
  if (lower == 'collection' || lower == '合集' || lower == '本合集') {
    return 'collection';
  }
  if (lower == 'book' || lower == '本书') {
    return 'book';
  }
  return null;
}

GlossaryScope _resolveScope(String? rawScope, GlossaryScope defaultScope) {
  if (rawScope == 'collection') return GlossaryScope.collection;
  if (rawScope == 'book') return GlossaryScope.book;
  return defaultScope;
}

bool _readBool(Object? raw, {required bool defaultValue}) {
  if (raw is bool) return raw;
  if (raw is num) return raw != 0;
  if (raw is String) {
    final lower = raw.trim().toLowerCase();
    if (lower == 'true' || lower == '1' || lower == 'yes' || lower == '是') {
      return true;
    }
    if (lower == 'false' || lower == '0' || lower == 'no' || lower == '否') {
      return false;
    }
  }
  return defaultValue;
}

List<String> _parseTokenList(String raw) {
  if (raw.trim().isEmpty) return const <String>[];
  return raw
      .split(RegExp(r'[|,，;\n]'))
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

Map<String, String> _parseAttributes(String raw) {
  if (raw.trim().isEmpty) return const <String, String>{};
  try {
    final decoded = jsonDecode(raw.trim());
    if (decoded is Map) {
      return <String, String>{
        for (final entry in decoded.entries)
          if (entry.value != null && entry.value.toString().trim().isNotEmpty)
            entry.key.toString().trim(): entry.value.toString().trim(),
      };
    }
  } catch (_) {}
  return const <String, String>{};
}
