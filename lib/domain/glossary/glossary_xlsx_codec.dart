import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'glossary_codec.dart';
import 'glossary_term.dart';

const int _maxXlsxColumns = 256;

/// Encodes [terms] (with optional leading `#SETTING` rows from [settings])
/// into an OOXML `.xlsx` workbook readable by Excel/WPS/Sheets.
Uint8List encodeGlossaryXlsx(
  List<GlossaryTerm> terms, {
  GlossaryBookSettingsSnapshot? settings,
}) {
  final rows = glossaryTermsToTableRows(terms, settings: settings);
  return _buildXlsxFromRows(rows);
}

/// Encodes a fillable `.xlsx` template containing the current book's
/// `#SETTING` rows and the column headers (with paired attribute columns).
Uint8List encodeGlossaryXlsxTemplate({
  required GlossaryBookSettingsSnapshot settings,
}) {
  final rows = glossaryTermsToTableRows(
    const <GlossaryTerm>[],
    settings: settings,
    templateOnly: true,
  );
  return _buildXlsxFromRows(rows);
}

Uint8List _buildXlsxFromRows(List<List<String>> rows) {
  final archive = Archive();

  void addXml(String path, String xml) {
    final bytes = utf8.encode(xml);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  addXml(
    '[Content_Types].xml',
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    '<Default Extension="xml" ContentType="application/xml"/>'
    '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
    '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
    '</Types>',
  );

  addXml(
    '_rels/.rels',
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
    '</Relationships>',
  );

  addXml(
    'xl/workbook.xml',
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
    '<sheets><sheet name="Glossary" sheetId="1" r:id="rId1"/></sheets>'
    '</workbook>',
  );

  addXml(
    'xl/_rels/workbook.xml.rels',
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>'
    '</Relationships>',
  );

  final sheet = StringBuffer()
    ..write('<?xml version="1.0" encoding="UTF-8" standalone="yes"?>')
    ..write(
      '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">',
    )
    ..write('<sheetData>');

  for (var r = 0; r < rows.length; r++) {
    final rowNumber = r + 1;
    final row = rows[r];
    sheet.write('<row r="$rowNumber">');
    for (var c = 0; c < row.length; c++) {
      final ref = '${_columnName(c)}$rowNumber';
      final value = _escapeXmlText(_stripInvalidXmlChars(row[c]));
      sheet.write('<c r="$ref" t="inlineStr"><is><t');
      if (value.startsWith(' ') ||
          value.endsWith(' ') ||
          value.contains('\n')) {
        sheet.write(' xml:space="preserve"');
      }
      sheet.write('>$value</t></is></c>');
    }
    sheet.write('</row>');
  }

  sheet.write('</sheetData></worksheet>');
  addXml('xl/worksheets/sheet1.xml', sheet.toString());

  final encoded = ZipEncoder().encode(archive);
  return Uint8List.fromList(encoded);
}

GlossaryParseResult parseGlossaryXlsx(
  Uint8List bytes, {
  required GlossaryScope defaultScope,
  bool defaultCaseSensitive = true,
}) {
  try {
    final archive = ZipDecoder().decodeBytes(bytes);
    final byPath = <String, ArchiveFile>{
      for (final file in archive.files)
        if (file.isFile) _normPath(file.name): file,
    };

    final sharedStrings = <String>[];
    final sharedFile = byPath['xl/sharedstrings.xml'];
    if (sharedFile != null) {
      final doc = XmlDocument.parse(
        utf8.decode(sharedFile.content, allowMalformed: true),
      );
      for (final si in doc.findAllElements('si')) {
        final buf = StringBuffer();
        for (final t in si.findAllElements('t')) {
          buf.write(t.innerText);
        }
        sharedStrings.add(buf.toString());
      }
    }

    final sheetPath = _resolveFirstSheetPath(byPath);
    final sheetFile = byPath[sheetPath];
    if (sheetFile == null) {
      return const GlossaryParseResult(
        entries: <GlossaryImportEntry>[],
        skippedLines: 0,
        warnings: <String>['XLSX 中未找到工作表内容'],
        detectedFormat: 'xlsx',
      );
    }

    final sheetDoc = XmlDocument.parse(
      utf8.decode(sheetFile.content, allowMalformed: true),
    );
    final tableRows = <List<String>>[];

    for (final rowEl in sheetDoc.findAllElements('row')) {
      final cellsByIndex = <int, String>{};
      var fallbackCol = 0;
      var maxCol = -1;
      for (final cellEl in rowEl.children.whereType<XmlElement>()) {
        if (cellEl.name.local != 'c') continue;
        final ref = cellEl.getAttribute('r');
        final colIndex =
            ref == null ? fallbackCol : (_parseColumnIndex(ref) ?? fallbackCol);
        if (colIndex < 0 || colIndex >= _maxXlsxColumns) continue;
        fallbackCol = colIndex + 1;
        if (colIndex > maxCol) maxCol = colIndex;
        cellsByIndex[colIndex] = _extractCellText(cellEl, sharedStrings);
      }
      if (maxCol < 0) continue;
      final denseRow = List<String>.generate(
        maxCol + 1,
        (i) => cellsByIndex[i] ?? '',
        growable: false,
      );
      tableRows.add(denseRow);
    }

    return parseGlossaryTabularRows(
      tableRows,
      defaultScope: defaultScope,
      defaultCaseSensitive: defaultCaseSensitive,
      detectedFormat: 'xlsx',
    );
  } catch (error) {
    return GlossaryParseResult(
      entries: const <GlossaryImportEntry>[],
      skippedLines: 1,
      warnings: <String>['XLSX 解析失败：$error'],
      detectedFormat: 'xlsx',
    );
  }
}

String _resolveFirstSheetPath(Map<String, ArchiveFile> byPath) {
  final workbookFile = byPath['xl/workbook.xml'];
  final relsFile = byPath['xl/_rels/workbook.xml.rels'];
  if (workbookFile != null && relsFile != null) {
    try {
      final workbook = XmlDocument.parse(
        utf8.decode(workbookFile.content, allowMalformed: true),
      );
      final rels = XmlDocument.parse(
        utf8.decode(relsFile.content, allowMalformed: true),
      );
      final firstSheet = workbook.findAllElements('sheet').firstOrNull;
      final rId = firstSheet?.getAttribute('r:id') ??
          firstSheet?.attributes
              .where((a) => a.name.local == 'id')
              .map((a) => a.value)
              .firstOrNull;
      if (rId != null) {
        for (final rel in rels.findAllElements('Relationship')) {
          if (rel.getAttribute('Id') == rId) {
            final target = (rel.getAttribute('Target') ?? '').trim();
            if (target.isNotEmpty) {
              var cleaned = target.replaceAll('\\', '/');
              if (cleaned.startsWith('/')) cleaned = cleaned.substring(1);
              if (!cleaned.startsWith('xl/')) cleaned = 'xl/$cleaned';
              final norm = _normPath(cleaned);
              if (byPath.containsKey(norm)) return norm;
            }
          }
        }
      }
    } catch (_) {}
  }
  for (final key in byPath.keys) {
    if (key.startsWith('xl/worksheets/') && key.endsWith('.xml')) {
      return key;
    }
  }
  return 'xl/worksheets/sheet1.xml';
}

String _extractCellText(XmlElement cellEl, List<String> sharedStrings) {
  final type = cellEl.getAttribute('t') ?? '';
  if (type == 'inlineStr') {
    final isEl = cellEl.findElements('is').firstOrNull;
    if (isEl == null) return '';
    return isEl.findAllElements('t').map((e) => e.innerText).join();
  }
  final vText = cellEl.findElements('v').firstOrNull?.innerText ?? '';
  if (type == 's') {
    final idx = int.tryParse(vText.trim());
    if (idx != null && idx >= 0 && idx < sharedStrings.length) {
      return sharedStrings[idx];
    }
    return '';
  }
  if (type == 'b') {
    return vText.trim() == '1' ? 'true' : 'false';
  }
  return vText;
}

String _normPath(String p) => p.replaceAll('\\', '/').toLowerCase();

String _columnName(int zeroBasedIndex) {
  var n = zeroBasedIndex + 1;
  final chars = <String>[];
  while (n > 0) {
    final rem = (n - 1) % 26;
    chars.add(String.fromCharCode(65 + rem));
    n = (n - 1) ~/ 26;
  }
  return chars.reversed.join();
}

int? _parseColumnIndex(String ref) {
  var result = 0;
  var hasLetter = false;
  for (var i = 0; i < ref.length; i++) {
    final code = ref.codeUnitAt(i);
    final upper = code >= 97 && code <= 122 ? code - 32 : code;
    if (upper >= 65 && upper <= 90) {
      hasLetter = true;
      result = result * 26 + (upper - 64);
      if (result > _maxXlsxColumns) return _maxXlsxColumns;
    } else {
      break;
    }
  }
  return hasLetter ? result - 1 : null;
}

String _stripInvalidXmlChars(String input) {
  final buf = StringBuffer();
  for (final code in input.runes) {
    if (code == 0x9 ||
        code == 0xA ||
        code == 0xD ||
        (code >= 0x20 && code <= 0xD7FF) ||
        (code >= 0xE000 && code <= 0xFFFD) ||
        (code >= 0x10000 && code <= 0x10FFFF)) {
      buf.writeCharCode(code);
    }
  }
  return buf.toString();
}

String _escapeXmlText(String input) => input
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;');
