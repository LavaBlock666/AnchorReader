/// Lightweight, renderer-agnostic EPUB content model.
///
/// The custom reader renders these paragraphs directly in Flutter, so the
/// locator is chapter/paragraph based instead of a DOM CFI.
class EpubChapter {
  const EpubChapter({
    required this.index,
    required this.href,
    required this.title,
    required this.paragraphs,
  });

  final int index;
  final String href;
  final String title;
  final List<String> paragraphs;
}

class EpubDocument {
  const EpubDocument({
    required this.title,
    required this.author,
    required this.chapters,
  });

  final String title;
  final String author;
  final List<EpubChapter> chapters;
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
