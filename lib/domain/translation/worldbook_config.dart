import 'package:characters/characters.dart';

const int fixedWorldbookMaxChars = 1000;
const int minWorldbookMaxChars = fixedWorldbookMaxChars;
const int maxWorldbookMaxChars = fixedWorldbookMaxChars;
const int defaultWorldbookMaxChars = fixedWorldbookMaxChars;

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
/// book second) and enforces [maxChars] (capped at fixed `1000`).
({String text, bool truncated}) composeWorldbookText({
  required String collectionText,
  required String bookText,
  int maxChars = fixedWorldbookMaxChars,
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
  final budget = maxChars.clamp(1, fixedWorldbookMaxChars);
  final chars = combined.characters;
  if (chars.length <= budget) {
    return (text: combined, truncated: false);
  }
  return (text: chars.take(budget).toString(), truncated: true);
}
