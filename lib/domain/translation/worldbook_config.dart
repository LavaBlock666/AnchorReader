import 'package:characters/characters.dart';

const int minWorldbookMaxChars = 200;
const int maxWorldbookMaxChars = 1200;
const int defaultWorldbookMaxChars = 600;

class WorldbookData {
  const WorldbookData({
    this.bookText = '',
    this.collectionText = '',
    this.enabledForBook = true,
  });

  final String bookText;
  final String collectionText;
  final bool enabledForBook;

  bool get isEmpty => bookText.trim().isEmpty && collectionText.trim().isEmpty;

  WorldbookData copyWith({
    String? bookText,
    String? collectionText,
    bool? enabledForBook,
  }) {
    return WorldbookData(
      bookText: bookText ?? this.bookText,
      collectionText: collectionText ?? this.collectionText,
      enabledForBook: enabledForBook ?? this.enabledForBook,
    );
  }
}

/// Stacks collection-level and book-level worldbook notes (collection first,
/// book second) and enforces [maxChars] (`200..1200`, default `600`).
({String text, bool truncated}) composeWorldbookText({
  required String collectionText,
  required String bookText,
  int maxChars = defaultWorldbookMaxChars,
}) {
  final col = collectionText.trim();
  final book = bookText.trim();
  if (col.isEmpty && book.isEmpty) {
    return (text: '', truncated: false);
  }
  final combined = col.isEmpty
      ? book
      : book.isEmpty
          ? col
          : '$col\n\n$book';
  final budget = maxChars.clamp(minWorldbookMaxChars, maxWorldbookMaxChars);
  final chars = combined.characters;
  if (chars.length <= budget) {
    return (text: combined, truncated: false);
  }
  return (text: chars.take(budget).toString(), truncated: true);
}
