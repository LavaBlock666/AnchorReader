import 'dart:convert';
import 'dart:math' as math;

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

class GlossaryParseResult {
  const GlossaryParseResult({
    required this.entries,
    required this.skippedLines,
    required this.warnings,
    required this.detectedFormat,
    this.settings,
  });

  final List<GlossaryImportEntry> entries;
  final int skippedLines;
  final List<String> warnings;
  final String detectedFormat;
  final GlossaryBookSettingsSnapshot? settings;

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

const String glossarySettingPrefix = '#SETTING';

List<List<String>> encodeSettingRows(GlossaryBookSettingsSnapshot settings) {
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
  return rows;
}

List<List<String>> glossaryTermsToTableRows(
  List<GlossaryTerm> terms, {
  GlossaryBookSettingsSnapshot? settings,
  bool templateOnly = false,
}) {
  final rows = <List<String>>[];
  if (settings != null) {
    rows.addAll(encodeSettingRows(settings));
  }

  final maxAttrPairs = terms.fold<int>(
    0,
    (maxLen, term) => math.max(maxLen, term.visibleAttributes.length),
  );
  final pairCount = templateOnly
      ? math.max(maxAttrPairs, 2)
      : math.max(maxAttrPairs, 1);

  rows.add(<String>[
    ...glossaryFixedHeaders,
    for (var i = 1; i <= pairCount; i++) ...<String>[
      'attr${i}_name',
      'attr${i}_value',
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
      term.caseSensitive ? 'true' : 'false',
      term.variants.join('|'),
      term.note,
      term.active ? 'true' : 'false',
      _scopeToken(term.scope),
      term.groupName,
      term.mode.id,
      for (final attr in term.visibleAttributes) ...<String>[
        attr.key,
        attr.value,
      ],
    ]);
  }
  return rows;
}

String encodeGlossaryCsv(
  List<GlossaryTerm> terms, {
  GlossaryBookSettingsSnapshot? settings,
  bool includeBom = true,
  bool templateOnly = false,
}) {
  final buffer = StringBuffer();
  if (includeBom) buffer.write('\uFEFF');
  for (final row in glossaryTermsToTableRows(
    terms,
    settings: settings,
    templateOnly: templateOnly,
  )) {
    buffer.writeln(row.map(_escapeCsvField).join(','));
  }
  return buffer.toString();
}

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
  if (settingRows.isEmpty) return null;
  var defaultTypeLabel = '角色名';
  var defaultCaseSensitive = true;
  var defaultActive = true;
  var defaultScope = GlossaryScope.book;
  final customTypes = <String>[];
  final optionsByTypeLabel = <String, List<GlossaryAttributeOptionDef>>{};

  for (final row in settingRows) {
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

GlossaryParseResult parseGlossaryTabularRows(
  List<List<String>> rows, {
  required GlossaryScope defaultScope,
  bool defaultCaseSensitive = true,
  required String detectedFormat,
}) {
  final nonEmpty = rows
      .where((row) => row.any((cell) => cell.trim().isNotEmpty))
      .toList(growable: false);
  if (nonEmpty.isEmpty) {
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

  if (dataRows.isEmpty) {
    return GlossaryParseResult(
      entries: const <GlossaryImportEntry>[],
      skippedLines: 0,
      warnings: const <String>[],
      detectedFormat: detectedFormat,
      settings: settings,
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
      const ['sourcealiases', 'source_aliases', 'aliases', '译名变体', '别名'],
    );
    caseCol = _findCol(
      header,
      const ['casesensitive', 'case_sensitive', '强制匹配大小写', '大小写'],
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
