import 'dart:convert';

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
  });

  final List<GlossaryImportEntry> entries;
  final int skippedLines;
  final List<String> warnings;
  final String detectedFormat;

  String get formatLabel => switch (detectedFormat) {
    'json' => 'JSON',
    'csv' => 'CSV',
    _ => '文本',
  };
}

String encodeGlossaryJson(List<GlossaryTerm> terms, {DateTime? exportedAt}) {
  final payload = <String, Object?>{
    'version': 1,
    'exportedAt': (exportedAt ?? DateTime.now()).toIso8601String(),
    'terms': <Map<String, Object?>>[
      for (final term in terms)
        <String, Object?>{
          'source': term.source,
          'target': term.target,
          'typeKey': term.typeKey,
          'typeLabel': term.typeLabel,
          'scope': _scopeToken(term.scope),
          'active': term.active,
          'caseSensitive': term.caseSensitive,
          'priority': term.priority,
          'note': term.note,
          'variants': term.variants,
          'attributes': term.attributes,
        },
    ],
  };
  return const JsonEncoder.withIndent('  ').convert(payload);
}

String encodeGlossaryCsv(List<GlossaryTerm> terms, {bool includeBom = true}) {
  final buffer = StringBuffer();
  if (includeBom) buffer.write('\uFEFF');
  buffer.writeln(
    'source,target,type,scope,active,caseSensitive,variants,note,attributes',
  );
  for (final term in terms) {
    final typeText = term.typeLabel.trim().isNotEmpty
        ? term.typeLabel.trim()
        : term.typeKey;
    final attrsText = term.attributes.isEmpty
        ? ''
        : jsonEncode(term.attributes);
    final row = <String>[
      term.source,
      term.target,
      typeText,
      _scopeToken(term.scope),
      term.active ? 'true' : 'false',
      term.caseSensitive ? 'true' : 'false',
      term.variants.join('|'),
      term.note,
      attrsText,
    ];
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

  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    return _parseJsonImport(trimmed, defaultScope: defaultScope);
  }

  final csvRows = _parseCsvRows(trimmed);
  final nonEmptyCsvRows = csvRows
      .where((row) => row.any((cell) => cell.trim().isNotEmpty))
      .toList(growable: false);
  if (nonEmptyCsvRows.isNotEmpty &&
      (_looksLikeCsvHeader(nonEmptyCsvRows.first) ||
          nonEmptyCsvRows.any((row) => row.length >= 2))) {
    return _parseCsvImport(nonEmptyCsvRows, defaultScope: defaultScope);
  }

  return _parseLineTextImport(trimmed, defaultScope: defaultScope);
}

GlossaryParseResult _parseJsonImport(
  String trimmed, {
  required GlossaryScope defaultScope,
}) {
  final warnings = <String>[];
  final entries = <GlossaryImportEntry>[];
  var skipped = 0;

  try {
    final decoded = jsonDecode(trimmed);
    List<dynamic>? rawList;
    if (decoded is List) {
      rawList = decoded;
    } else if (decoded is Map && decoded['terms'] is List) {
      rawList = decoded['terms'] as List<dynamic>;
    } else if (decoded is Map) {
      warnings.add('JSON 中未找到 terms 列表');
      return GlossaryParseResult(
        entries: entries,
        skippedLines: 1,
        warnings: warnings,
        detectedFormat: 'json',
      );
    }

    if (rawList == null) {
      warnings.add('JSON 顶层需为数组或包含 terms 数组的对象');
      return GlossaryParseResult(
        entries: entries,
        skippedLines: 1,
        warnings: warnings,
        detectedFormat: 'json',
      );
    }

    for (final item in rawList) {
      if (item is! Map) {
        skipped++;
        continue;
      }
      final source = _readString(item, const ['source', 'word', 'term', '原文', '英文源词']);
      final target = _readString(item, const ['target', 'translation', '译名', '目标译名']);
      if (source.isEmpty || target.isEmpty) {
        skipped++;
        continue;
      }
      final typeKeyRaw = _readString(item, const ['typeKey', 'type']);
      final typeLabelRaw = _readString(item, const ['typeLabel', 'typeName', '类型']);
      final type = _resolveType(typeKeyRaw, typeLabelRaw);
      final rawScope = _normalizeScopeToken(
        _readString(item, const ['scope', '范围']),
      );
      final scope = _resolveScope(rawScope, defaultScope);
      final active = _readBool(item['active'], defaultValue: true);
      final caseSensitive =
          _readBool(item['caseSensitive'], defaultValue: false);
      final priority = _readInt(item['priority'], defaultValue: 0);
      final note = _readString(item, const ['note', '备注', '笔记']);
      final variants = _parseVariants(item['variants'] ?? item['错误变体']);
      final attributes = _parseAttributes(item['attributes'] ?? item['属性']);

      entries.add(
        GlossaryImportEntry(
          rawScope: rawScope,
          draft: GlossaryTermDraft(
            source: source,
            target: target,
            typeKey: type.$1,
            typeLabel: type.$2,
            scope: scope,
            note: note,
            priority: priority,
            active: active,
            caseSensitive: caseSensitive,
            attributes: attributes,
            variants: variants,
          ),
        ),
      );
    }
  } on FormatException catch (error) {
    warnings.add('JSON 解析失败：${error.message}');
    return GlossaryParseResult(
      entries: const <GlossaryImportEntry>[],
      skippedLines: 1,
      warnings: warnings,
      detectedFormat: 'json',
    );
  }

  return GlossaryParseResult(
    entries: _dedupeEntries(entries),
    skippedLines: skipped,
    warnings: warnings,
    detectedFormat: 'json',
  );
}

