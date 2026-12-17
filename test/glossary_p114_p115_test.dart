import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/word_favorites_repository.dart';
import 'package:anchor_reader/domain/glossary/glossary_codec.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/glossary_view_filter.dart';
import 'package:anchor_reader/domain/glossary/glossary_xlsx_codec.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/notes/unified_note.dart';
import 'package:anchor_reader/features/glossary/glossary_page.dart';
import 'package:anchor_reader/features/glossary/glossary_settings_page.dart';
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
  bool caseSensitive = true,
  String note = '',
  List<String> sourceAliases = const <String>[],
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
    sourceAliases: sourceAliases,
    variants: variants,
  );
}

void main() {
  group('glossary codec, TermMatcher & filter domain helpers', () {
    test('XLSX export and import round-trip preserves all fields', () {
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
          sourceAliases: const <String>['Arya', 'Arry'],
          variants: const <String>['艾莉娅', '阿莉亚'],
          attributes: const <String, String>{'性别': '女'},
        ),
        _sampleTerm(
          id: '2',
          source: 'Valyrian Steel',
          target: '瓦雷利亚钢',
          typeKey: 'custom_material',
          typeLabel: '材质',
          caseSensitive: false,
          bookId: null,
          collectionId: 'col-1',
        ),
      ];

      final bytes = encodeGlossaryXlsx(original);
      final parsed = parseGlossaryXlsx(
        bytes,
        defaultScope: GlossaryScope.book,
      );

      expect(parsed.detectedFormat, 'xlsx');
      expect(parsed.warnings, isEmpty);
      expect(parsed.entries, hasLength(2));

      final first = parsed.entries[0].draft;
      expect(first.source, 'Arya Stark');
      expect(first.target, '艾莉亚·史塔克');
      expect(first.typeKey, 'character');
      expect(first.active, isFalse);
      expect(first.caseSensitive, isTrue);
      expect(first.note, '史塔克家族小女儿');
      expect(first.sourceAliases, const <String>['Arya', 'Arry']);
      expect(first.variants, const <String>['艾莉娅', '阿莉亚']);
      expect(first.attributes, const <String, String>{'性别': '女'});

      final second = parsed.entries[1];
      expect(second.rawScope, 'collection');
      expect(second.draft.scope, GlossaryScope.collection);
      expect(second.draft.typeLabel, '材质');
      expect(second.draft.caseSensitive, isFalse);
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
          sourceAliases: const <String>['Maegor Keep'],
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
      expect(draft.sourceAliases, const <String>['Maegor Keep']);
      expect(draft.variants, const <String>['赤堡', '红城堡']);
    });

    test('XLSX/CSV #SETTING rows, template-only export, and sparse paired trailing attributes round-trip', () {
      const snapshot = GlossaryBookSettingsSnapshot(
        defaultTypeLabel: '族群',
        defaults: GlossaryDefaults(
          scope: GlossaryScope.collection,
          typeKey: 'custom_clan',
          active: true,
          caseSensitive: false,
        ),
        customTypes: <String>['族群'],
        optionsByTypeLabel: <String, List<GlossaryAttributeOptionDef>>{
          '族群': <GlossaryAttributeOptionDef>[
            GlossaryAttributeOptionDef(label: '领地', defaultValue: '森林'),
          ],
          '角色名': <GlossaryAttributeOptionDef>[
            GlossaryAttributeOptionDef(label: '阵营', defaultValue: '雷族'),
          ],
        },
      );
      final terms = <GlossaryTerm>[
        _sampleTerm(
          id: '1',
          source: 'Firestar',
          target: '火星',
          typeKey: 'character',
          typeLabel: '角色名',
          attributes: const <String, String>{
            '阵营': '雷族',
            '性别': '公',
          },
        ),
      ];

      // Full XLSX with settings + paired trailing attributes.
      final xlsxBytes = encodeGlossaryXlsx(terms, settings: snapshot);
      final xlsxParsed = parseGlossaryXlsx(
        xlsxBytes,
        defaultScope: GlossaryScope.book,
      );
      expect(xlsxParsed.settings, isNotNull);
      expect(xlsxParsed.settings!.defaultTypeLabel, '族群');
      expect(xlsxParsed.settings!.defaults.scope, GlossaryScope.collection);
      expect(xlsxParsed.settings!.defaults.caseSensitive, isFalse);
      expect(xlsxParsed.settings!.customTypes, const <String>['族群']);
      expect(
        xlsxParsed.settings!.optionsByTypeLabel['族群']?.single.defaultValue,
        '森林',
      );
      expect(xlsxParsed.entries.single.draft.attributes, const <String, String>{
        '阵营': '雷族',
        '性别': '公',
      });

      // XLSX template-only export keeps settings and 0 term rows.
      final templateBytes = encodeGlossaryXlsxTemplate(settings: snapshot);
      final templateParsed = parseGlossaryXlsx(
        templateBytes,
        defaultScope: GlossaryScope.book,
      );
      expect(templateParsed.entries, isEmpty);
      expect(templateParsed.settings?.customTypes, const <String>['族群']);

      // CSV import with #SETTING rows + blank spacer column between attribute pairs.
      final csv = encodeGlossaryCsv(terms, settings: snapshot, includeBom: false);
      final csvParsed = parseGlossaryImport(
        '$csv\nShadowkit,小影,角色名,,true,,,,book,,,年龄,幼崽,,阵营,影族',
        defaultScope: GlossaryScope.book,
      );
      expect(csvParsed.settings?.customTypes, const <String>['族群']);
      expect(csvParsed.entries, hasLength(2));
      expect(csvParsed.entries[1].draft.attributes, const <String, String>{
        '年龄': '幼崽',
        '阵营': '影族',
      });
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

    test('TermMatcher matches sourceAliases respecting caseSensitive', () {
      final matcher = TermMatcher();
      final arya = _sampleTerm(
        id: '1',
        source: 'Arya Stark',
        target: '艾莉亚·史塔克',
        caseSensitive: true,
        sourceAliases: const <String>['Arry', 'Cat of the Canals'],
      );
      final matches = matcher.match(
        'Arry ran past arry and Cat of the Canals.',
        [arya],
      );
      expect(matches.map((m) => m.matchedText), <String>[
        'Arry',
        'Cat of the Canals',
      ]);
    });

    test('filterAndSortGlossaryTerms pins disabled items last and toggles asc/desc', () {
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
          sourceAliases: const <String>['Arry'],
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
          const GlossaryViewFilter(query: 'arry'),
        ).map((t) => t.id),
        const <String>['2'],
      );
      // Inactive term (id=2) always sorts after active terms even with latest updatedAt.
      expect(
        filterAndSortGlossaryTerms(
          terms,
          const GlossaryViewFilter(
            sortOrder: GlossarySortOrder.updatedDesc,
            ascending: false,
          ),
        ).map((t) => t.id),
        const <String>['1', '3', '2'],
      );
      expect(
        filterAndSortGlossaryTerms(
          terms,
          const GlossaryViewFilter(
            sortOrder: GlossarySortOrder.sourceAsc,
            ascending: false,
          ),
        ).map((t) => t.source),
        const <String>['Winterfell', 'Braavos', 'Arya Stark'],
      );
      expect(
        filterAndSortGlossaryTerms(
          terms,
          const GlossaryViewFilter(
            sortOrder: GlossarySortOrder.sourceAsc,
            ascending: true,
          ),
        ).map((t) => t.source),
        const <String>['Braavos', 'Winterfell', 'Arya Stark'],
      );
    });
  });

  group('GlossaryRepository & NoteRepository integration', () {
    late AppDatabase db;
    late NoteRepository notes;
    late GlossaryRepository glossary;
    late WordFavoritesRepository favorites;
    late BookRepository books;
    late String collectionId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      notes = NoteRepository(db);
      glossary = GlossaryRepository(db, notes);
      favorites = WordFavoritesRepository(db, notes);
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

    test('default caseSensitive is true and attribute defaultValue persists', () async {
      final defaults = await glossary.getDefaults();
      expect(defaults.caseSensitive, isTrue);
      expect(defaults.active, isTrue);

      final def = await glossary.addAttributeDef(
        bookId: 'book-1',
        collectionId: collectionId,
        typeKey: 'character',
        label: '阵营',
        scope: GlossaryScope.book,
        defaultValue: '北境',
      );
      expect(def.defaultValue, '北境');
      await glossary.updateAttributeDefDefaultValue(def.id, '守夜人');
      final reloaded = await glossary.attributeDefs(
        bookId: 'book-1',
        collectionId: collectionId,
        typeKey: 'character',
        scope: GlossaryScope.book,
      );
      expect(reloaded.single.defaultValue, '守夜人');
    });

    test('migrates legacy notes and honors keep vs cascade delete policies', () async {
      await db.setSetting('word.note.book-1.valar', '凡人皆有一死');
      final createdWinterfell = await glossary.upsert(
        bookId: 'book-1',
        collectionId: collectionId,
        draft: const GlossaryTermDraft(
          source: 'Winterfell',
          target: '临冬城',
          typeKey: 'location',
          typeLabel: '地名',
          scope: GlossaryScope.book,
          note: '术语备注：北境要塞',
        ),
      );
      await notes.saveForTerm(
        termId: createdWinterfell.id,
        source: createdWinterfell.source,
        bookId: 'book-1',
        content: '史塔克家族城堡',
      );

      final migrated = await notes.listAll();
      expect(migrated.length, 2);
      expect(
        migrated.any(
          (n) => n.kind == NoteKind.word && n.content == '凡人皆有一死',
        ),
        isTrue,
      );

      // Default policy = keep: deleting term demotes term note to word note.
      final winterfell = (await glossary.termsForBook('book-1')).single;
      expect(winterfell.note, '术语备注：北境要塞');
      await glossary.delete(winterfell.id);
      final afterKeep = await notes.listAll();
      final keptNote = afterKeep.firstWhere(
        (n) => n.targetText == 'Winterfell',
      );
      expect(keptNote.kind, NoteKind.word);
      expect(keptNote.content, '史塔克家族城堡');

      // Switch policy to cascade: deleting term also removes its note.
      await notes.setDeletePolicy(NoteDeletePolicy.cascade);
      final jon = await glossary.upsert(
        bookId: 'book-1',
        collectionId: collectionId,
        draft: const GlossaryTermDraft(
          source: 'Jon Snow',
          target: '琼恩·雪诺',
          typeKey: 'character',
          typeLabel: '角色名',
          scope: GlossaryScope.book,
        ),
      );
      await notes.saveForTerm(
        termId: jon.id,
        source: jon.source,
        bookId: 'book-1',
        content: '守夜人总司令',
      );
      await glossary.delete(jon.id);
      final afterCascade = await notes.listAll();
      expect(afterCascade.any((n) => n.targetText == 'Jon Snow'), isFalse);

      // Favorite removal also respects cascade policy.
      await favorites.add('valar');
      await favorites.onFavoriteRemoved('valar');
      expect(await favorites.getNote('valar', bookId: 'book-1'), isEmpty);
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

      final overwriteSummary = await glossary.importDrafts(
        bookId: 'book-1',
        collectionId: collectionId,
        entries: entries,
        defaultScope: GlossaryScope.book,
        conflictPolicy: GlossaryImportConflictPolicy.overwrite,
      );
      expect(overwriteSummary.overwritten, 2);
      final terms = await glossary.termsForBook('book-1');
      expect(terms.firstWhere((t) => t.source == 'Arya').target, '新艾莉亚');
      expect(
        terms.firstWhere((t) => t.source == 'Valyrian Steel').typeLabel,
        '兵器材质',
      );
    });

    test('GlossaryRepository isolates defaults, types, options, and export/apply per bookId', () async {
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-2',
          title: 'Sky',
          filePath: '/tmp/sky.epub',
          fileSha256: 'sha2',
          fileSize: 100,
          addedAt: DateTime(2026, 1, 1),
        ),
      );
      await books.moveBook('book-2', collectionId);

      // Default per-book scope is false ('本书').
      expect(
        (await glossary.getDefaults(bookId: 'book-1')).scope,
        GlossaryScope.book,
      );

      const b1Settings = GlossaryBookSettingsSnapshot(
        defaultTypeLabel: '族群',
        defaults: GlossaryDefaults(
          scope: GlossaryScope.collection,
          typeKey: 'custom_clan',
          active: true,
          caseSensitive: false,
        ),
        customTypes: <String>['族群'],
        optionsByTypeLabel: <String, List<GlossaryAttributeOptionDef>>{
          '族群': <GlossaryAttributeOptionDef>[
            GlossaryAttributeOptionDef(label: '营地', defaultValue: '河谷'),
          ],
        },
      );
      await glossary.applyBookSettings('book-1', b1Settings);

      // Book 1 has applied settings; Book 2 in the same collection remains untouched.
      final exportedB1 = await glossary.exportBookSettings('book-1');
      final exportedB2 = await glossary.exportBookSettings('book-2');
      expect(exportedB1.defaultTypeLabel, '族群');
      expect(exportedB1.defaults.scope, GlossaryScope.collection);
      expect(exportedB1.customTypes, contains('族群'));
      expect(
        exportedB1.optionsByTypeLabel['族群']?.single.defaultValue,
        '河谷',
      );

      expect(exportedB2.defaults.scope, GlossaryScope.book);
      expect(exportedB2.customTypes, isEmpty);
      expect(exportedB2.optionsByTypeLabel, isEmpty);
    });
  });

  group('GlossaryPage widget tests', () {
    late AppDatabase db;
    late NoteRepository notes;
    late GlossaryRepository glossary;
    late WordFavoritesRepository favorites;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      notes = NoteRepository(db);
      glossary = GlossaryRepository(db, notes);
      favorites = WordFavoritesRepository(db, notes);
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
          noteRepositoryProvider.overrideWithValue(notes),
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

    testWidgets('empty state shows concise line and Add Term defaults caseSensitive true without inline add-type', (tester) async {
      await tester.pumpWidget(wrapGlossaryPage());
      await tester.pumpAndSettle();

      expect(find.text('暂无术语，点击右上角 + 添加'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      await tester.tap(find.byTooltip('添加术语'));
      await tester.pumpAndSettle();

      expect(find.text('添加术语'), findsOneWidget);
      expect(find.text('备注（可选）'), findsOneWidget);
      expect(find.text('自定义类型'), findsNothing);
      expect(find.text('添加附加选项'), findsNothing);
      expect(find.text('强制匹配大小写'), findsNothing);

      final advancedTile = find.text('高级选项');
      await tester.ensureVisible(advancedTile);
      await tester.tap(advancedTile);
      await tester.pumpAndSettle();

      final switches = tester
          .widgetList<SwitchListTile>(find.byType(SwitchListTile))
          .toList();
      expect(switches.first.value, isTrue); // 强制匹配大小写默认开启

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('batch mode splits 启用/禁用, removes 停用 chip, and exits cleanly on system back', (tester) async {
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
          active: false,
        ),
      );

      await tester.pumpWidget(wrapGlossaryPage());
      await tester.pumpAndSettle();

      // Disabled item no longer shows '停用' chip.
      expect(find.widgetWithText(Chip, '停用'), findsNothing);

      // Long-press enters batch mode.
      await tester.longPress(find.textContaining('Arya Stark'));
      await tester.pumpAndSettle();
      expect(find.text('已选 1 项'), findsOneWidget);
      expect(find.text('启用'), findsOneWidget);
      expect(find.text('禁用'), findsOneWidget);

      // System back exits batch mode cleanly.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('已选 1 项'), findsNothing);
      expect(find.text('术语库'), findsOneWidget);

      // Re-enter batch mode and disable Arya Stark.
      await tester.longPress(find.textContaining('Arya Stark'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('禁用'));
      await tester.pumpAndSettle();
      final arya = (await glossary.termsForBook('book-1')).firstWhere(
        (t) => t.source == 'Arya Stark',
      );
      expect(arya.active, isFalse);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('GlossarySettingsPage uses 默认适用本合集 switch and hides book/collection option switcher', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            glossaryRepositoryProvider.overrideWithValue(glossary),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: GlossarySettingsPage(
              bookId: 'book-1',
              collectionId: 'col-1',
              repository: glossary,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('默认适用本合集'), findsOneWidget);
      expect(find.text('本书选项'), findsNothing);
      expect(find.text('本合集选项'), findsNothing);

      final scopeSwitch = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, '默认适用本合集'),
      );
      expect(scopeSwitch.value, isFalse);

      await tester.tap(find.text('默认适用本合集'));
      await tester.pumpAndSettle();
      final saved = await glossary.getDefaults(bookId: 'book-1');
      expect(saved.scope, GlossaryScope.collection);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('GlossaryPage export dialog stays enabled at 0 terms with 保存模板/保存/复制 labels', (tester) async {
      await tester.pumpWidget(wrapGlossaryPage());
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('批量导出 / 模板'));
      await tester.pumpAndSettle();

      expect(find.text('保存模板'), findsOneWidget);
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('保存文件'), findsNothing);

      await tester.tap(find.text('CSV（兼容表格）'));
      await tester.pumpAndSettle();
      expect(find.text('复制'), findsOneWidget);
      expect(find.text('保存'), findsOneWidget);
      expect(find.text('复制文件'), findsNothing);
      expect(find.text('保存文件'), findsNothing);

      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
