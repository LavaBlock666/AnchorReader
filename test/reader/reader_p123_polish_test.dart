import 'package:anchor_reader/app/palette.dart';
import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/word_favorites_repository.dart';
import 'package:anchor_reader/data/services/dictionary/dictionary_service.dart';
import 'package:anchor_reader/domain/reader/navigation/bookmark_target.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/navigation/reader_annotations.dart';
import 'package:anchor_reader/domain/reader/typography/reader_preferences.dart';
import 'package:anchor_reader/features/favorites/word_favorites_page.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:anchor_reader/features/reader/selection_action_bar.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('Viewport bookmark targeting', () {
    test('scroll mode picks first fully visible block, or largest coverage fraction when none is complete', () {
      // Partial block 0 at top, full block 1 & 2 visible -> picks block 1.
      final firstFull = pickScrollBookmarkItemIndex(
        const [
          ScrollVisibleItem(index: 0, leadingEdge: -0.35, trailingEdge: 0.25),
          ScrollVisibleItem(index: 1, leadingEdge: 0.26, trailingEdge: 0.62),
          ScrollVisibleItem(index: 2, leadingEdge: 0.63, trailingEdge: 1.15),
        ],
        totalBlocks: 10,
      );
      expect(firstFull, 1);

      // Two blocks partially clipped top and bottom, no complete block -> picks larger overlap.
      final largestOverlap = pickScrollBookmarkItemIndex(
        const [
          ScrollVisibleItem(index: 3, leadingEdge: -0.20, trailingEdge: 0.35), // overlap 0.35
          ScrollVisibleItem(index: 4, leadingEdge: 0.36, trailingEdge: 1.25), // overlap 0.64
        ],
        totalBlocks: 10,
      );
      expect(largestOverlap, 4);

      // Footer item index (>= totalBlocks) is ignored.
      final ignoresFooter = pickScrollBookmarkItemIndex(
        const [
          ScrollVisibleItem(index: 9, leadingEdge: -0.4, trailingEdge: 0.8),
          ScrollVisibleItem(index: 10, leadingEdge: 0.8, trailingEdge: 0.95),
        ],
        totalBlocks: 10,
      );
      expect(ignoresFooter, 9);
    });

    test('paged mode picks first complete body block, or largest fragment if all split across pages', () {
      const p0 = EpubBlock(type: EpubBlockType.paragraph, text: 'First continued fragment.');
      const p1 = EpubBlock(type: EpubBlockType.paragraph, text: 'Complete short paragraph.');
      const p2 = EpubBlock(type: EpubBlockType.paragraph, text: 'Another complete paragraph.');
      const t1 = EpubBlock(type: EpubBlockType.paragraph, text: '译文片段');

      final pageWithComplete = ChapterPage(
        firstBlock: 0,
        entries: [
          PagedEntry(block: p0, index: 0, text: p0.text, startsParagraph: false, startOffset: 20),
          PagedEntry(block: t1, index: 1, text: t1.text, translation: true),
          PagedEntry(block: p1, index: 1, text: p1.text, startsParagraph: true, startOffset: 0),
          PagedEntry(block: p2, index: 2, text: p2.text, startsParagraph: true, startOffset: 0),
        ],
      );
      expect(pickPagedBookmarkEntry(pageWithComplete)?.index, 1);

      // If entry 1 continues onto nextPage, it is NOT complete -> picks complete entry 2 instead.
      final nextPage = ChapterPage(
        firstBlock: 1,
        entries: [
          PagedEntry(block: p1, index: 1, text: 'tail', startsParagraph: false, startOffset: 24),
        ],
      );
      expect(pickPagedBookmarkEntry(pageWithComplete, nextPage: nextPage)?.index, 2);

      // If both entries are split fragments, picks longer text on page.
      final splitOnly = ChapterPage(
        firstBlock: 0,
        entries: [
          PagedEntry(block: p0, index: 0, text: 'short tail', startsParagraph: false, startOffset: 50),
          PagedEntry(block: p1, index: 1, text: 'much longer leading paragraph content occupying most of the screen', startsParagraph: true, startOffset: 0),
        ],
      );
      expect(
        pickPagedBookmarkEntry(
          splitOnly,
          nextPage: ChapterPage(
            firstBlock: 1,
            entries: [
              PagedEntry(block: p1, index: 1, text: 'rest', startsParagraph: false, startOffset: 60),
            ],
          ),
        )?.index,
        1,
      );
    });
  });

  group('Preloaded theme & Note migration detachment', () {
    test('activeThemePresetProvider resolves preloaded theme immediately before stream emits', () {
      final container = ProviderContainer(
        overrides: [
          initialReaderPreferencesProvider.overrideWithValue(
            ReaderPreferences.defaults.copyWith(themeId: 'night'),
          ),
          readerPreferencesProvider.overrideWith(
            (ref) => const Stream<ReaderPreferences>.empty(),
          ),
        ],
      );
      addTearDown(container.dispose);

      expect(container.read(activeThemePresetProvider).id, 'night');
    });

    test('NoteRepository detaches legacy highlight-linked UnifiedNotes while preserving study notes', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'b1',
          title: 'Book 1',
          author: const Value('Author'),
          filePath: '/tmp/b1.epub',
          fileSha256: 'hash-b1',
          fileSize: 100,
          addedAt: DateTime(2026, 1, 1),
        ),
      );

      final now = DateTime(2026, 6, 1);
      await db.into(db.unifiedNotes).insert(
        UnifiedNotesCompanion.insert(
          id: 'hl-note-1',
          kind: 'sentence',
          targetKey: 'highlight text',
          targetText: 'Highlight text',
          bookId: const Value('b1'),
          content: 'Reading note to detach',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.into(db.readerHighlights).insert(
        ReaderHighlightsCompanion.insert(
          id: 'hl-1',
          bookId: 'b1',
          chapter: 0,
          startBlock: 0,
          startOffset: 0,
          endBlock: 0,
          endOffset: 10,
          selectedText: 'Highlight text',
          note: const Value('Reading note to detach'),
          noteId: const Value('hl-note-1'),
          createdAt: now,
          updatedAt: now,
        ),
      );

      final noteRepo = NoteRepository(db);
      await noteRepo.saveForText(
        targetText: 'anchor',
        content: 'Study note stays',
      );
      final remaining = await noteRepo.listAll();
      expect(remaining.length, 1);
      expect(remaining.single.targetText, 'anchor');

      final highlightRow = await (db.select(db.readerHighlights)
            ..where((h) => h.id.equals('hl-1')))
          .getSingle();
      expect(highlightRow.noteId, isNull);
      expect(highlightRow.note, 'Reading note to detach');
    });
  });

  group('WordFavoritesPage overflow & HighlightActionBar UI', () {
    testWidgets('WordFavoritesPage renders very long saved text without horizontal overflow and uses renamed labels', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final noteRepo = NoteRepository(db);
      final glossaryRepo = GlossaryRepository(db, noteRepo);
      final favRepo = WordFavoritesRepository(db, noteRepo);
      final dictService = DictionaryService();
      await favRepo.add(
        'This is a very long multi-clause saved English sentence that would previously overflow a fixed unconstrained Row inside WordFavoritesPage',
        phonetic: 'very_long_phonetic_transcription_text',
        translation: '一段非常长的收藏文本释义',
      );

      tester.view.physicalSize = const Size(720, 1400);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [databaseProvider.overrideWithValue(db)],
          child: MaterialApp(
            theme: buildAnchorTheme(colors: AnchorColors.light),
            home: WordFavoritesPage(
              repository: favRepo,
              dictionaryService: dictService,
              glossaryRepository: glossaryRepo,
              noteRepository: noteRepo,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('学习笔记'), findsOneWidget);
      expect(find.text('已收藏内容'), findsOneWidget);
      expect(find.text('已收藏单词'), findsNothing);
      expect(
        find.textContaining('This is a very long multi-clause'),
        findsOneWidget,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
      dictService.dispose();
      await tester.runAsync(db.close);
    });

    testWidgets('HighlightActionBar and HighlightColorDropdown expose 复制/编辑/颜色/删除 and all 5 colors', (tester) async {
      var copied = false;
      var edited = false;
      var toggledColors = false;
      var deleted = false;
      HighlightColor? picked;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                HighlightActionBar(
                  activeColor: HighlightColor.amber,
                  colorDropdownOpen: true,
                  onCopy: () => copied = true,
                  onEdit: () => edited = true,
                  onToggleColors: () => toggledColors = true,
                  onDelete: () => deleted = true,
                ),
                HighlightColorDropdown(
                  activeColor: HighlightColor.amber,
                  onSelect: (c) => picked = c,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('复制'));
      await tester.tap(find.text('编辑'));
      await tester.tap(find.text('颜色'));
      await tester.tap(find.text('删除'));
      expect(copied, isTrue);
      expect(edited, isTrue);
      expect(toggledColors, isTrue);
      expect(deleted, isTrue);

      for (final color in HighlightColor.values) {
        expect(find.text(color.label), findsOneWidget);
      }
      await tester.tap(find.text(HighlightColor.sky.label));
      expect(picked, HighlightColor.sky);
    });
  });
}
