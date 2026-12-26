/// Pure-Dart plain-text codec for exporting and importing book reading notes.
///
/// Export format (4 lines per record, separated by a blank line):
/// ```text
/// 2026-12-25 18:30:15
/// 琥珀黄
/// 原文：“<selectedText>”
/// 笔记：“<note>”
/// ```
/// Empty notes emit `笔记：“”`. Decoding tolerates date-only timestamps,
/// missing colors, missing/arbitrary prefixes before quotes, inner curly or
/// straight quotes, multi-line quoted text (including internal blank lines and
/// multi-paragraph dialogue), and 1-quote pure-highlight records.
class ReadingNotePlainRecord {
  const ReadingNotePlainRecord({
    this.timestamp,
    this.colorId,
    required this.selectedText,
    this.note = '',
  });

  final DateTime? timestamp;

  /// Canonical highlight color id (`amber`, `mint`, `sky`, `rose`, `lavender`),
  /// or `null` when omitted/unrecognized so callers fall back to default color.
  final String? colorId;
  final String selectedText;
  final String note;
}

/// Normalizes text for deduplication and fuzzy full-book fallback matching:
/// folds curly quotes/dashes to ASCII equivalents, collapses whitespace, trims,
/// and lowercases.
String normalizeNoteMatchText(String raw) {
  if (raw.isEmpty) return '';
  final buf = StringBuffer();
  var prevWs = true;
  for (final rune in raw.runes) {
    final mapped = switch (rune) {
      0x2018 || 0x2019 => 0x27, // ‘ ’ -> '
      0x201C || 0x201D => 0x22, // “ ” -> "
      0x2013 || 0x2014 => 0x2D, // – — -> -
      0xA0 => 0x20, // NBSP -> space
      _ => rune,
    };
    final isWs =
        mapped == 0x20 || mapped == 0x09 || mapped == 0x0A || mapped == 0x0D;
    if (isWs) {
      if (!prevWs) {
        buf.writeCharCode(0x20);
        prevWs = true;
      }
    } else {
      buf.writeCharCode(mapped);
      prevWs = false;
    }
  }
  return buf.toString().trim().toLowerCase();
}

class ReadingNotesCodec {
  const ReadingNotesCodec._();

  static const Map<String, String> colorLabelsById = <String, String>{
    'amber': '琥珀黄',
    'mint': '薄荷绿',
    'sky': '天蓝',
    'rose': '浅粉',
    'lavender': '淡紫',
  };

