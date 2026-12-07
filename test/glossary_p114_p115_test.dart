import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/word_favorites_repository.dart';
import 'package:anchor_reader/domain/glossary/glossary_codec.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/glossary_view_filter.dart';
import 'package:anchor_reader/features/glossary/glossary_page.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

GlossaryTerm _sampleTerm({
  required String id,
  required String source,
  required String target,
  String typeKey = 'character',
  String typeLabel = '角色名',
  String? bookId = 'book-1',
  String? collectionId,
  bool active = true,
  bool caseSensitive = false,
  String note = '',
  List<String> variants = const <String>[],
  Map<String, String> attributes = const <String, String>{},
  DateTime? updatedAt,
}) {
  final ts = updatedAt ?? DateTime(2026, 1, 1);
  return GlossaryTerm(
    id: id,
    bookId: bookId,
    collectionId: collectionId,
    source: source,
    target: target,
    typeKey: typeKey,
    typeLabel: typeLabel,
    note: note,
    priority: 0,
    active: active,
    caseSensitive: caseSensitive,
    attributes: attributes,
    createdAt: ts,
    updatedAt: ts,
    variants: variants,
  );
}

void main() {
  group('glossary codec & filter domain helpers', () {
    test('JSON export and import round-trip preserves all fields', () {
      final original = <GlossaryTerm>[
        _sampleTerm(
          id: '1',
          source: 'Arya Stark',
          target: '艾莉亚·史塔克',
          typeKey: 'character',
          typeLabel: '角色名',
          note: '史塔克家族小女儿',
          active: false,
          caseSensitive: true,
          variants: const <String>['艾莉娅', '阿莉亚'],
          attributes: const <String, String>{'gender': 'female'},
        ),
        _sampleTerm(
          id: '2',
          source: 'Valyrian Steel',
          target: '瓦雷利亚钢',
          typeKey: 'custom_material',
          typeLabel: '材质',
          bookId: null,
          collectionId: 'col-1',
        ),
      ];

      final encoded = encodeGlossaryJson(original);
      final parsed = parseGlossaryImport(
        encoded,
        defaultScope: GlossaryScope.book,
      );

      expect(parsed.detectedFormat, 'json');
      expect(parsed.warnings, isEmpty);
      expect(parsed.entries, hasLength(2));

      final first = parsed.entries[0].draft;
      expect(first.source, 'Arya Stark');
      expect(first.target, '艾莉亚·史塔克');
      expect(first.typeKey, 'character');
      expect(first.active, isFalse);
      expect(first.caseSensitive, isTrue);
      expect(first.note, '史塔克家族小女儿');
      expect(first.variants, const <String>['艾莉娅', '阿莉亚']);
      expect(first.attributes, const <String, String>{'gender': 'female'});

      final second = parsed.entries[1];
      expect(second.rawScope, 'collection');
      expect(second.draft.scope, GlossaryScope.collection);
      expect(second.draft.typeLabel, '材质');
    });

    test('CSV export handles commas, quotes and multiline notes', () {
      final terms = <GlossaryTerm>[
        _sampleTerm(
          id: '1',
          source: 'Red Keep',
          target: '红堡',
          typeKey: 'location',
          typeLabel: '地名',
          note: '位于"君临"，第一行\n第二行',
          variants: const <String>['赤堡', '红城堡'],
        ),
      ];

      final csv = encodeGlossaryCsv(terms, includeBom: true);
      final parsed = parseGlossaryImport(
        csv,
        defaultScope: GlossaryScope.book,
      );

      expect(parsed.detectedFormat, 'csv');
      expect(parsed.entries, hasLength(1));
      final draft = parsed.entries.single.draft;
      expect(draft.source, 'Red Keep');
      expect(draft.target, '红堡');
      expect(draft.typeKey, 'location');
      expect(draft.note, '位于"君临"，第一行\n第二行');
      expect(draft.variants, const <String>['赤堡', '红城堡']);
    });

    test('line text import supports ->, = and tab separators', () {
      const raw = '''
# 注释行
// 也忽略注释
Arya -> 艾莉亚
Winterfell\t临冬城
Jon Snow = 琼恩·雪诺
''';
      final parsed = parseGlossaryImport(raw, defaultScope: GlossaryScope.book);
      expect(parsed.detectedFormat, 'text');
      expect(parsed.entries.map((e) => e.draft.source), <String>[
        'Arya',
        'Winterfell',
        'Jon Snow',
      ]);
      expect(parsed.entries.map((e) => e.draft.target), <String>[
        '艾莉亚',
        '临冬城',
        '琼恩·雪诺',
      ]);
    });

    test('filterAndSortGlossaryTerms filters and sorts in UI layer', () {
      final terms = <GlossaryTerm>[
        _sampleTerm(
          id: '1',
          source: 'Winterfell',
          target: '临冬城',
          typeKey: 'location',
          typeLabel: '地名',
          updatedAt: DateTime(2026, 1, 2),
        ),
        _sampleTerm(
          id: '2',
          source: 'Arya Stark',
          target: '艾莉亚·史塔克',
          typeKey: 'character',
          typeLabel: '角色名',
          note: 'No One',
          active: false,
          updatedAt: DateTime(2026, 1, 3),
        ),
        _sampleTerm(
          id: '3',
          source: 'Braavos',
          target: '布拉佛斯',
          typeKey: 'location',
          typeLabel: '地名',
          bookId: null,
          collectionId: 'col-1',
          updatedAt: DateTime(2026, 1, 1),
        ),
      ];

      expect(
        filterAndSortGlossaryTerms(
          terms,
          const GlossaryViewFilter(query: 'no one'),
        ).map((t) => t.id),
        const <String>['2'],
      );
      expect(
        filterAndSortGlossaryTerms(
          terms,
          const GlossaryViewFilter(
            typeKey: 'location',
            sortOrder: GlossarySortOrder.sourceAsc,
          ),
        ).map((t) => t.source),
        const <String>['Braavos', 'Winterfell'],
      );
      expect(
        filterAndSortGlossaryTerms(
          terms,
          const GlossaryViewFilter(activeFilter: GlossaryActiveFilter.activeOnly),
        ).map((t) => t.id),
        const <String>['1', '3'],
      );
      expect(
        filterAndSortGlossaryTerms(
          terms,
          const GlossaryViewFilter(scope: GlossaryScope.collection),
        ).map((t) => t.id),
        const <String>['3'],
      );
    });
  });

  group('GlossaryRepository batch operations', () {
    late AppDatabase db;
    late GlossaryRepository glossary;
    late BookRepository books;
    late String collectionId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      glossary = GlossaryRepository(db);
      books = BookRepository(db);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-1',
          title: 'Test Book',
          filePath: '/tmp/test.epub',
          fileSha256: 'sha-test-1',
          fileSize: 100,
          addedAt: DateTime(2026, 1, 1),
        ),
      );
      final col = await books.createCollection('测试合集');
      collectionId = col.id;
      await books.moveBook('book-1', collectionId);
    });

    tearDown(() async {
      await db.close();
    });

    test('importDrafts handles skip, overwrite and custom type creation', () async {
      await glossary.upsert(
        bookId: 'book-1',
        collectionId: collectionId,
        draft: const GlossaryTermDraft(
          source: 'Arya',
          target: '旧艾莉亚',
          typeKey: 'character',
          typeLabel: '角色名',
          scope: GlossaryScope.book,
        ),
      );

      final entries = <GlossaryImportEntry>[
        const GlossaryImportEntry(
          draft: GlossaryTermDraft(
            source: 'Arya',
            target: '新艾莉亚',
            typeKey: 'character',
            typeLabel: '角色名',
            scope: GlossaryScope.book,
          ),
        ),
        const GlossaryImportEntry(
          rawScope: 'collection',
          draft: GlossaryTermDraft(
            source: 'Valyrian Steel',
            target: '瓦雷利亚钢',
            typeKey: 'weapon_material',
            typeLabel: '兵器材质',
            scope: GlossaryScope.collection,
          ),
        ),
      ];

      final skippedSummary = await glossary.importDrafts(
        bookId: 'book-1',
        collectionId: collectionId,
        entries: entries,
        defaultScope: GlossaryScope.book,
        conflictPolicy: GlossaryImportConflictPolicy.skip,
      );
      expect(skippedSummary.inserted, 1);
      expect(skippedSummary.skipped, 1);
      expect(skippedSummary.overwritten, 0);

      var terms = await glossary.termsForBook('book-1');
      expect(terms.firstWhere((t) => t.source == 'Arya').target, '旧艾莉亚');
      final customTerm = terms.firstWhere((t) => t.source == 'Valyrian Steel');
      expect(customTerm.typeLabel, '兵器材质');
      expect(customTerm.scope, GlossaryScope.collection);

      final overwriteSummary = await glossary.importDrafts(
        bookId: 'book-1',
        collectionId: collectionId,
        entries: entries,
        defaultScope: GlossaryScope.book,
        conflictPolicy: GlossaryImportConflictPolicy.overwrite,
      );
      expect(overwriteSummary.overwritten, 2);
      terms = await glossary.termsForBook('book-1');
      expect(terms.firstWhere((t) => t.source == 'Arya').target, '新艾莉亚');
    });

    test('batch setActive, updateType, updateScope, deleteMany and lookup match work', () async {
      final t1 = await glossary.upsert(
        bookId: 'book-1',
        collectionId: collectionId,
        draft: const GlossaryTermDraft(
          source: 'Winterfell',
          target: '临冬城',
          typeKey: 'character',
          typeLabel: '角色名',
          scope: GlossaryScope.book,
          variants: <String>['冬城'],
        ),
      );
      final t2 = await glossary.upsert(
        bookId: 'book-1',
        collectionId: collectionId,
        draft: const GlossaryTermDraft(
          source: 'The Wall',
          target: '绝境长城',
          typeKey: 'character',
          typeLabel: '角色名',
          scope: GlossaryScope.book,
        ),
      );

      expect(
        await glossary.setActiveMany(<String>[t1.id], false),
        1,
      );
      final matchedInactive = await glossary.findMatchingTermForBook(
        'book-1',
        'winterfell',
        includeInactive: true,
      );
      expect(matchedInactive?.id, t1.id);
      expect(
        await glossary.findMatchingTermForBook(
          'book-1',
          'winterfell',
          includeInactive: false,
        ),
        isNull,
      );

      await glossary.updateTypeMany(
        <String>[t1.id, t2.id],
        typeKey: 'location',
      );
      await glossary.updateScopeMany(
        <String>[t2.id],
        scope: GlossaryScope.collection,
        bookId: 'book-1',
        collectionId: collectionId,
      );

      final updated = await glossary.termsForBook('book-1');
      expect(updated.every((t) => t.typeKey == 'location'), isTrue);
      expect(
        updated.firstWhere((t) => t.id == t2.id).scope,
        GlossaryScope.collection,
      );

      final deleted = await glossary.deleteMany(<String>[t1.id, t2.id]);
      expect(deleted, 2);
      expect(await glossary.termsForBook('book-1'), isEmpty);
    });
  });

  group('GlossaryPage widget tests (D1-D4, D6)', () {
    late AppDatabase db;
    late GlossaryRepository glossary;
    late WordFavoritesRepository favorites;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      glossary = GlossaryRepository(db);
      favorites = WordFavoritesRepository(db);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-1',
          title: 'Shadow',
          filePath: '/tmp/shadow.epub',
          fileSha256: 'sha-shadow',
          fileSize: 100,
          addedAt: DateTime(2026, 1, 1),
        ),
      );
    });

    tearDown(() async {
      await db.close();
    });

    Widget wrapGlossaryPage() {
      return ProviderScope(
        overrides: [
          glossaryRepositoryProvider.overrideWithValue(glossary),
          wordFavoritesRepositoryProvider.overrideWithValue(favorites),
        ],
        child: MaterialApp(
          theme: buildAnchorTheme(),
          home: const GlossaryPage(
            bookId: 'book-1',
            bookTitle: 'Shadow',
          ),
        ),
      );
    }

    testWidgets('empty state shows concise single line and AppBar + button without FAB (D1, D2)', (tester) async {
      await favorites.add('Arya Stark', translation: '旧收藏释义');
      await favorites.setNote('Arya Stark', '旧收藏笔记');
      await tester.pumpWidget(wrapGlossaryPage());
      await tester.pumpAndSettle();

      expect(find.text('暂无术语，点击右上角 + 添加'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byTooltip('添加术语'), findsOneWidget);
      expect(find.byIcon(Icons.translate_rounded), findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('cards tap to edit, have delete icon only, filter via search/chips, and support batch delete (D3, D4, D6)', (tester) async {
      await glossary.upsert(
        bookId: 'book-1',
        draft: const GlossaryTermDraft(
          source: 'Arya Stark',
          target: '艾莉亚·史塔克',
          typeKey: 'character',
          typeLabel: '角色名',
          scope: GlossaryScope.book,
        ),
      );
      await glossary.upsert(
        bookId: 'book-1',
        draft: const GlossaryTermDraft(
          source: 'Winterfell',
          target: '临冬城',
          typeKey: 'location',
          typeLabel: '地名',
          scope: GlossaryScope.book,
        ),
      );

      await tester.pumpWidget(wrapGlossaryPage());
      await tester.pumpAndSettle();

      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byTooltip('删除'), findsNWidgets(2));
      // Card trailing PopupMenuButton removed; only AppBar more button + sort button remain.
      expect(find.textContaining('Arya Stark'), findsOneWidget);
      expect(find.textContaining('Winterfell'), findsOneWidget);

      // Search filters purely in UI.
      await tester.enterText(find.byType(TextField).first, 'Winter');
      await tester.pumpAndSettle();
      expect(find.textContaining('Winterfell'), findsOneWidget);
      expect(find.textContaining('Arya Stark'), findsNothing);

      // Reset filter.
      await tester.tap(find.text('重置'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Arya Stark'), findsOneWidget);

      // Type filter chip filters in UI.
      await tester.tap(find.widgetWithText(ChoiceChip, '地名'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Winterfell'), findsOneWidget);
      expect(find.textContaining('Arya Stark'), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, '全部'));
      await tester.pumpAndSettle();

      // Tap card opens edit dialog (D3).
      await tester.tap(find.textContaining('Arya Stark'));
      await tester.pumpAndSettle();
      expect(find.text('编辑术语'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      // Long-press enters batch management mode & deletes selected (D4).
      await tester.longPress(find.textContaining('Arya Stark'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 项'), findsOneWidget);

      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('批量删除术语'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Arya Stark'), findsNothing);
      expect(find.textContaining('Winterfell'), findsOneWidget);
      expect(await favorites.isFavorite('Arya Stark'), isFalse);
      expect(await favorites.getNote('Arya Stark'), isEmpty);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
