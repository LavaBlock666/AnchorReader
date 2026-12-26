import 'package:material_ui/material_ui.dart';

/// 5 种适配浅/深主题的正文持续高亮荧光色。
enum HighlightColor {
  amber('amber', '琥珀黄', 0xFFF7D154, 0xFF8C6B1F),
  mint('mint', '薄荷绿', 0xFF8BE0A4, 0xFF286E43),
  sky('sky', '天蓝', 0xFF89C4F4, 0xFF2A5C8A),
  rose('rose', '浅粉', 0xFFF5A3B7, 0xFF8A374C),
  lavender('lavender', '淡紫', 0xFFC8A8F0, 0xFF5A3D82);

  const HighlightColor(
    this.id,
    this.label,
    this.lightArgb,
    this.darkArgb,
  );

  final String id;
  final String label;
  final int lightArgb;
  final int darkArgb;

  static HighlightColor fromId(String? id) {
    for (final value in HighlightColor.values) {
      if (value.id == id) return value;
    }
    return HighlightColor.amber;
  }

  Color fillColor(bool isDark) =>
      Color(isDark ? darkArgb : lightArgb).withValues(
        alpha: isDark ? 0.34 : 0.38,
      );

  Color get swatchColor => Color(lightArgb);
}

/// 持久化正文高亮与关联笔记模型。
@immutable
class TextHighlight {
  static const int unlocatedChapter = -1;
  static const int unlocatedBlock = -1;

  const TextHighlight({
    required this.id,
    required this.bookId,
    required this.chapter,
    required this.startBlock,
    required this.startOffset,
    required this.endBlock,
    required this.endOffset,
    required this.selectedText,
    required this.note,
    required this.color,
    this.chapterTitle = '',
    this.noteId,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String bookId;
  final int chapter;
  final int startBlock;
  final int startOffset;
  final int endBlock;
  final int endOffset;
  final String selectedText;
  final String note;
  final HighlightColor color;
  final String chapterTitle;
  final String? noteId;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// True when an imported note could not be matched to any location inside the
  /// current book and is preserved for manual lookup.
  bool get isUnlocated => chapter < 0 || startBlock < 0;
}

/// 书签数据模型。
@immutable
class ReaderBookmark {
  const ReaderBookmark({
    required this.id,
    required this.bookId,
    required this.chapter,
    required this.block,
    required this.offset,
    required this.chapterTitle,
    required this.excerpt,
    required this.progress,
    required this.createdAt,
  });

  final String id;
  final String bookId;
  final int chapter;
  final int block;
  final int offset;
  final String chapterTitle;
  final String excerpt;
  final double progress;
  final DateTime createdAt;
}
