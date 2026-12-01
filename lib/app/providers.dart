import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/db/app_database.dart';
import '../data/models/shelf_book.dart';
import '../data/repositories/book_repository.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});

final bookRepositoryProvider = Provider<BookRepository>((ref) {
  return BookRepository(ref.watch(databaseProvider));
});

final shelfProvider = StreamProvider<List<ShelfBook>>((ref) {
  return ref.watch(bookRepositoryProvider).watchShelf();
});
