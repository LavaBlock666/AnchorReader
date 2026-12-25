import 'dart:convert';

import '../../../data/services/epub/epub_parser_service.dart';
import 'epub_document.dart';

/// 书内非破坏性段落修订层（仅记录改动过的章节块列表，可随时一键恢复原书）。
class BookEditOverlay {
  const BookEditOverlay({
    required this.bookId,
    required this.updatedAt,
    required this.chapterBlocks,
  });

  final String bookId;
  final DateTime updatedAt;
  final Map<int, List<EpubBlock>> chapterBlocks;

  bool get isEmpty => chapterBlocks.isEmpty;

  EpubDocument applyToDocument(EpubDocument doc) {
    if (chapterBlocks.isEmpty || doc.chapters.isEmpty) return doc;
    var changed = false;
    final nextChapters = List<EpubChapter>.of(doc.chapters);
    for (final entry in chapterBlocks.entries) {
      final chIdx = entry.key;
      if (chIdx < 0 || chIdx >= nextChapters.length) continue;
      final orig = nextChapters[chIdx];
      nextChapters[chIdx] = EpubChapter(
        index: orig.index,
        href: orig.href,
        title: orig.title,
        blocks: List<EpubBlock>.unmodifiable(entry.value),
      );
      changed = true;
    }
    if (!changed) return doc;
    return EpubDocument(
      title: doc.title,
      author: doc.author,
      chapters: List<EpubChapter>.unmodifiable(nextChapters),
      toc: doc.toc,
      aliases: doc.aliases,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'version': 1,
        'bookId': bookId,
        'updatedAt': updatedAt.toIso8601String(),
        'chapters': <String, dynamic>{
          for (final entry in chapterBlocks.entries)
            '${entry.key}': [
              for (final block in entry.value) _encodeBlock(block),
            ],
        },
      };

  String encode() => jsonEncode(toJson());

  static BookEditOverlay? parse(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final json = jsonDecode(raw) as Map<String, dynamic>;
      final bookId = json['bookId'] as String?;
      if (bookId == null || bookId.isEmpty) return null;
      final updatedAt = DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now().toUtc();
      final chaptersJson = json['chapters'] as Map<String, dynamic>? ?? const {};
      final chapters = <int, List<EpubBlock>>{};
      for (final entry in chaptersJson.entries) {
        final idx = int.tryParse(entry.key);
        if (idx == null || entry.value is! List) continue;
        final list = <EpubBlock>[
          for (final item in (entry.value as List))
            if (item is Map<String, dynamic>) _decodeBlock(item),
        ];
        chapters[idx] = List<EpubBlock>.unmodifiable(list);
      }
      if (chapters.isEmpty) return null;
      return BookEditOverlay(
        bookId: bookId,
        updatedAt: updatedAt,
        chapterBlocks: Map<int, List<EpubBlock>>.unmodifiable(chapters),
      );
    } catch (_) {
      return null;
    }
  }

  static Map<String, dynamic> _encodeInline(EpubInline inline) =>
      <String, dynamic>{
        'text': inline.text,
        if (inline.href != null) 'href': inline.href,
        if (inline.bold) 'bold': true,
        if (inline.italic) 'italic': true,
        if (inline.underline) 'underline': true,
        if ((inline.fontScale - 1.0).abs() > 1e-6)
          'fontScale': inline.fontScale,
        if (inline.isFirstLetter) 'isFirstLetter': true,
        if (inline.firstLetterBold) 'firstLetterBold': true,
        if ((inline.firstLetterScale - 1.0).abs() > 1e-6)
          'firstLetterScale': inline.firstLetterScale,
      };

  static EpubInline _decodeInline(Map<String, dynamic> json) => EpubInline(
        text: json['text'] as String? ?? '',
        href: json['href'] as String?,
        bold: json['bold'] as bool? ?? false,
        italic: json['italic'] as bool? ?? false,
        underline: json['underline'] as bool? ?? false,
        fontScale: (json['fontScale'] as num?)?.toDouble() ?? 1.0,
        isFirstLetter: json['isFirstLetter'] as bool? ?? false,
        firstLetterBold: json['firstLetterBold'] as bool? ?? false,
        firstLetterScale:
            (json['firstLetterScale'] as num?)?.toDouble() ?? 1.0,
      );