GlossaryParseResult _parseCsvImport(
  List<List<String>> rows, {
  required GlossaryScope defaultScope,
}) {
  final warnings = <String>[];
  final entries = <GlossaryImportEntry>[];
  var skipped = 0;

  var startIndex = 0;
  var sourceCol = 0;
  var targetCol = 1;
  var typeCol = 2;
  var scopeCol = -1;
  var activeCol = -1;
  var caseCol = -1;
  var variantsCol = 4;
  var noteCol = 3;
  var attrsCol = -1;

  if (_looksLikeCsvHeader(rows.first)) {
    startIndex = 1;
    final header = rows.first
        .map((cell) => cell.trim().toLowerCase())
        .toList(growable: false);
    sourceCol = _findCol(header, const ['source', 'word', '原文', '英文源词']);
    targetCol = _findCol(header, const ['target', 'translation', '译名', '目标译名']);
    typeCol = _findCol(header, const ['type', 'typekey', 'typelabel', '类型']);
    scopeCol = _findCol(header, const ['scope', '范围']);
    activeCol = _findCol(header, const ['active', 'enabled', '启用']);
    caseCol = _findCol(header, const ['casesensitive', 'case_sensitive', '大小写']);
    variantsCol = _findCol(header, const ['variants', '错误变体', '变体']);
    noteCol = _findCol(header, const ['note', '备注', '笔记']);
    attrsCol = _findCol(header, const ['attributes', 'attrs', '属性']);

    if (sourceCol < 0 || targetCol < 0) {
      warnings.add('CSV 表头缺少 source/target 列');
      return GlossaryParseResult(
        entries: const <GlossaryImportEntry>[],
        skippedLines: rows.length,
        warnings: warnings,
        detectedFormat: 'csv',
      );
    }
  }

  for (var i = startIndex; i < rows.length; i++) {
    final row = rows[i];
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
        ? true
        : _readBool(activeText, defaultValue: true);
    final caseText = _cellAt(row, caseCol).trim();
    final caseSensitive = caseText.isEmpty
        ? false
        : _readBool(caseText, defaultValue: false);
    final variants = _parseVariants(_cellAt(row, variantsCol));
    final note = _cellAt(row, noteCol).trim();
    final attributes = _parseAttributes(_cellAt(row, attrsCol));

    entries.add(
      GlossaryImportEntry(
        rawScope: rawScope,
        draft: GlossaryTermDraft(
          source: source,
          target: target,
          typeKey: type.$1,
          typeLabel: type.$2,
          scope: scope,
          note: note,
          active: active,
          caseSensitive: caseSensitive,
          attributes: attributes,
          variants: variants,
        ),
      ),
    );
  }

  return GlossaryParseResult(
    entries: _dedupeEntries(entries),
    skippedLines: skipped,
    warnings: warnings,
    detectedFormat: 'csv',
  );
}

GlossaryParseResult _parseLineTextImport(
  String text, {
  required GlossaryScope defaultScope,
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

bool _looksLikeCsvHeader(List<String> row) {
  final lower = row.map((cell) => cell.trim().toLowerCase()).toSet();
  final hasSource =
      lower.contains('source') ||
      lower.contains('原文') ||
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

String _readString(Map<dynamic, dynamic> map, List<String> keys) {
  for (final key in keys) {
    final val = map[key];
    if (val != null) {
      final text = val.toString().trim();
      if (text.isNotEmpty) return text;
    }
  }
  return '';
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

int _readInt(Object? raw, {required int defaultValue}) {
  if (raw is int) return raw;
  if (raw is num) return raw.toInt();
  if (raw is String) return int.tryParse(raw.trim()) ?? defaultValue;
  return defaultValue;
}

List<String> _parseVariants(Object? raw) {
  if (raw is List) {
    return raw
        .map((item) => item.toString().trim())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
  }
  if (raw is String && raw.trim().isNotEmpty) {
    return raw
        .split(RegExp(r'[|,，;\n]'))
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
  }
  return const <String>[];
}

Map<String, String> _parseAttributes(Object? raw) {
  if (raw is Map) {
    return <String, String>{
      for (final entry in raw.entries)
        if (entry.value != null && entry.value.toString().trim().isNotEmpty)
          entry.key.toString().trim(): entry.value.toString().trim(),
    };
  }
  if (raw is String && raw.trim().isNotEmpty) {
    try {
      final decoded = jsonDecode(raw.trim());
      if (decoded is Map) return _parseAttributes(decoded);
    } catch (_) {
      return const <String, String>{};
    }
  }
  return const <String, String>{};
}
