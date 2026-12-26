import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../domain/reader/navigation/annotation_remap.dart';
import '../../domain/reader/navigation/reader_annotations.dart';

class ReaderAnnotationRepository {
  ReaderAnnotationRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  Stream<List<TextHighlight>> watchHighlightsForBook(String bookId) {
    final query = _db.select(_db.readerHighlights)
      ..where((h) => h.bookId.equals(bookId))
      ..orderBy([
        (h) => OrderingTerm(expression: h.chapter),
        (h) => OrderingTerm(expression: h.startBlock),
        (h) => OrderingTerm(expression: h.startOffset),
      ]);
    return query.watch().map(
          (rows) => rows.map(_mapHighlight).toList(growable: false),
        );
  }

  Future<List<TextHighlight>> listHighlightsForBook(String bookId) async {
    final query = _db.select(_db.readerHighlights)
      ..where((h) => h.bookId.equals(bookId))
      ..orderBy([
        (h) => OrderingTerm(expression: h.chapter),
        (h) => OrderingTerm(expression: h.startBlock),
        (h) => OrderingTerm(expression: h.startOffset),
      ]);
    final rows = await query.get();
    return rows.map(_mapHighlight).toList(growable: false);
  }

  Future<TextHighlight> createHighlight({
    required String bookId,
    required int chapter,
    required int startBlock,
    required int startOffset,
    required int endBlock,
    required int endOffset,
    required String selectedText,
    required String note,
    HighlightColor color = HighlightColor.amber,
    String chapterTitle = '',
    DateTime? timestamp,
  }) async {
    final cleanText = selectedText.trim();
    final cleanNote = note.trim();
    final now = timestamp ?? DateTime.now();
    final highlightId = _uuid.v4();

    await _db.into(_db.readerHighlights).insert(
      ReaderHighlightsCompanion.insert(
        id: highlightId,
        bookId: bookId,
        chapter: chapter,
        startBlock: startBlock,
        startOffset: startOffset,
        endBlock: endBlock,
        endOffset: endOffset,
        selectedText: cleanText,
        note: Value(cleanNote),
        color: Value(color.id),
        chapterTitle: Value(chapterTitle),
        noteId: const Value(null),
        createdAt: now,
        updatedAt: now,
      ),
    );

    return TextHighlight(
      id: highlightId,
      bookId: bookId,
      chapter: chapter,
      startBlock: startBlock,
      startOffset: startOffset,
      endBlock: endBlock,
      endOffset: endOffset,
      selectedText: cleanText,
      note: cleanNote,
      color: color,
      chapterTitle: chapterTitle,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> updateHighlightNote(
    String id,
    String note, {
    DateTime? timestamp,
    HighlightColor? color,
  }) async {
    final cleanNote = note.trim();
    final now = timestamp ?? DateTime.now();
    await (_db.update(_db.readerHighlights)..where((h) => h.id.equals(id)))
        .write(
      ReaderHighlightsCompanion(
        note: Value(cleanNote),
        noteId: const Value(null),
        color: color != null ? Value(color.id) : const Value.absent(),
        updatedAt: Value(now),
      ),
    );
  }

  Future<void> updateHighlightTimestamp(String id, DateTime timestamp) async {
    await (_db.update(_db.readerHighlights)..where((h) => h.id.equals(id)))
        .write(
      ReaderHighlightsCompanion(
        updatedAt: Value(timestamp),
      ),
    );
  }

  Future<void> updateHighlightColor(String id, HighlightColor color) async {
    await (_db.update(_db.readerHighlights)..where((h) => h.id.equals(id)))
        .write(
      ReaderHighlightsCompanion(
        color: Value(color.id),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// Batch-updates highlight block/offset anchors after paragraph edits or
  /// repair toggles without touching `updatedAt` or user note text.
  Future<void> batchUpdateHighlightAnchors(
    List<HighlightAnchorUpdate> updates,
  ) async {
    if (updates.isEmpty) return;
    await _db.transaction(() async {
      for (final u in updates) {
        await (_db.update(_db.readerHighlights)..where((h) => h.id.equals(u.id)))
            .write(
          ReaderHighlightsCompanion(
            chapter: Value(u.chapter),
            startBlock: Value(u.startBlock),
            startOffset: Value(u.startOffset),
            endBlock: Value(u.endBlock),
            endOffset: Value(u.endOffset),
            chapterTitle: Value(u.chapterTitle),
          ),
        );
      }
    });
  }

  /// Batch-updates bookmark block/offset anchors after paragraph edits or
  /// repair toggles.
  Future<void> batchUpdateBookmarkAnchors(
    List<BookmarkAnchorUpdate> updates,
  ) async {
    if (updates.isEmpty) return;
    await _db.transaction(() async {
      for (final u in updates) {
        await (_db.update(_db.bookmarks)..where((b) => b.id.equals(u.id)))
            .write(
          BookmarksCompanion(
            chapter: Value(u.chapter),
            block: Value(u.block),
            offset: Value(u.offset),
            chapterTitle: Value(u.chapterTitle),
          ),
        );
      }
    });
  }

  Future<void> deleteHighlight(String id) async {
    await (_db.delete(_db.readerHighlights)..where((h) => h.id.equals(id)))
        .go();
  }

  Future<void> batchDeleteHighlights(List<String> ids) async {
    if (ids.isEmpty) return;
    await _db.transaction(() async {
      await (_db.delete(_db.readerHighlights)..where((h) => h.id.isIn(ids)))
          .go();
    });
  }

  Future<void> batchUpdateHighlightColor(
    List<String> ids,
    HighlightColor color,
  ) async {
    if (ids.isEmpty) return;
    await _db.transaction(() async {
      await (_db.update(_db.readerHighlights)..where((h) => h.id.isIn(ids)))
          .write(
        ReaderHighlightsCompanion(
          color: Value(color.id),
        ),
      );
    });
  }

  Stream<List<ReaderBookmark>> watchBookmarksForBook(String bookId) {
    final query = _db.select(_db.bookmarks)
      ..where((b) => b.bookId.equals(bookId))
      ..orderBy([
        (b) => OrderingTerm(
          expression: b.createdAt,
          mode: OrderingMode.desc,
        ),
      ]);
    return query.watch().map(
          (rows) => rows.map(_mapBookmark).toList(growable: false),
        );
  }

  Future<List<ReaderBookmark>> listBookmarksForBook(String bookId) async {
    final query = _db.select(_db.bookmarks)
      ..where((b) => b.bookId.equals(bookId))
      ..orderBy([
        (b) => OrderingTerm(
          expression: b.createdAt,
          mode: OrderingMode.desc,
        ),
      ]);
    final rows = await query.get();
    return rows.map(_mapBookmark).toList(growable: false);
  }

  Future<ReaderBookmark> addBookmark({
    required String bookId,
    required int chapter,
    required int block,
    int offset = 0,
    String chapterTitle = '',
    String excerpt = '',
    double progress = 0.0,
  }) async {
    final id = _uuid.v4();
    final now = DateTime.now();
    await _db.into(_db.bookmarks).insert(
      BookmarksCompanion.insert(
        id: id,
        bookId: bookId,
        chapter: chapter,
        block: block,
        offset: Value(offset),
        chapterTitle: Value(chapterTitle),
        excerpt: Value(excerpt.trim()),
        progress: Value(progress),
        createdAt: now,
      ),
    );
    return ReaderBookmark(
      id: id,
      bookId: bookId,
      chapter: chapter,
      block: block,
      offset: offset,
      chapterTitle: chapterTitle,
      excerpt: excerpt.trim(),
      progress: progress,
      createdAt: now,
    );
  }

  Future<void> deleteBookmark(String id) async {
    await (_db.delete(_db.bookmarks)..where((b) => b.id.equals(id))).go();
  }

  static ReaderBookmark? findMatchingBookmark(
    List<ReaderBookmark> bookmarks, {
    required int chapter,
    required int minBlock,
    required int maxBlock,
  }) {
    for (final bookmark in bookmarks) {
      if (bookmark.chapter == chapter &&
          bookmark.block >= minBlock &&
          bookmark.block <= maxBlock) {
        return bookmark;
      }
    }
    return null;
  }

  TextHighlight _mapHighlight(ReaderHighlightRow row) {
    return TextHighlight(
      id: row.id,
      bookId: row.bookId,
      chapter: row.chapter,
      startBlock: row.startBlock,
      startOffset: row.startOffset,
      endBlock: row.endBlock,
      endOffset: row.endOffset,
      selectedText: row.selectedText,
      note: row.note,
      color: HighlightColor.fromId(row.color),
      chapterTitle: row.chapterTitle,
      noteId: row.noteId,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
    );
  }

  ReaderBookmark _mapBookmark(BookmarkRow row) {
    return ReaderBookmark(
      id: row.id,
      bookId: row.bookId,
      chapter: row.chapter,
      block: row.block,
      offset: row.offset,
      chapterTitle: row.chapterTitle,
      excerpt: row.excerpt,
      progress: row.progress,
      createdAt: row.createdAt,
    );
  }
}
