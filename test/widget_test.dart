import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/models/shelf_book.dart';
import 'package:anchor_reader/domain/library/shelf_sort.dart';
import 'package:anchor_reader/features/library/library_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

ShelfBook book({
  required String id,
  required String title,
  String? collectionId,
}) {
  return ShelfBook(
    id: id,
    title: title,
    author: 'Author',
    filePath: '/tmp/$id.epub',
    sha256: id.padRight(64, '0'),
    sizeBytes: 1024,
    addedAt: DateTime(2026, 1, 1),
    collectionId: collectionId,
    collectionName: collectionId == null ? null : '合集',
  );
}

void main() {
  testWidgets('empty persisted shelf renders actions', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shelfProvider.overrideWith(
            (ref) => Stream<List<ShelfBook>>.value(const <ShelfBook>[]),
          ),
          collectionsProvider.overrideWith(
            (ref) => Stream<List<CollectionRow>>.value(
              const <CollectionRow>[],
            ),
          ),
          bookTagsProvider.overrideWith(
            (ref) => Stream<List<BookTagRow>>.value(const <BookTagRow>[]),
          ),
          shelfSortProvider.overrideWith(
            (ref) => Stream<ShelfSortConfig>.value(ShelfSortConfig.defaults),
          ),
        ],
        child: MaterialApp(
          theme: buildAnchorTheme(),
          home: const LibraryPage(seedSample: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('导入 EPUB'), findsWidgets);
    expect(find.text('书架'), findsWidgets);
    expect(find.text('打开样书'), findsOneWidget);
    expect(find.text('0 本'), findsOneWidget);
  });

  testWidgets('collection section renders its books', (tester) async {
    final collection = CollectionRow(
      id: 'c1',
      name: '合集',
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shelfProvider.overrideWith(
            (ref) => Stream<List<ShelfBook>>.value([
              book(id: 'b1', title: 'Book One', collectionId: 'c1'),
            ]),
          ),
          collectionsProvider.overrideWith(
            (ref) => Stream<List<CollectionRow>>.value([collection]),
          ),
          bookTagsProvider.overrideWith(
            (ref) => Stream<List<BookTagRow>>.value(const <BookTagRow>[]),
          ),
          shelfSortProvider.overrideWith(
            (ref) => Stream<ShelfSortConfig>.value(ShelfSortConfig.defaults),
          ),
        ],
        child: MaterialApp(
          theme: buildAnchorTheme(),
          home: const LibraryPage(seedSample: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('合集'), findsOneWidget);
    expect(find.text('Book One'), findsOneWidget);
  });

  testWidgets('system back on non-shelf tab returns to shelf and shows exit hint', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shelfProvider.overrideWith(
            (ref) => Stream<List<ShelfBook>>.value(const <ShelfBook>[]),
          ),
          collectionsProvider.overrideWith(
            (ref) => Stream<List<CollectionRow>>.value(
              const <CollectionRow>[],
            ),
          ),
          bookTagsProvider.overrideWith(
            (ref) => Stream<List<BookTagRow>>.value(const <BookTagRow>[]),
          ),
          shelfSortProvider.overrideWith(
            (ref) => Stream<ShelfSortConfig>.value(ShelfSortConfig.defaults),
          ),
        ],
        child: MaterialApp(
          theme: buildAnchorTheme(),
          home: const LibraryPage(seedSample: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    expect(find.text('导入 EPUB'), findsNothing);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('导入 EPUB'), findsWidgets);
    expect(find.text('再按一次退出'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 4));
  });
}
