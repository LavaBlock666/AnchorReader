/// Splits the text returned by epub.js into translation-sized blocks.
///
/// epub.js often joins a whole page into one string without blank lines, so a
/// blank-line split alone produces a single huge block. Fall back to sentence
/// grouping to keep requests small while preserving local context.
class PageTextSplitter {
  const PageTextSplitter();

  static const int maxBlockChars = 360;
  static const int sentencesPerBlock = 2;

  List<String> split(String raw) {
    final text = raw.replaceAll('\r\n', '\n').trim();
    if (text.isEmpty) return const <String>[];

    final paragraphs = text
        .split(RegExp(r'\n\s*\n'))
        .map(_collapse)
        .where((block) => block.length >= 20)
        .toList(growable: false);
    if (paragraphs.length > 1) return paragraphs;

    final lines = text
        .split(RegExp(r'\n+'))
        .map(_collapse)
        .where((block) => block.length >= 40)
        .toList(growable: false);
    if (lines.length > 1) return lines;

    final normalized = _collapse(text);
    final sentences = RegExp(r'[^.!?]+[.!?]+["”’]?')
        .allMatches(normalized)
        .map((match) => match.group(0)!.trim())
        .where((sentence) => sentence.isNotEmpty)
        .toList();

    // Keep a trailing fragment even if it has no terminal punctuation.
    final consumed = sentences.join(' ').length;
    if (consumed < normalized.length) {
      final tail = normalized.substring(consumed).trim();
      if (tail.isNotEmpty) sentences.add(tail);
    }
    if (sentences.isEmpty) return <String>[normalized];

    final blocks = <String>[];
    var buffer = StringBuffer();
    var count = 0;
    for (final sentence in sentences) {
      final candidateLength = buffer.length + sentence.length + 1;
      if (count > 0 &&
          (count >= sentencesPerBlock || candidateLength > maxBlockChars)) {
        blocks.add(buffer.toString().trim());
        buffer = StringBuffer();
        count = 0;
      }
      if (buffer.isNotEmpty) buffer.write(' ');
      buffer.write(sentence);
      count++;
    }
    if (buffer.isNotEmpty) blocks.add(buffer.toString().trim());
    return blocks;
  }

  String _collapse(String value) => value.replaceAll(RegExp(r'\s+'), ' ').trim();
}
