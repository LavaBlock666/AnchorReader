import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/word_favorites_repository.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late WordFavoritesRepository repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = WordFavoritesRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('favorites are global and case-sensitive', () async {
    await repository.add('Black', translation: '黑色');
    await repository.add('Black', translation: '重复');

    final rows = await repository.list();
    expect(rows, hasLength(1));
    expect(await repository.isFavorite('Black'), isTrue);
    expect(await repository.isFavorite('black'), isFalse);

    await repository.removeWord('Black');
    expect(await repository.isFavorite('Black'), isFalse);
  });

  test('removing a note clears all book-scoped keys for the word', () async {
    await repository.setNote('Black', 'note a');
    await repository.setNote('Black', 'note b', bookId: 'book-1');
    await repository.removeNote('Black');
    expect(await repository.getNote('Black'), isEmpty);
    expect(await repository.getNote('Black', bookId: 'book-1'), isEmpty);
  });
}