  static final RegExp _dateTimeLineRe = RegExp(
    r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})(?:[ T](\d{1,2}):(\d{2})(?::(\d{2}))?)?$',
  );

  static final RegExp _noteLabelWithQuoteRe = RegExp(
    r'^\s*(?:笔记|note|批注)\s*[:：]?\s*[“"]',
    caseSensitive: false,
  );

  /// Normalizes a Chinese label or English color id to a canonical color id,
  /// returning `null` if [raw] is empty or unrecognized.
  static String? normalizeColorId(String? raw) {
    final clean = (raw ?? '').trim();
    if (clean.isEmpty) return null;
    final lower = clean.toLowerCase();
    for (final entry in colorLabelsById.entries) {
      if (lower == entry.key || clean == entry.value) {
        return entry.key;
      }
    }
    return null;
  }

  static String colorLabelForId(String? colorId) =>
      colorLabelsById[normalizeColorId(colorId) ?? 'amber'] ?? '琥珀黄';

  static DateTime? _tryParseTimestamp(String line) {
    final match = _dateTimeLineRe.firstMatch(line.trim());
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    final day = int.tryParse(match.group(3)!);
    final hour = int.tryParse(match.group(4) ?? '0');
    final minute = int.tryParse(match.group(5) ?? '0');
    final second = int.tryParse(match.group(6) ?? '0');
    if (year == null ||
        month == null ||
        day == null ||
        hour == null ||
        minute == null ||
        second == null) {
      return null;
    }
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    if (hour < 0 ||
        hour > 23 ||
        minute < 0 ||
        minute > 59 ||
        second < 0 ||
        second > 59) {
      return null;
    }
    return DateTime(year, month, day, hour, minute, second);
  }

  static String formatTimestamp(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ss = dt.second.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm:$ss';
  }

  /// Encodes [records] into the canonical 4-line plain-text format.
  /// Empty notes always emit `笔记：“”`.
  static String encode(List<ReadingNotePlainRecord> records) {
    final blocks = <String>[];
    for (final rec in records) {
      final ts = formatTimestamp(rec.timestamp ?? DateTime.now());
      final colorLabel = colorLabelForId(rec.colorId);
      final selected = rec.selectedText.trim();
      final note = rec.note.trim();
      blocks.add(
        '$ts\n'
        '$colorLabel\n'
        '原文：“$selected”\n'
        '笔记：“$note”',
      );
    }
    return blocks.join('\n\n');
  }

  static ({int index, int openCode, int closeCode})? _findFirstOpeningQuote(
    String line,
  ) {
    for (var i = 0; i < line.length; i++) {
      final code = line.codeUnitAt(i);
      if (code == 0x201C) {
        return (index: i, openCode: 0x201C, closeCode: 0x201D);
      }
      if (code == 0x22) {
        return (index: i, openCode: 0x22, closeCode: 0x22);
      }
    }
    return null;
  }

  static int _updateCurlyDepth(String text, int startIdx, int endIdx, int depth) {
    var d = depth;
    for (var i = startIdx; i < endIdx; i++) {
      final code = text.codeUnitAt(i);
      if (code == 0x201C) {
        d++;
      } else if (code == 0x201D) {
        d--;
      }
    }
    return d;
  }

  static bool _isStructuralBoundaryNextLine(
    List<String> lines,
    int nextIdx, {
    required int existingQuoteCount,
    required bool allowAnyQuotedNext,
  }) {
    if (nextIdx >= lines.length) return true;
    final nextTrimmed = lines[nextIdx].trim();
    if (nextTrimmed.isEmpty) return true;
    if (_tryParseTimestamp(nextTrimmed) != null) return true;
    if (normalizeColorId(nextTrimmed) != null) return true;
    if (existingQuoteCount == 0 && _noteLabelWithQuoteRe.hasMatch(nextTrimmed)) {
      return true;
    }
    if (allowAnyQuotedNext && _findFirstOpeningQuote(lines[nextIdx]) != null) {
      return true;
    }
    return false;
  }

  static int _findTrailingCloseIndex(String line, int closeCode, int minIdx) {
    final trimmedRight = line.trimRight();
    if (trimmedRight.isEmpty || trimmedRight.length <= minIdx) return -1;
    final lastIdx = trimmedRight.length - 1;
    if (trimmedRight.codeUnitAt(lastIdx) != closeCode) return -1;
    if (closeCode == 0x22 && lastIdx > 0 && trimmedRight.codeUnitAt(lastIdx - 1) == 0x5C) {
      return -1;
    }
    return lastIdx;
  }

  /// Decodes plain-text reading notes into structured records.
  static List<ReadingNotePlainRecord> decode(String raw) {
    final normalized = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');

    final results = <ReadingNotePlainRecord>[];
    DateTime? curTimestamp;
    String? curColorId;
    final curQuotes = <String>[];

    var inQuote = false;
    var activeOpenCode = 0;
    var activeCloseCode = 0;
    var curlyDepth = 0;
    final quoteBuf = StringBuffer();

    void flushEntry() {
      if (curQuotes.isNotEmpty) {
        final selected = curQuotes.first.trim();
        final note = curQuotes.length >= 2 ? curQuotes[1].trim() : '';
        if (selected.isNotEmpty) {
          results.add(
            ReadingNotePlainRecord(
              timestamp: curTimestamp,
              colorId: curColorId,
              selectedText: selected,
              note: note,
            ),
          );
        }
      }
      curTimestamp = null;
      curColorId = null;
      curQuotes.clear();
    }

    for (var lineIdx = 0; lineIdx < lines.length; lineIdx++) {
      final line = lines[lineIdx];

      if (inQuote) {
        final closeIdx = _findTrailingCloseIndex(line, activeCloseCode, 0);
        if (activeOpenCode != activeCloseCode) {
          // Curly quotes (“...”): track nesting depth across lines and allow
          // unclosed multi-paragraph dialogue to close at a clear boundary.
          final nextDepth = _updateCurlyDepth(line, 0, line.length, curlyDepth);
          final nextIsBoundary = _isStructuralBoundaryNextLine(
            lines,
            lineIdx + 1,
            existingQuoteCount: curQuotes.length,
            allowAnyQuotedNext: false,
          );
          if (closeIdx >= 0 && (nextDepth <= 0 || nextIsBoundary)) {
            quoteBuf.write(line.substring(0, closeIdx));
            curQuotes.add(quoteBuf.toString());
            quoteBuf.clear();
            inQuote = false;
            curlyDepth = 0;
          } else {
            curlyDepth = nextDepth;
            quoteBuf.writeln(line);
          }
        } else {
          // Straight quotes ("..."): preserve internal blank lines and close
          // when a line ends with `"` followed by a structural boundary.
          final nextIsBoundary = _isStructuralBoundaryNextLine(
            lines,
            lineIdx + 1,
            existingQuoteCount: curQuotes.length,
            allowAnyQuotedNext: true,
          );
          if (closeIdx >= 0 && nextIsBoundary) {
            quoteBuf.write(line.substring(0, closeIdx));
            curQuotes.add(quoteBuf.toString());
            quoteBuf.clear();
            inQuote = false;
          } else {
            quoteBuf.writeln(line);
          }
        }
        continue;
      }

      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        if (curQuotes.isNotEmpty) {
          flushEntry();
        }
        continue;
      }

      final quoteStart = _findFirstOpeningQuote(line);
      if (quoteStart != null) {
        final closeIdx = _findTrailingCloseIndex(
          line,
          quoteStart.closeCode,
          quoteStart.index + 1,
        );
        if (quoteStart.openCode != quoteStart.closeCode) {
          final lineDepth = _updateCurlyDepth(
            line,
            quoteStart.index + 1,
            line.length,
            1,
          );
          final nextIsBoundary = _isStructuralBoundaryNextLine(
            lines,
            lineIdx + 1,
            existingQuoteCount: curQuotes.length,
            allowAnyQuotedNext: false,
          );
          if (closeIdx >= 0 && (lineDepth <= 0 || nextIsBoundary)) {
            curQuotes.add(line.substring(quoteStart.index + 1, closeIdx));
          } else {
            inQuote = true;
            activeOpenCode = quoteStart.openCode;
            activeCloseCode = quoteStart.closeCode;
            curlyDepth = lineDepth;
            quoteBuf
              ..clear()
              ..writeln(line.substring(quoteStart.index + 1));
          }
        } else {
          final isEmptyQuotes = closeIdx == quoteStart.index + 1;
          final nextIsBoundary = _isStructuralBoundaryNextLine(
            lines,
            lineIdx + 1,
            existingQuoteCount: curQuotes.length,
            allowAnyQuotedNext: true,
          );
          if (closeIdx >= 0 && (isEmptyQuotes || nextIsBoundary)) {
            curQuotes.add(line.substring(quoteStart.index + 1, closeIdx));
          } else {
            inQuote = true;
            activeOpenCode = quoteStart.openCode;
            activeCloseCode = quoteStart.closeCode;
            curlyDepth = 0;
            quoteBuf
              ..clear()
              ..writeln(line.substring(quoteStart.index + 1));
          }
        }
        continue;
      }

      final parsedTs = _tryParseTimestamp(trimmed);
      if (parsedTs != null) {
        if (curQuotes.isNotEmpty || curTimestamp != null || curColorId != null) {
          flushEntry();
        }
        curTimestamp = parsedTs;
        continue;
      }

      final parsedColor = normalizeColorId(trimmed);
      if (parsedColor != null && curColorId == null && curQuotes.isEmpty) {
        curColorId = parsedColor;
        continue;
      }
    }

    if (inQuote) {
      curQuotes.add(quoteBuf.toString().trimRight());
      quoteBuf.clear();
      inQuote = false;
    }
    flushEntry();

    return results;
  }
}
