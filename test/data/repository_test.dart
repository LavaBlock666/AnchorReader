import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/services/epub/book_import_service.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late BookRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = BookRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('imported EPUB is persisted and deduplicated by SHA-256', () async {
    const picked = PickedEpub(
      title: 'Imported Book',
      filePath: '/tmp/imported.epub',
      sha256: 'fedcba9876543210',
      sizeBytes: 2048,
    );

    final first = await repository.importPicked(picked);
    final second = await repository.importPicked(picked);

    expect(first.title, 'Imported Book');
    expect(first.id, 'fedcba9876543210');
    expect(second.id, first.id);

    final books = await repository.watchShelf().first;
    expect(books, hasLength(1));
    expect(books.single.sha256, picked.sha256);
  });


  test('flow setting persists and defaults to paginated', () async {
    expect(await repository.getVerticalScroll(), isFalse);
    await repository.setVerticalScroll(true);
    expect(await repository.getVerticalScroll(), isTrue);
    await repository.setVerticalScroll(false);
    expect(await repository.getVerticalScroll(), isFalse);
  });

  test('font size setting persists and clamps', () async {
    expect(await repository.getFontSize(), BookRepository.defaultFontSize);

    await repository.setFontSize(24);
    expect(await repository.getFontSize(), 24);

    await repository.setFontSize(100);
    expect(await repository.getFontSize(), BookRepository.maxFontSize);

    await repository.setFontSize(1);
    expect(await repository.getFontSize(), BookRepository.minFontSize);
  });
}