  static Map<String, dynamic> _encodeBlock(EpubBlock block) =>
      <String, dynamic>{
        'type': block.type.name,
        if (block.text.isNotEmpty) 'text': block.text,
        if (block.inlines.isNotEmpty)
          'inlines': [
            for (final i in block.inlines) _encodeInline(i),
          ],
        if (block.level != 0) 'level': block.level,
        if (block.anchor != null) 'anchor': block.anchor,
        if (block.anchors.isNotEmpty) 'anchors': block.anchors,
        if (block.imageHref != null) 'imageHref': block.imageHref,
        if (block.imageWidth != 0) 'imageWidth': block.imageWidth,
        if (block.imageHeight != 0) 'imageHeight': block.imageHeight,
        if (block.centered) 'centered': true,
        if (block.align != null) 'align': block.align,
        if (block.indentEm != 0) 'indentEm': block.indentEm,
        if (block.hasExplicitIndent) 'hasExplicitIndent': true,
        if (block.marginTopEm != 0) 'marginTopEm': block.marginTopEm,
        if ((block.fontScale - 1.0).abs() > 1e-6) 'fontScale': block.fontScale,
        if (block.cells.isNotEmpty)
          'cells': [
            for (final cell in block.cells)
              [for (final r in cell) _encodeInline(r)],
          ],
        if (block.lineHeight != null) 'lineHeight': block.lineHeight,
        if (block.fontFamily != null) 'fontFamily': block.fontFamily,
        if (block.colorValue != null) 'colorValue': block.colorValue,
      };

  static EpubBlock _decodeBlock(Map<String, dynamic> json) {
    final typeName = json['type'] as String? ?? 'paragraph';
    final type = EpubBlockType.values.firstWhere(
      (v) => v.name == typeName,
      orElse: () => EpubBlockType.paragraph,
    );
    final preserveWs = type == EpubBlockType.pre;
    final rawInlines = <EpubInline>[
      for (final raw in (json['inlines'] as List? ?? const []))
        if (raw is Map<String, dynamic>) _decodeInline(raw),
    ];
    final inlines = normalizeAndCoalesceEpubInlines(
      rawInlines,
      preserveWhitespace: preserveWs,
    );
    final anchors = <String>[
      for (final a in (json['anchors'] as List? ?? const []))
        if (a is String && a.isNotEmpty) a,
    ];
    final cells = <List<EpubInline>>[
      for (final rawCell in (json['cells'] as List? ?? const []))
        if (rawCell is List)
          normalizeAndCoalesceEpubInlines(
            [
              for (final rawRun in rawCell)
                if (rawRun is Map<String, dynamic>) _decodeInline(rawRun),
            ],
            preserveWhitespace: false,
          ),
    ];
    final text = inlines.isNotEmpty
        ? inlines.map((r) => r.text).join()
        : sanitizeEpubText(
            json['text'] as String? ?? '',
            preserveWhitespace: preserveWs,
          ).trim();
    return EpubBlock(
      type: type,
      text: text,
      inlines: List<EpubInline>.unmodifiable(inlines),
      level: (json['level'] as num?)?.toInt() ?? 0,
      anchor: json['anchor'] as String?,
      anchors: List<String>.unmodifiable(anchors),
      imageHref: json['imageHref'] as String?,
      imageWidth: (json['imageWidth'] as num?)?.toInt() ?? 0,
      imageHeight: (json['imageHeight'] as num?)?.toInt() ?? 0,
      centered: json['centered'] as bool? ?? false,
      align: json['align'] as String?,
      indentEm: (json['indentEm'] as num?)?.toDouble() ?? 0.0,
      hasExplicitIndent: json['hasExplicitIndent'] as bool? ?? false,
      marginTopEm: (json['marginTopEm'] as num?)?.toDouble() ?? 0.0,
      fontScale: (json['fontScale'] as num?)?.toDouble() ?? 1.0,
      cells: List<List<EpubInline>>.unmodifiable(cells),
      lineHeight: (json['lineHeight'] as num?)?.toDouble(),
      fontFamily: json['fontFamily'] as String?,
      colorValue: (json['colorValue'] as num?)?.toInt(),
    );
  }
}
