import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/data/models/shelf_book.dart';
import 'package:anchor_reader/features/library/library_page.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('empty persisted shelf renders P0.1 actions', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          shelfProvider.overrideWith(
            (ref) => Stream<List<ShelfBook>>.value(const <ShelfBook>[]),
          ),
        ],
        child: MaterialApp(
          theme: buildAnchorTheme(),
          home: const LibraryPage(seedSample: false),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('AnchorReader'), findsOneWidget);
    expect(find.text('导入 EPUB'), findsOneWidget);
    expect(find.text('书架'), findsOneWidget);
    expect(find.text('0 本'), findsOneWidget);
  });
}
