import 'dart:typed_data';

enum EpubBlockType { paragraph, heading, quote, listItem, pre, image, tableRow }

class EpubInline {
  const EpubInline({
    required this.text,
    this.href,
    this.bold = false,
    this.italic = false,
    this.underline = false,
    this.fontScale = 1,
    this.isFirstLetter = false,
    this.firstLetterBold = false,
    this.firstLetterScale = 1.0,
  });

  final String text;
  final String? href;
  final bool bold;
  final bool italic;
  final bool underline;
  final double fontScale;
  final bool isFirstLetter;
  final bool firstLetterBold;
  final double firstLetterScale;

  bool effectiveBold({required bool preserveFirstLetter}) =>
      bold || (preserveFirstLetter && firstLetterBold);

  double effectiveFontScale({required bool preserveFirstLetter}) =>
      (fontScale * (preserveFirstLetter ? firstLetterScale : 1.0))
          .clamp(0.5, 2.5);

  Map<String, Object?> toJson() => <String, Object?>{
        't': text,
        if (href != null) 'h': href,
        if (bold) 'b': true,
        if (italic) 'i': true,
        if (underline) 'u': true,
        if (fontScale != 1) 's': fontScale,
        if (isFirstLetter) 'fl': true,
        if (firstLetterBold) 'flb': true,
        if (firstLetterScale != 1.0) 'fls': firstLetterScale,
      };

  factory EpubInline.fromJson(Map<String, dynamic> json) => EpubInline(
        text: json['t'] as String? ?? '',
        href: json['h'] as String?,
        bold: json['b'] == true,
        italic: json['i'] == true,
        underline: json['u'] == true,
        fontScale: (json['s'] as num?)?.toDouble() ?? 1,
        isFirstLetter: json['fl'] == true,
        firstLetterBold: json['flb'] == true,
        firstLetterScale: (json['fls'] as num?)?.toDouble() ?? 1.0,
      );
}

class EpubBlock {
  const EpubBlock({
    required this.type,
    this.text = '',
    this.inlines = const [],
    this.level = 0,
    this.anchor,
    this.anchors = const [],
    this.image,
    this.imageHref,
    this.imageWidth = 0,
    this.imageHeight = 0,
    this.centered = false,
    this.align,
    this.indentEm = 0,
    this.hasExplicitIndent = false,
    this.marginTopEm = 0,
    this.fontScale = 1,
    this.cells = const [],
    this.lineHeight,
    this.fontFamily,
    this.colorValue,
  });

  final EpubBlockType type;
  final String text;
  final List<EpubInline> inlines;
  final int level;
  final String? anchor;
  final List<String> anchors;
  final Uint8List? image;

  bool hasAnchor(String id) => anchor == id || anchors.contains(id);
  /// ZIP 内路径；图片按需从 EPUB 读取，避免整本图片常驻内存。
  final String? imageHref;
  final int imageWidth;
  final int imageHeight;
  final bool centered;
  final String? align;
  final double indentEm;
  final bool hasExplicitIndent;
  final double marginTopEm;
  final double fontScale;
  final List<List<EpubInline>> cells;
  final double? lineHeight;
  final String? fontFamily;
  final int? colorValue;

  Map<String, Object?> toJson() => <String, Object?>{
        'tp': type.index,
        if (text.isNotEmpty) 'tx': text,
        if (inlines.isNotEmpty)
          'in': [for (final i in inlines) i.toJson()],
        if (level != 0) 'lv': level,
        if (anchor != null) 'a': anchor,
        if (anchors.isNotEmpty) 'as': anchors,
        if (imageHref != null) 'ih': imageHref,
        if (imageWidth != 0) 'iw': imageWidth,
        if (imageHeight != 0) 'ig': imageHeight,
        if (centered) 'c': true,
        if (align != null) 'al': align,
        if (indentEm != 0) 'id': indentEm,
        if (hasExplicitIndent) 'ei': true,
        if (marginTopEm != 0) 'mt': marginTopEm,
        if (fontScale != 1) 'fs': fontScale,
        if (cells.isNotEmpty)
          'cl': [
            for (final cell in cells) [for (final i in cell) i.toJson()],
          ],
        if (lineHeight != null) 'lh': lineHeight,
        if (fontFamily != null) 'ff': fontFamily,
        if (colorValue != null) 'cv': colorValue,
      };

