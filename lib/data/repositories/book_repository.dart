import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/db/app_database.dart';
import '../models/shelf_book.dart';
import '../services/book_import_service.dart';

class BookRepository {
  BookRepository(this._db);

  final AppDatabase _db;

  static const sampleAsset = 'assets/fixtures/anchor_sample.epub';
  static const sampleTitle = 'AnchorReader P0 Sample';
  static const sampleAuthor = 'AnchorReader';
  static const defaultFontSize = 18.0;
  static const minFontSize = 14.0;
  static const maxFontSize = 30.0;
  static const _sampleSeededKey = 'sample_seeded';
  static const _fontSizeKey = 'reader.font_size';

  Stream<List<ShelfBook>> watchShelf() {
    final query = _db.select(_db.books).join([
      leftOuterJoin(
        _db.readingProgress,
        _db.readingProgress.bookId.equalsExp(_db.books.id),
      ),
    ]);
    query.orderBy([
      OrderingTerm(
        expression: _db.books.lastOpenedAt,
        mode: OrderingMode.desc,
      ),
      OrderingTerm(
        expression: _db.books.addedAt,
        mode: OrderingMode.desc,
      ),
    ]);

    return query.watch().map(
      (rows) => rows
          .map(
            (row) => _mapBook(
              row.readTable(_db.books),
              row.readTableOrNull(_db.readingProgress),
            ),
          )
          .toList(growable: false),
    );
  }

  Future<ShelfBook?> findBook(String id) async {
    final book = await _db.bookById(id);
    if (book == null) return null;
    final progress = await _db.progressFor(id);
    return _mapBook(book, progress);
  }

  Future<ShelfBook?> findSampleBook() async {
    final book = await _db.bookBySha256(await _sampleSha256());
    if (book == null) return null;
    return _mapBook(book, await _db.progressFor(book.id));
  }

  Future<void> ensureSampleBook() async {
    if (await _db.setting(_sampleSeededKey) == '1') return;

    final data = await rootBundle.load(sampleAsset);
    final bytes = data.buffer.asUint8List();
    final digest = sha256.convert(bytes).toString();
    final booksDir = await _booksDirectory();
    final target = File('${booksDir.path}/$digest.epub');
    if (!target.existsSync()) {
      await target.writeAsBytes(bytes, flush: true);
    }

    final existing = await _db.bookBySha256(digest);
    if (existing == null) {
      await _db.insertBook(
        BooksCompanion.insert(
          id: digest.substring(0, 16),
          title: sampleTitle,
          author: const Value(sampleAuthor),
          filePath: target.path,
          fileSha256: digest,
          fileSize: bytes.length,
          addedAt: DateTime.now(),
        ),
      );
    }
    await _db.setSetting(_sampleSeededKey, '1');
  }

  Future<ShelfBook> importPicked(PickedEpub picked) async {
    final existing = await _db.bookBySha256(picked.sha256);
    if (existing != null) {
      final progress = await _db.progressFor(existing.id);
      return _mapBook(existing, progress);
    }

    final id = picked.sha256.substring(0, 16);
    await _db.insertBook(
      BooksCompanion.insert(
        id: id,
        title: picked.title,
        author: const Value(''),
        filePath: picked.filePath,
        fileSha256: picked.sha256,
        fileSize: picked.sizeBytes,
        addedAt: DateTime.now(),
      ),
    );
    final book = await _db.bookById(id);
    if (book == null) {
      throw StateError('导入后无法读取书籍记录。');
    }
    return _mapBook(book, null);
  }

  Future<void> markOpened(String bookId) {
    return _db.touchBook(bookId, DateTime.now());
  }

  Future<void> updateMetadata(
    String bookId, {
    String? title,
    String? author,
  }) async {
    final cleanTitle = title?.trim();
    final cleanAuthor = author?.trim();
    await _db.updateBookMetadata(
      bookId: bookId,
      title: cleanTitle == null || cleanTitle.isEmpty ? null : cleanTitle,
      author: cleanAuthor == null || cleanAuthor.isEmpty ? null : cleanAuthor,
    );
  }

  Future<void> saveProgress({
    required String bookId,
    required String cfi,
    required double progress,
    String? cfiEnd,
    String? chapterTitle,
  }) {
    return _db.saveProgress(
      ReadingProgressCompanion.insert(
        bookId: bookId,
        cfi: cfi,
        cfiEnd: Value(cfiEnd),
        progress: Value(progress.clamp(0, 1).toDouble()),
        chapterTitle: Value(chapterTitle),
        updatedAt: DateTime.now(),
      ),
    );
  }

  Future<double> getFontSize() async {
    final raw = await _db.setting(_fontSizeKey);
    final parsed = double.tryParse(raw ?? '');
    return (parsed ?? defaultFontSize).clamp(minFontSize, maxFontSize).toDouble();
  }

  Future<void> setFontSize(double value) {
    final clamped = value.clamp(minFontSize, maxFontSize).toDouble();
    return _db.setSetting(_fontSizeKey, clamped.toStringAsFixed(1));
  }

  Future<Directory> _booksDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    final directory = Directory('${docs.path}/books');
    await directory.create(recursive: true);
    return directory;
  }

  Future<String> _sampleSha256() async {
    final data = await rootBundle.load(sampleAsset);
    return sha256.convert(data.buffer.asUint8List()).toString();
  }

  ShelfBook _mapBook(BookRow book, ReadingProgressRow? progress) {
    return ShelfBook(
      id: book.id,
      title: book.title,
      author: book.author,
      filePath: book.filePath,
      sha256: book.fileSha256,
      sizeBytes: book.fileSize,
      addedAt: book.addedAt,
      lastOpenedAt: book.lastOpenedAt,
      cfi: progress?.cfi,
      cfiEnd: progress?.cfiEnd,
      progress: progress?.progress ?? 0,
      chapterTitle: progress?.chapterTitle,
    );
  }
}
