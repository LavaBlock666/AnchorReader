import 'dart:convert';

import '../../glossary/glossary_term.dart';
import '../../glossary/term_matcher.dart';
import '../../translation/sentence_splitter.dart';
import '../epub/epub_document.dart';
import '../translation/auto_translate_scope.dart';
import 'annotation_remap.dart';
import 'reader_annotations.dart';

/// Supported output formats for exporting a book's reading notes.
enum ReadingNotesExportFormat {
  json('json', 'application/json', '调试 JSON'),
  markdown('md', 'text/markdown', 'Markdown');

  const ReadingNotesExportFormat(this.extension, this.mimeType, this.label);

  final String extension;
  final String mimeType;
  final String label;
}

/// Export snapshot for a single highlight / reading note, optionally enriched
/// with neighboring source blocks, cached translation, and sentence slices for
/// offline translation & splitting debugging.
class ReadingNoteExportItem {
  const ReadingNoteExportItem({
    required this.id,
    required this.chapter,
    required this.chapterTitle,
    required this.startBlock,
    required this.startOffset,
    required this.endBlock,
    required this.endOffset,
    required this.colorId,
    required this.colorLabel,
    required this.selectedText,
    required this.note,
    required this.createdAt,
    required this.updatedAt,
    required this.blockText,
    required this.prevBlockText,
    required this.nextBlockText,
    required this.cachedTranslation,
    required this.sentenceSlices,
  });

  final String id;
  final int chapter;
  final String chapterTitle;
  final int startBlock;
  final int startOffset;
  final int endBlock;
  final int endOffset;
  final String colorId;
  final String colorLabel;
  final String selectedText;
  final String note;
  final DateTime createdAt;
  final DateTime updatedAt;
  final String blockText;
  final String prevBlockText;
  final String nextBlockText;
  final String cachedTranslation;
  final List<String> sentenceSlices;

  Map<String, Object?> toJson({required bool includeDebugContext}) =>
      <String, Object?>{
        'id': id,
        'chapter': chapter,
        'chapterTitle': chapterTitle,
        'startBlock': startBlock,
        'startOffset': startOffset,
        'endBlock': endBlock,
        'endOffset': endOffset,
        'colorId': colorId,
        'colorLabel': colorLabel,
        'selectedText': selectedText,
        'note': note,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        if (includeDebugContext) ...<String, Object?>{
          'blockText': blockText,
          'prevBlockText': prevBlockText,
          'nextBlockText': nextBlockText,
          'cachedTranslation': cachedTranslation,
          'sentenceSlices': sentenceSlices,
        },
      };
}

/// Pure helper that enriches a book's reading notes with surrounding context
/// and encodes them as pretty-printed debug JSON or readable Markdown.
class ReadingNotesExporter {
  const ReadingNotesExporter._();

  static const int schemaVersion = 1;

  static List<ReadingNoteExportItem> buildItems({
    required EpubDocument doc,
    required List<TextHighlight> highlights,
    Map<String, String> translationsByBlockKey = const <String, String>{},
    SentenceMergeMode mergeMode = SentenceMergeMode.balanced,
    List<GlossaryTerm> glossaryTerms = const <GlossaryTerm>[],
    bool sentenceSplitEnabled = true,
  }) {
    final items = <ReadingNoteExportItem>[];
    for (final h in highlights) {
      final resolved = resolveHighlightRange(doc, h);
      final chapter = resolved?.chapter ?? h.chapter;
      final startBlock = resolved?.startBlock ?? h.startBlock;
      final startOffset = resolved?.startOffset ?? h.startOffset;
      final endBlock = resolved?.endBlock ?? h.endBlock;
      final endOffset = resolved?.endOffset ?? h.endOffset;
      final chapterTitle = resolveLogicalChapterTitleForLocation(
        doc,
        chapter,
        startBlock,
        fallbackTitle: h.chapterTitle,
      );

      var blockText = '';
      var prevBlockText = '';
      var nextBlockText = '';
      var cachedTranslation = '';
      var sentenceSlices = const <String>[];

      if (chapter >= 0 && chapter < doc.chapters.length) {
        final blocks = doc.chapters[chapter].blocks;
        if (blocks.isNotEmpty) {
          final safeStart = startBlock.clamp(0, blocks.length - 1);
          final safeEnd = endBlock.clamp(safeStart, blocks.length - 1);

          final blockParts = <String>[];
          final translationParts = <String>[];
          for (var b = safeStart; b <= safeEnd; b++) {
            final t = blocks[b].text.trim();
            if (t.isNotEmpty) blockParts.add(t);
            final tr = translationsByBlockKey['canvas:$chapter:$b']?.trim();
            if (tr != null && tr.isNotEmpty) translationParts.add(tr);
          }
          blockText = blockParts.join('\n');
          cachedTranslation = translationParts.join('\n');

          for (var b = safeStart - 1; b >= 0; b--) {
            final candidate = blocks[b];
            if (!isAutoTranslatableBlock(candidate)) continue;
            final t = candidate.text.trim();
            if (t.isNotEmpty) {
              prevBlockText = t;
              break;
            }
          }

          for (var b = safeEnd + 1; b < blocks.length; b++) {
            final candidate = blocks[b];
            if (!isAutoTranslatableBlock(candidate)) continue;
            final t = candidate.text.trim();
            if (t.isNotEmpty) {
              nextBlockText = t;
              break;
            }
          }

          if (blockText.isNotEmpty) {
            if (sentenceSplitEnabled) {
              final fixedSpans = fixedTermSpansForText(
                blockText,
                glossaryTerms,
              );
              final slices = SentenceSplitter.split(
                blockText,
                mergeMode: mergeMode,
                fixedTermSpans: fixedSpans,
              );
              sentenceSlices = slices.isEmpty
                  ? <String>[blockText]
                  : slices.map((s) => s.text).toList(growable: false);
            } else {
              sentenceSlices = <String>[blockText];
            }
          }
        }
      }

      items.add(
        ReadingNoteExportItem(
          id: h.id,
          chapter: chapter,
          chapterTitle: chapterTitle,
          startBlock: startBlock,
          startOffset: startOffset,
          endBlock: endBlock,
          endOffset: endOffset,
          colorId: h.color.id,
          colorLabel: h.color.label,
          selectedText: h.selectedText,
          note: h.note,
          createdAt: h.createdAt,
          updatedAt: h.updatedAt,
          blockText: blockText,
          prevBlockText: prevBlockText,
          nextBlockText: nextBlockText,
          cachedTranslation: cachedTranslation,
          sentenceSlices: sentenceSlices,
        ),
      );
    }
    return items;
  }

