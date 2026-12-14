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
