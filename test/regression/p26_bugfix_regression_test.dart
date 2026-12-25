import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/word_favorites_repository.dart';
import 'package:anchor_reader/data/services/epub/epub_document_cache.dart';
import 'package:anchor_reader/data/services/epub/epub_parser_service.dart';
import 'package:anchor_reader/domain/glossary/glossary_codec.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/glossary_view_filter.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/features/glossary/glossary_page.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Collection glossary stream & duplicate visibility', () {
    late AppDatabase db;
    late NoteRepository notes;
    late GlossaryRepository glossary;
    late BookRepository books;
    late String collectionId;

    setUp(() async {
      db = AppDatabase.forTesting(NativeDatabase.memory());
      notes = NoteRepository(db);
      glossary = GlossaryRepository(db, notes);
      books = BookRepository(db);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-1',
          title: 'Book One',
          filePath: '/tmp/b1.epub',
          fileSha256: 'sha-b1',
          fileSize: 100,
          addedAt: DateTime(2026, 1, 1),
        ),
      );
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-2',
          title: 'Book Two',
          filePath: '/tmp/b2.epub',
          fileSha256: 'sha-b2',
          fileSize: 100,
          addedAt: DateTime(2026, 1, 2),
        ),
      );
      final col = await books.createCollection('冰火合集');
      collectionId = col.id;
      await books.moveBook('book-2', collectionId);
      await glossary.upsert(
        bookId: 'book-2',
        collectionId: collectionId,
        draft: const GlossaryTermDraft(
          source: 'Night King',
          target: '夜王',
          typeKey: 'character',
          typeLabel: '角色名',
          scope: GlossaryScope.collection,
        ),
      );
    });

    tearDown(() async {
      await db.close();
    });

    test('watchForBook and watchManageableForBook react immediately when book moves into collection', () async {
      final emittedActive = <List<GlossaryTerm>>[];
      final emittedManageable = <List<GlossaryTerm>>[];
      final subActive = glossary.watchForBook('book-1').listen(emittedActive.add);
      final subManageable =
          glossary.watchManageableForBook('book-1').listen(emittedManageable.add);
      addTearDown(() async {
        await subActive.cancel();
        await subManageable.cancel();
      });

      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(emittedActive.last, isEmpty);
      expect(emittedManageable.last, isEmpty);

      // Moving book-1 into the collection must switch inner watch stream.
      await books.moveBook('book-1', collectionId);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(emittedActive.last.map((t) => t.source), contains('Night King'));
      expect(
        emittedManageable.last.map((t) => t.source),
        contains('Night King'),
      );

      // Adding a book-level override hides collection duplicate in active lookup
      // while keeping both rows visible in GlossaryPage management view.
      await glossary.upsert(
        bookId: 'book-1',
        collectionId: collectionId,
        draft: const GlossaryTermDraft(
          source: 'Night King',
          target: '本书夜王',
          typeKey: 'character',
          typeLabel: '角色名',
          scope: GlossaryScope.book,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(emittedActive.last, hasLength(1));
      expect(emittedActive.last.single.target, '本书夜王');
      expect(emittedManageable.last, hasLength(2));
      expect(
        emittedManageable.last.map((t) => t.scope),
        containsAll(<GlossaryScope>[
          GlossaryScope.book,
          GlossaryScope.collection,
        ]),
      );
    });
  });

  group('Term note vs study note separation & BottomSheet editor', () {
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

    test('term note and study note are stored and edited independently', () async {
      final term = await glossary.upsert(
        bookId: 'book-1',
        draft: const GlossaryTermDraft(
          source: 'Ghost',
          target: '白灵',
          typeKey: 'character',
          typeLabel: '角色名',
          scope: GlossaryScope.book,
          note: '琼恩的冰原狼',
        ),
      );

      expect(term.note, '琼恩的冰原狼');
      expect(await notes.findForTerm(term.id), isNull);

      await notes.saveForTerm(
        termId: term.id,
        source: term.source,
        bookId: 'book-1',
        content: '个人词汇笔记',
      );

      expect(await glossary.getStudyNoteForTerm(term.id), '个人词汇笔记');
      final reloaded = (await glossary.termsForBook('book-1')).single;
      expect(reloaded.note, '琼恩的冰原狼');

      final studyNote = await notes.findForTerm(term.id);
      expect(studyNote, isNotNull);
      await notes.deleteById(studyNote!.id);
      final afterDelete = (await glossary.termsForBook('book-1')).single;
      expect(afterDelete.note, '琼恩的冰原狼');
    });

    testWidgets('BottomSheet editor supports inline note and collapses/expands advanced options', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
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
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('添加术语'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, '源词'), 'Ghost');
      await tester.enterText(find.widgetWithText(TextField, '目标译名'), '白灵');
      await tester.enterText(
        find.widgetWithText(TextField, '备注（可选）'),
        '白色冰原狼，不会吠叫',
      );
      expect(find.text('错误变体（逗号分隔）'), findsNothing);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final saved = (await glossary.termsForBook('book-1')).single;
      expect(saved.source, 'Ghost');
      expect(saved.target, '白灵');
      expect(saved.note, '白色冰原狼，不会吠叫');
      expect(await notes.listAll(), isEmpty);

      // Edit a term that has a wrong variant: Advanced Options auto-expands.
      await glossary.upsert(
        id: saved.id,
        bookId: 'book-1',
        draft: GlossaryTermDraft(
          source: saved.source,
          target: saved.target,
          typeKey: saved.typeKey,
          typeLabel: saved.typeLabel,
          scope: saved.scope,
          note: saved.note,
          variants: const ['幽灵'],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Ghost'));
      await tester.pumpAndSettle();
      expect(find.text('错误变体（逗号分隔）'), findsOneWidget);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('ChapterPaginator carryover translation & lazy image decoding', () {
    test('paginate includes carryoverTranslations for leadingCarryoverBlocks and skips sentence work on untranslated blocks', () {
      const paginator = ChapterPaginator();
      final carryHeading = EpubBlock(
        type: EpubBlockType.heading,
        text: 'Chapter Two',
      );
      final bodyBlock = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'First sentence. Second sentence.',
      );

      final pages = paginator.paginate(
        blocks: [bodyBlock],
        translations: const <int, String>{},
        leadingCarryoverBlocks: [
          PagedCarryoverBlock(
            sourceChapterIndex: 0,
            blockIndex: 4,
            block: carryHeading,
          ),
        ],
        carryoverTranslations: const <int, String>{4: '第二章'},
        styleFor: (b) => TextStyle(
          fontSize: b.type == EpubBlockType.heading ? 22 : 16,
          height: 1.5,
        ),
        translationStyle: const TextStyle(fontSize: 15, height: 1.5),
        width: 360,
        height: 600,
        gap: 8,
        indentEmFor: (_) => 0,
        paragraphSpacingFor: (_) => 10,
        interleaveSentences: true,
      );

      expect(pages, hasLength(1));
      final carryTr = pages.single.entries.where(
        (e) => e.translation && e.sourceChapterIndex == 0 && e.index == 4,
      );
      expect(carryTr, hasLength(1));
      expect(carryTr.single.text, '第二章');
      expect(
        pages.single.entries.every((e) => e.sentenceIndex == null),
        isTrue,
      );
    });

    test('EpubImageSource.lazyFromFile decodes zip only on first image read and loadReaderInteractionBundle matches setters', () async {
      final dir = await Directory.systemTemp.createTemp('anchor_lazy_zip_');
      addTearDown(() => dir.delete(recursive: true));
      final epubFile = File('${dir.path}/sample.epub');
      final archive = Archive()
        ..addFile(
          ArchiveFile('images/cover.png', 4, Uint8List.fromList([1, 2, 3, 4])),
        );
      await epubFile.writeAsBytes(ZipEncoder().encode(archive));

      final source = EpubImageSource.lazyFromFile(epubFile.path);
      expect(source.hasDecodedArchive, isFalse);

      final missing = source.read(null);
      expect(missing, isNull);
      expect(source.hasDecodedArchive, isFalse);

      final loaded = source.read('images/cover.png');
      expect(loaded, Uint8List.fromList([1, 2, 3, 4]));
      expect(source.hasDecodedArchive, isTrue);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      final repo = BookRepository(db);
      await repo.setDoubleTapAction('lookup');
      await repo.setTranslationMode('book-1', true);
      await repo.setTranslationOptions(
        const TranslationOptionsConfig(
          sentenceSplitEnabled: true,
          sentenceInterleaveDisplay: true,
          maxTermsPerSentence: 16,
          injectTermAttributes: true,
          injectTermNotes: true,
          preserveInlineFormatTags: false,
        ),
      );

      final bundle = await repo.loadReaderInteractionBundle('book-1');
      expect(bundle.preferences.doubleTapAction, 'lookup');
      expect(bundle.bookTranslationMode, isTrue);
      expect(bundle.preferences.translationOptions.maxTermsPerSentence, 16);
      expect(bundle.preferences.translationOptions.injectTermNotes, isTrue);
      expect(
        bundle.preferences.translationOptions.sentenceInterleaveDisplay,
        isTrue,
      );
    });
  });

  group('Stage A: EpubDocumentCache & Glossary groups/filter', () {
    test('EpubDocument.toJson/fromJson round-trip preserves inline formatting, blocks, and TOC', () {
      const doc = EpubDocument(
        title: 'Test EPUB',
        author: 'Author A',
        chapters: [
          EpubChapter(
            index: 0,
            title: 'Chapter 1',
            href: 'Text/ch1.xhtml',
            blocks: [
              EpubBlock(
                type: EpubBlockType.heading,
                text: 'Chapter 1',
                level: 1,
                anchor: 'top',
                centered: true,
              ),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'Hello world',
                hasExplicitIndent: true,
                indentEm: 2.0,
                inlines: [
                  EpubInline(
                    text: 'H',
                    isFirstLetter: true,
                    firstLetterBold: true,
                    firstLetterScale: 2.0,
                  ),
                  EpubInline(text: 'ello ', italic: true),
                  EpubInline(text: 'world', bold: true, underline: true),
                ],
              ),
            ],
          ),
        ],
        toc: [
          EpubTocEntry(
            title: 'Chapter 1',
            chapter: 0,
            anchor: 'top',
            depth: 0,
          ),
        ],
      );

      final roundTripped = EpubDocument.fromJson(
        jsonDecode(jsonEncode(doc.toJson())) as Map<String, dynamic>,
      );

      expect(roundTripped.title, 'Test EPUB');
      expect(roundTripped.author, 'Author A');
      expect(roundTripped.chapters, hasLength(1));
      expect(roundTripped.chapters.single.blocks, hasLength(2));
      final p = roundTripped.chapters.single.blocks[1];
      expect(p.hasExplicitIndent, isTrue);
      expect(p.indentEm, 2.0);
      expect(p.inlines, hasLength(3));
      expect(p.inlines[0].isFirstLetter, isTrue);
      expect(p.inlines[0].firstLetterBold, isTrue);
      expect(p.inlines[0].firstLetterScale, 2.0);
      expect(p.inlines[1].italic, isTrue);
      expect(p.inlines[2].bold, isTrue);
      expect(p.inlines[2].underline, isTrue);
      expect(roundTripped.toc.single.title, 'Chapter 1');
      expect(roundTripped.toc.single.anchor, 'top');
    });

    test('EpubDocumentCache hits L1/L2 and invalidates cleanly', () async {
      final dir = await Directory.systemTemp.createTemp('anchor_doc_cache_');
      addTearDown(() => dir.delete(recursive: true));
      final cacheDir = Directory('${dir.path}/cache')..createSync();
      final epubFile = File('${dir.path}/book.epub');

      final archive = Archive();
      void addStr(String path, String content) {
        final bytes = utf8.encode(content);
        archive.addFile(ArchiveFile(path, bytes.length, bytes));
      }

      addStr('mimetype', 'application/epub+zip');
      addStr(
        'META-INF/container.xml',
        '''<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''',
      );
      addStr(
        'OEBPS/content.opf',
        '''<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="uid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Cached Book</dc:title>
    <dc:creator>Writer</dc:creator>
  </metadata>
  <manifest>
    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="ch1"/></spine>
</package>''',
      );
      addStr(
        'OEBPS/ch1.xhtml',
        '''<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml">
  <body><h1>Ch 1</h1><p>Paragraph one.</p></body>
</html>''',
      );
      await epubFile.writeAsBytes(ZipEncoder().encode(archive));

      final cache1 = EpubDocumentCache(
        cacheDirectoryProvider: () async => cacheDir,
      );
      final parsed = await cache1.loadOrParse(epubFile.path, sha256Hint: 's1');
      expect(parsed.title, 'Cached Book');
      expect(cache1.containsL1ForTest(epubFile.path), isTrue);

      final l2Dir = Directory('${cacheDir.path}/epub_doc_cache');
      for (var i = 0; i < 40; i++) {
        if (await l2Dir.exists() &&
            l2Dir.listSync().where((e) => e.path.endsWith('.json')).isNotEmpty) {
          break;
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      expect(
        l2Dir.listSync().where((e) => e.path.endsWith('.json')),
        isNotEmpty,
      );

      final cache2 = EpubDocumentCache(
        cacheDirectoryProvider: () async => cacheDir,
      );
      expect(cache2.containsL1ForTest(epubFile.path), isFalse);
      final fromL2 = await cache2.loadOrParse(epubFile.path, sha256Hint: 's1');
      expect(fromL2.title, 'Cached Book');
      expect(fromL2.chapters.single.blocks.last.text, 'Paragraph one.');
      expect(cache2.containsL1ForTest(epubFile.path), isTrue);

      await cache2.invalidate(epubFile.path);
      expect(cache2.containsL1ForTest(epubFile.path), isFalse);
      expect(
        l2Dir.listSync().where((e) => e.path.endsWith('.json')),
        isEmpty,
      );
    });

    test('Glossary groupName persists in DB v10, updates in batch, codec-compatible, and excluded from prompt/fingerprint', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      final notes = NoteRepository(db);
      final glossary = GlossaryRepository(db, notes);
      final books = BookRepository(db);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'b-g',
          title: 'Book Group',
          filePath: '/tmp/bg.epub',
          fileSha256: 'sha-bg',
          fileSize: 100,
          addedAt: DateTime(2026, 1, 1),
        ),
      );
      final col = await books.createCollection('Col');
      await books.moveBook('b-g', col.id);

      final t1 = await glossary.upsert(
        bookId: 'b-g',
        collectionId: col.id,
        draft: const GlossaryTermDraft(
          source: 'Jon Snow',
          target: '琼恩·雪诺',
          typeKey: 'character',
          typeLabel: '角色名',
          groupName: '主要角色',
          scope: GlossaryScope.book,
        ),
      );
      final t2 = await glossary.upsert(
        bookId: 'b-g',
        collectionId: col.id,
        draft: const GlossaryTermDraft(
          source: 'Winterfell',
          target: '临冬城',
          typeKey: 'place',
          typeLabel: '地名',
          scope: GlossaryScope.collection,
        ),
      );

      expect(t1.groupName, '主要角色');
      expect(t2.groupName, '');
      expect(t1.promptLine().contains('主要角色'), isFalse);
      expect(t1.fingerprintJson()['groupName'], isNull);

      final updatedRows = await glossary.updateGroupMany(
        [t2.id],
        groupName: '北境地点',
      );
      expect(updatedRows, 1);

      final groups = await glossary.groupNames(
        bookId: 'b-g',
        collectionId: col.id,
      );
      expect(groups, containsAll(['主要角色', '北境地点']));

      final terms = await glossary.termsForBook('b-g');
      final groupedFilter = filterAndSortGlossaryTerms(
        terms,
        const GlossaryViewFilter(groupName: '主要角色'),
      );
      expect(groupedFilter.map((t) => t.source), ['Jon Snow']);

      await glossary.updateGroupMany([t2.id], groupName: '');
      final afterClear = await glossary.termsForBook('b-g');
      final ungrouped = filterAndSortGlossaryTerms(
        afterClear,
        const GlossaryViewFilter(groupName: glossaryUngroupedFilter),
      );
      expect(ungrouped.map((t) => t.source), ['Winterfell']);

      expect(glossaryFixedHeaders, contains('group'));
      final csv = encodeGlossaryCsv(terms);
      final imported = parseGlossaryImport(
        csv,
        defaultScope: GlossaryScope.book,
      ).entries.map((e) => e.draft).toList();
      expect(
        imported.map((d) => (d.source, d.groupName)),
        containsAll([
          ('Jon Snow', '主要角色'),
          ('Winterfell', '北境地点'),
        ]),
      );

      // Backward-compatible 9-column legacy CSV without group column
      const legacyCsv =
          'source,target,type,sourceAliases,caseSensitive,variants,note,active,scope\n'
          'Ghost,白灵,creature,,0,,direwolf,1,book,势力,史塔克\n';
      final legacyImported = parseGlossaryImport(
        legacyCsv,
        defaultScope: GlossaryScope.book,
      ).entries.map((e) => e.draft).toList();
      expect(legacyImported, hasLength(1));
      expect(legacyImported.single.groupName, '');
      expect(legacyImported.single.attributes['势力'], '史塔克');
    });

    testWidgets('GlossaryPage shows scope chip first, BottomSheet filters by group, and toggles grouped list', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final notes = NoteRepository(db);
      final glossary = GlossaryRepository(db, notes);
      final books = BookRepository(db);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-ui',
          title: 'UI Book',
          filePath: '/tmp/ui.epub',
          fileSha256: 'sha-ui',
          fileSize: 100,
          addedAt: DateTime(2026, 1, 1),
        ),
      );
      final col = await books.createCollection('UI Col');
      await books.moveBook('book-ui', col.id);

      await glossary.upsert(
        bookId: 'book-ui',
        collectionId: col.id,
        draft: const GlossaryTermDraft(
          source: 'Winterfell',
          target: '临冬城',
          typeKey: 'location',
          typeLabel: '地名',
          groupName: '北境地名',
          scope: GlossaryScope.collection,
        ),
      );
      await glossary.upsert(
        bookId: 'book-ui',
        collectionId: col.id,
        draft: const GlossaryTermDraft(
          source: 'Needle',
          target: '缝衣针',
          typeKey: 'term',
          typeLabel: '专名',
          scope: GlossaryScope.book,
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            glossaryRepositoryProvider.overrideWithValue(glossary),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: const GlossaryPage(
              bookId: 'book-ui',
              bookTitle: 'UI Book',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Quick scope bar puts 全部 -> 本合集 -> 本书 at the front.
      final allX = tester.getTopLeft(find.widgetWithText(ChoiceChip, '全部')).dx;
      final colChip = find.widgetWithText(ChoiceChip, '本合集');
      final bookChip = find.widgetWithText(ChoiceChip, '本书');
      expect(allX, lessThan(tester.getTopLeft(colChip).dx));
      expect(
        tester.getTopLeft(colChip).dx,
        lessThan(tester.getTopLeft(bookChip).dx),
      );

      // Inside a term card Wrap, scope chip ("本合集") appears before type ("地名") and group ("北境地名").
      final cardScope = find.descendant(
        of: find.byType(Card),
        matching: find.text('本合集'),
      );
      final cardType = find.descendant(
        of: find.byType(Card),
        matching: find.text('地名'),
      );
      final cardGroup = find.descendant(
        of: find.byType(Card),
        matching: find.text('北境地名'),
      );
      expect(
        tester.getTopLeft(cardScope).dx,
        lessThan(tester.getTopLeft(cardType).dx),
      );
      expect(
        tester.getTopLeft(cardType).dx,
        lessThan(tester.getTopLeft(cardGroup).dx),
      );

      // Open Filter BottomSheet and filter by group "北境地名".
      await tester.tap(find.byTooltip('筛选条件'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '北境地名'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '完成'));
      await tester.pumpAndSettle();

      expect(find.textContaining('Winterfell'), findsOneWidget);
      expect(find.textContaining('Needle'), findsNothing);
      expect(find.text('分组：北境地名'), findsOneWidget);

      // Clear filter via reset chip.
      await tester.tap(find.widgetWithText(ActionChip, '重置'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Needle'), findsOneWidget);

      // Toggle collapsible group browsing mode; "未分组" appears after named group.
      await tester.tap(find.byTooltip('按分组折叠浏览'));
      await tester.pumpAndSettle();
      expect(find.text('北境地名'), findsWidgets);
      expect(find.text('未分组'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('北境地名').first).dy,
        lessThan(tester.getTopLeft(find.text('未分组')).dy),
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    });
  });
}