  factory EpubBlock.fromJson(Map<String, dynamic> json) {
    final typeIdx = (json['tp'] as num?)?.toInt() ?? 0;
    final type = (typeIdx >= 0 && typeIdx < EpubBlockType.values.length)
        ? EpubBlockType.values[typeIdx]
        : EpubBlockType.paragraph;
    final rawInlines = json['in'] as List?;
    final rawAnchors = json['as'] as List?;
    final rawCells = json['cl'] as List?;
    return EpubBlock(
      type: type,
      text: json['tx'] as String? ?? '',
      inlines: rawInlines == null
          ? const []
          : [
              for (final item in rawInlines)
                EpubInline.fromJson(Map<String, dynamic>.from(item as Map)),
            ],
      level: (json['lv'] as num?)?.toInt() ?? 0,
      anchor: json['a'] as String?,
      anchors: rawAnchors == null
          ? const []
          : [for (final a in rawAnchors) a as String],
      imageHref: json['ih'] as String?,
      imageWidth: (json['iw'] as num?)?.toInt() ?? 0,
      imageHeight: (json['ig'] as num?)?.toInt() ?? 0,
      centered: json['c'] == true,
      align: json['al'] as String?,
      indentEm: (json['id'] as num?)?.toDouble() ?? 0,
      hasExplicitIndent: json['ei'] == true,
      marginTopEm: (json['mt'] as num?)?.toDouble() ?? 0,
      fontScale: (json['fs'] as num?)?.toDouble() ?? 1,
      cells: rawCells == null
          ? const []
          : [
              for (final row in rawCells)
                [
                  for (final item in (row as List))
                    EpubInline.fromJson(Map<String, dynamic>.from(item as Map)),
                ],
            ],
      lineHeight: (json['lh'] as num?)?.toDouble(),
      fontFamily: json['ff'] as String?,
      colorValue: (json['cv'] as num?)?.toInt(),
    );
  }
}

class EpubChapter {
  const EpubChapter({
    required this.index,
    required this.href,
    required this.title,
    required this.blocks,
  });

  final int index;
  final String href;
  final String title;
  final List<EpubBlock> blocks;

  List<String> get paragraphs => [
        for (final block in blocks)
          if (block.type != EpubBlockType.image) block.text,
      ];

  Map<String, Object?> toJson() => <String, Object?>{
        'i': index,
        'h': href,
        't': title,
        'b': [for (final b in blocks) b.toJson()],
      };

  factory EpubChapter.fromJson(Map<String, dynamic> json) {
    final rawBlocks = json['b'] as List? ?? const [];
    return EpubChapter(
      index: (json['i'] as num?)?.toInt() ?? 0,
      href: json['h'] as String? ?? '',
      title: json['t'] as String? ?? '',
      blocks: [
        for (final b in rawBlocks)
          EpubBlock.fromJson(Map<String, dynamic>.from(b as Map)),
      ],
    );
  }
}

class EpubTocEntry {
  const EpubTocEntry({
    required this.title,
    required this.chapter,
    this.anchor,
    this.depth = 0,
  });

  final String title;
  final int chapter;
  final String? anchor;
  final int depth;

  Map<String, Object?> toJson() => <String, Object?>{
        't': title,
        'c': chapter,
        if (anchor != null) 'a': anchor,
        if (depth != 0) 'd': depth,
      };

  factory EpubTocEntry.fromJson(Map<String, dynamic> json) => EpubTocEntry(
        title: json['t'] as String? ?? '',
        chapter: (json['c'] as num?)?.toInt() ?? 0,
        anchor: json['a'] as String?,
        depth: (json['d'] as num?)?.toInt() ?? 0,
      );
}

class EpubDocument {
  const EpubDocument({
    required this.title,
    required this.author,
    required this.chapters,
    required this.toc,
    this.aliases = const {},
  });

  final String title;
  final String author;
  final List<EpubChapter> chapters;
  final List<EpubTocEntry> toc;

  /// Chapter file paths that were merged into another chapter's file.
  final Map<String, int> aliases;

  Map<String, Object?> toJson() => <String, Object?>{
        't': title,
        'a': author,
        'c': [for (final ch in chapters) ch.toJson()],
        'toc': [for (final entry in toc) entry.toJson()],
        if (aliases.isNotEmpty) 'al': aliases,
      };

  factory EpubDocument.fromJson(Map<String, dynamic> json) {
    final rawChapters = json['c'] as List? ?? const [];
    final rawToc = json['toc'] as List? ?? const [];
    final rawAliases = json['al'] as Map?;
    return EpubDocument(
      title: json['t'] as String? ?? '',
      author: json['a'] as String? ?? '',
      chapters: [
        for (final ch in rawChapters)
          EpubChapter.fromJson(Map<String, dynamic>.from(ch as Map)),
      ],
      toc: [
        for (final entry in rawToc)
          EpubTocEntry.fromJson(Map<String, dynamic>.from(entry as Map)),
      ],
      aliases: rawAliases == null
          ? const {}
          : {
              for (final e in rawAliases.entries)
                e.key.toString(): (e.value as num).toInt(),
            },
    );
  }
}

class EpubLocator {
  const EpubLocator({required this.chapter, required this.paragraph});

  final int chapter;
  final int paragraph;

  String encode() => 'canvas:$chapter:$paragraph';

  static EpubLocator? parse(String? raw) {
    if (raw == null || !raw.startsWith('canvas:')) return null;
    final parts = raw.split(':');
    if (parts.length != 3) return null;
    final chapter = int.tryParse(parts[1]);
    final paragraph = int.tryParse(parts[2]);
    if (chapter == null || paragraph == null) return null;
    return EpubLocator(chapter: chapter, paragraph: paragraph);
  }

  @override
  String toString() => encode();
}