  static String encodeJson({
    required String bookTitle,
    required String bookAuthor,
    required List<ReadingNoteExportItem> items,
    bool includeDebugContext = true,
    DateTime? exportedAt,
  }) {
    final ts = (exportedAt ?? DateTime.now()).toIso8601String();
    final payload = <String, Object?>{
      'schemaVersion': schemaVersion,
      'bookTitle': bookTitle,
      'bookAuthor': bookAuthor,
      'exportedAt': ts,
      'count': items.length,
      'items': [
        for (final item in items)
          item.toJson(includeDebugContext: includeDebugContext),
      ],
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  static String encodeMarkdown({
    required String bookTitle,
    required String bookAuthor,
    required List<ReadingNoteExportItem> items,
    bool includeDebugContext = true,
    DateTime? exportedAt,
  }) {
    final ts = _formatTimestamp(exportedAt ?? DateTime.now());
    final buf = StringBuffer()
      ..writeln('# ${bookTitle.trim().isEmpty ? '未命名书籍' : bookTitle.trim()} — 阅读笔记');
    if (bookAuthor.trim().isNotEmpty) {
      buf.writeln('- 作者：${bookAuthor.trim()}');
    }
    buf
      ..writeln('- 导出时间：$ts')
      ..writeln('- 条数：${items.length}')
      ..writeln();

    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      buf
        ..writeln(
          '## ${i + 1}. ${item.chapterTitle}（`ch${item.chapter}:blk${item.startBlock}:${item.startOffset}`）',
        )
        ..writeln('- 颜色：${item.colorLabel} · 更新：${_formatTimestamp(item.updatedAt)}')
        ..writeln();

      final quoteLines = item.selectedText.split('\n');
      for (final line in quoteLines) {
        buf.writeln('> $line');
      }
      buf.writeln();

      if (item.note.trim().isNotEmpty) {
        buf
          ..writeln('**笔记**：${item.note.trim()}')
          ..writeln();
      }

      if (includeDebugContext) {
        buf
          ..writeln('### 调试上下文')
          ..writeln(
            '- **前一段**：${item.prevBlockText.isEmpty ? '无前文 / 章首' : item.prevBlockText}',
          )
          ..writeln(
            '- **所在完整段**：${item.blockText.isEmpty ? '（空）' : item.blockText}',
          )
          ..writeln(
            '- **后一段**：${item.nextBlockText.isEmpty ? '无后文 / 章末' : item.nextBlockText}',
          );
        if (item.cachedTranslation.isNotEmpty) {
          buf.writeln('- **当前译文**：${item.cachedTranslation}');
        }
        if (item.sentenceSlices.isNotEmpty) {
          buf.writeln('- **拆句切片（${item.sentenceSlices.length}）**：');
          for (var s = 0; s < item.sentenceSlices.length; s++) {
            buf.writeln('  ${s + 1}. ${item.sentenceSlices[s]}');
          }
        }
        buf.writeln();
      }
    }

    return buf.toString();
  }

  static String suggestedFileName({
    required String bookTitle,
    required ReadingNotesExportFormat format,
    DateTime? now,
  }) {
    final dt = now ?? DateTime.now();
    final datePart =
        '${dt.year.toString().padLeft(4, '0')}'
        '${dt.month.toString().padLeft(2, '0')}'
        '${dt.day.toString().padLeft(2, '0')}';
    var safeTitle = bookTitle
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (safeTitle.isEmpty) safeTitle = 'book';
    if (safeTitle.length > 48) {
      safeTitle = safeTitle.substring(0, 48).trim();
    }
    return '${safeTitle}_notes_$datePart.${format.extension}';
  }

  static String _formatTimestamp(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }
}
