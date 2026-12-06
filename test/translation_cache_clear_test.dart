import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late TranslationRepository repository;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = TranslationRepository(db);
    for (final id in ['book-a', 'book-b']) {
      await db.insertBook(
        BooksCompanion.insert(
          id: id,
          title: id,
          filePath: '/tmp/$id.epub',
          fileSha256: 'sha-$id',
          fileSize: 1,
          addedAt: DateTime(2026),
        ),
      );
    }
  });

  tearDown(() async => db.close());

  Future<void> add(String id, String bookId) => repository.save(
        id: id,
        bookId: bookId,
        sourceHash: 'source',
        sourceText: 'text',
        targetText: '译文',
        cfiStart: null,
        cfiEnd: null,
        paragraphIndex: 0,
        glossaryFingerprint: 'g',
        promptVersion: 'p',
        modelId: 'm',
        fromCache: false,
      );

  test('clearBook removes only the requested book cache', () async {
    await add('a1', 'book-a');
    await add('b1', 'book-b');

    await repository.clearBook('book-a');

    expect(await repository.byId('a1'), isNull);
    expect(await repository.byId('b1'), isNotNull);
  });

  test('clearAll removes every cached translation', () async {
    await add('a1', 'book-a');
    await add('b1', 'book-b');

    await repository.clearAll();

    expect(await repository.byId('a1'), isNull);
    expect(await repository.byId('b1'), isNull);
  });
}
