import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/reader_annotation_repository.dart';
import 'package:anchor_reader/domain/reader/navigation/annotation_remap.dart';
import 'package:anchor_reader/domain/reader/navigation/book_search.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/navigation/reader_annotations.dart';
import 'package:anchor_reader/domain/reader/typography/reader_preferences.dart';
import 'package:anchor_reader/domain/reader/typography/typography_settings.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

EpubBlock _p(String text, {String? anchor}) => EpubBlock(
  type: EpubBlockType.paragraph,
  text: text,
  anchor: anchor,
);

EpubDocument _multiXhtmlLogicalDoc() => EpubDocument(
  title: 'Logical Book',
  author: 'Author',
  chapters: [
    EpubChapter(
      index: 0,
      href: 'ch1.xhtml',
      title: 'Part 1A',
      blocks: [
        _p('Opening line.', anchor: 'c1'),
        _p('First paragraph text.'),
      ],
    ),
    EpubChapter(
      index: 1,
      href: 'ch1b.xhtml',
      title: 'Physical 1B',
      blocks: [
        _p('Continuation paragraph inside logical chapter one.'),
      ],
    ),
    EpubChapter(
      index: 2,
      href: 'ch2.xhtml',
      title: 'Part 2',
      blocks: [
        _p('Chapter two starts here.', anchor: 'c2'),
        _p('Unique alpha phrase inside chapter two.'),
      ],
    ),
  ],
  toc: const [
    EpubTocEntry(title: 'Logical Chapter One', chapter: 0, anchor: 'c1'),
    EpubTocEntry(title: 'Logical Chapter Two', chapter: 2, anchor: 'c2'),
  ],
);

void main() {
  group('P3.1 logical chapter resolution & annotation remapping', () {
    test('resolves logical TOC chapter across multiple XHTML files and single-XHTML anchors', () {
      final multiDoc = _multiXhtmlLogicalDoc();
      expect(
        resolveLogicalChapterTitleForLocation(multiDoc, 0, 0),
        'Logical Chapter One',
      );
      expect(
        resolveLogicalChapterTitleForLocation(multiDoc, 1, 0),
        'Logical Chapter One',
      );
      expect(
        resolveLogicalChapterTitleForLocation(multiDoc, 2, 1),
        'Logical Chapter Two',
      );
      expect(logicalTocSortKey(multiDoc, 0, 1), 0);
      expect(logicalTocSortKey(multiDoc, 1, 0), 0);
      expect(logicalTocSortKey(multiDoc, 2, 0), 1);

      final singleXhtml = EpubDocument(
        title: 'Single XHTML',
        author: 'A',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'all.xhtml',
            title: 'Whole Book',
            blocks: [
              _p('Prologue', anchor: 'p0'),
              _p('Prologue body.'),
              _p('Chapter One', anchor: 'c1'),
              _p('Chapter One body.'),
            ],
          ),
        ],
        toc: const [
          EpubTocEntry(title: 'Prologue', chapter: 0, anchor: 'p0'),
          EpubTocEntry(title: 'Chapter One', chapter: 0, anchor: 'c1'),
        ],
      );
      expect(resolveLogicalChapterTitleForLocation(singleXhtml, 0, 1), 'Prologue');
      expect(
        resolveLogicalChapterTitleForLocation(singleXhtml, 0, 3),
        'Chapter One',
      );
      expect(logicalTocSortKey(singleXhtml, 0, 1), 0);
      expect(logicalTocSortKey(singleXhtml, 0, 3), 1);
    });

    test('locateTextAnchorInChapter and resolveHighlightRange handle merged, split, and duplicate text', () {
      final mergedDoc = EpubDocument(
        title: 'Merged',
        author: 'A',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'c0.xhtml',
            title: 'Ch 0',
            blocks: [
              _p('Header line.'),
              _p('First part merged with the target quote here.'),
              _p('Trailing echo: target quote here.'),
            ],
          ),
        ],
        toc: const [EpubTocEntry(title: 'Ch 0', chapter: 0)],
      );

      final drifted = TextHighlight(
        id: 'h1',
        bookId: 'b1',
        chapter: 0,
        startBlock: 2,
        startOffset: 0,
        endBlock: 2,
        endOffset: 17,
        selectedText: 'target quote here',
        note: 'important',
        color: HighlightColor.mint,
        createdAt: DateTime(2026, 12, 1),
        updatedAt: DateTime(2026, 12, 1),
      );
      // Block 2 starts with "Trailing echo: ", so offset 0 doesn't match and
      // anchor search relocates to the nearest match inside block 2 at offset 15.
      final resolved = resolveHighlightRange(mergedDoc, drifted);
      expect(resolved, isNotNull);
      expect(resolved!.relocated, isTrue);
      expect(resolved.startBlock, 2);
      expect(resolved.startOffset, 15);
      expect(resolved.endOffset, 32);

      // Split across two blocks should match via whitespace-normalized stream.
      final splitBlocks = [
        _p('She walked slowly through'),
        _p('the quiet misty forest.'),
      ];
      final crossSplit = locateTextAnchorInChapter(
        splitBlocks,
        chapter: 0,
        query: 'slowly through the quiet',
        preferredBlock: 0,
      );
      expect(crossSplit, isNotNull);
      expect(crossSplit!.startBlock, 0);
      expect(crossSplit.startOffset, 11);
      expect(crossSplit.endBlock, 1);
      expect(crossSplit.endOffset, 9);
    });

    test('resolveBookmarkLocation relocates drifted bookmark by excerpt', () {
      final doc = EpubDocument(
        title: 'Bookmarks',
        author: 'A',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'c0.xhtml',
            title: 'Ch 0',
            blocks: [
              _p('Intro text.'),
              _p('Stars shone over the ridge before dawn.'),
            ],
          ),
        ],
        toc: const [EpubTocEntry(title: 'Ch 0', chapter: 0)],
      );
      final drifted = ReaderBookmark(
        id: 'bm1',
        bookId: 'b1',
        chapter: 0,
        block: 0,
        offset: 0,
        chapterTitle: 'Old Title',
        excerpt: 'Stars shone over the ridge',
        progress: 0.2,
        createdAt: DateTime(2026, 12, 1),
      );
      final loc = resolveBookmarkLocation(doc, drifted);
      expect(loc.relocated, isTrue);
      expect(loc.chapter, 0);
      expect(loc.block, 1);
      expect(loc.offset, 0);
    });

    test('computeAnnotationRemapUpdates + batch DB updates preserve notes/timestamps after manual merge', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = ReaderAnnotationRepository(db);
      final t0 = DateTime(2026, 12, 10, 9, 0);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'b1',
          title: 'Test Book',
          filePath: '/tmp/test.epub',
          fileSha256: 'sha-p31-1',
          fileSize: 100,
          addedAt: t0,
        ),
      );

      final oldDoc = EpubDocument(
        title: 'Test Book',
        author: 'A',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'c0.xhtml',
            title: 'Physical 0',
            blocks: [
              _p('Title block', anchor: 't0'),
              _p('First half of sentence,'),
              _p('second half with golden quote.'),
              _p('Following paragraph stays intact.'),
            ],
          ),
        ],
        toc: const [EpubTocEntry(title: 'Logical One', chapter: 0, anchor: 't0')],
      );

      // Manual merge of block 1 and block 2 -> block 3 shifts to index 2.
      final newDoc = EpubDocument(
        title: 'Test Book',
        author: 'A',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'c0.xhtml',
            title: 'Physical 0',
            blocks: [
              _p('Title block', anchor: 't0'),
              _p('First half of sentence, second half with golden quote.'),
              _p('Following paragraph stays intact.'),
            ],
          ),
        ],
        toc: const [EpubTocEntry(title: 'Logical One', chapter: 0, anchor: 't0')],
      );

      final hMerged = await repo.createHighlight(
        bookId: 'b1',
        chapter: 0,
        startBlock: 2,
        startOffset: 17,
        endBlock: 2,
        endOffset: 29,
        selectedText: 'golden quote',
        note: 'keep this note',
        color: HighlightColor.sky,
        chapterTitle: 'Physical 0',
        timestamp: t0,
      );
      final hShifted = await repo.createHighlight(
        bookId: 'b1',
        chapter: 0,
        startBlock: 3,
        startOffset: 10,
        endBlock: 3,
        endOffset: 19,
        selectedText: 'paragraph',
        note: 'shifted note',
        color: HighlightColor.rose,
        chapterTitle: 'Physical 0',
        timestamp: t0,
      );
      final bmShifted = await repo.addBookmark(
        bookId: 'b1',
        chapter: 0,
        block: 3,
        offset: 0,
        chapterTitle: 'Physical 0',
        excerpt: 'Following paragraph',
        progress: 0.5,
      );

      final updates = computeAnnotationRemapUpdates(
        oldDoc: oldDoc,
        newDoc: newDoc,
        highlights: [hMerged, hShifted],
        bookmarks: [bmShifted],
      );
      expect(updates.highlightUpdates, hasLength(2));
      expect(updates.bookmarkUpdates, hasLength(1));

      await repo.batchUpdateHighlightAnchors(updates.highlightUpdates);
      await repo.batchUpdateBookmarkAnchors(updates.bookmarkUpdates);

      final savedHighlights = await repo.listHighlightsForBook('b1');
      final savedMerged = savedHighlights.firstWhere((h) => h.id == hMerged.id);
      expect(savedMerged.startBlock, 1);
      expect(savedMerged.startOffset, 41);
      expect(savedMerged.endBlock, 1);
      expect(savedMerged.endOffset, 53);
      expect(savedMerged.note, 'keep this note');
      expect(savedMerged.chapterTitle, 'Logical One');
      expect(savedMerged.updatedAt.millisecondsSinceEpoch, t0.millisecondsSinceEpoch);

      final savedShifted =
          savedHighlights.firstWhere((h) => h.id == hShifted.id);
      expect(savedShifted.startBlock, 2);
      expect(savedShifted.startOffset, 10);
      expect(savedShifted.endBlock, 2);
      expect(savedShifted.endOffset, 19);
      expect(savedShifted.chapterTitle, 'Logical One');

      final savedBookmark = (await repo.listBookmarksForBook('b1')).single;
      expect(savedBookmark.block, 2);
      expect(savedBookmark.chapterTitle, 'Logical One');
    });
  });

  group('P3.1 nearest search match & default highlight color', () {
    test('findNearestSearchMatchIndex picks closest match bidirectionally and breaks ties forward', () {
      const starts = [0, 10, 20];
      const matches = [
        BookSearchMatch(
          chapter: 0,
          block: 1,
          cellIndex: 0,
          start: 5,
          end: 9,
          chapterTitle: 'C0',
          snippet: 'a',
          snippetMatchStart: 0,
          snippetMatchEnd: 1,
        ),
        BookSearchMatch(
          chapter: 0,
          block: 5,
          cellIndex: 0,
          start: 2,
          end: 6,
          chapterTitle: 'C0',
          snippet: 'b',
          snippetMatchStart: 0,
          snippetMatchEnd: 1,
        ),
        BookSearchMatch(
          chapter: 0,
          block: 5,
          cellIndex: 0,
          start: 20,
          end: 24,
          chapterTitle: 'C0',
          snippet: 'c',
          snippetMatchStart: 0,
          snippetMatchEnd: 1,
        ),
        BookSearchMatch(
          chapter: 1,
          block: 2,
          cellIndex: 0,
          start: 4,
          end: 8,
          chapterTitle: 'C1',
          snippet: 'd',
          snippetMatchStart: 0,
          snippetMatchEnd: 1,
        ),
      ];

      expect(
        findNearestSearchMatchIndex(
          matches: const [],
          chapterStarts: starts,
          currentChapter: 0,
          currentBlock: 0,
        ),
        -1,
      );
      // Equal block distance to blk1 (2) and blk5 (2) -> breaks tie forward to blk5.
      expect(
        findNearestSearchMatchIndex(
          matches: matches,
          chapterStarts: starts,
          currentChapter: 0,
          currentBlock: 3,
        ),
        1,
      );
      // Inside blk5 at offset 11: equal offset distance (9) to 2 and 20 -> forward (20).
      expect(
        findNearestSearchMatchIndex(
          matches: matches,
          chapterStarts: starts,
          currentChapter: 0,
          currentBlock: 5,
          currentOffset: 11,
        ),
        2,
      );
      // Inside blk5 at offset 8: closer to 2 (6) than 20 (12).
      expect(
        findNearestSearchMatchIndex(
          matches: matches,
          chapterStarts: starts,
          currentChapter: 0,
          currentBlock: 5,
          currentOffset: 8,
        ),
        1,
      );
      // At blk6: backward to blk5 (dist 1) beats forward to ch1 blk2 (global 12, dist 6).
      expect(
        findNearestSearchMatchIndex(
          matches: matches,
          chapterStarts: starts,
          currentChapter: 0,
          currentBlock: 6,
        ),
        1,
      );
    });

    test('ReaderPreferences & BookRepository persist default highlight color with safe fallback', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = BookRepository(db);

      expect(ReaderPreferences.defaults.defaultHighlightColor, HighlightColor.amber);
      expect(await repo.getDefaultHighlightColor(), HighlightColor.amber);
      expect(
        ReaderPreferences.fromSettingsMap(const {
          ReaderPreferences.defaultHighlightColorKey: 'invalid_color',
        }).defaultHighlightColor,
        HighlightColor.amber,
      );

      await repo.setDefaultHighlightColor(HighlightColor.lavender);
      expect(await repo.getDefaultHighlightColor(), HighlightColor.lavender);
      expect(
        (await repo.getReaderPreferences()).defaultHighlightColor,
        HighlightColor.lavender,
      );
      expect(
        (await repo.watchReaderPreferences().first).defaultHighlightColor,
        HighlightColor.lavender,
      );
    });

    testWidgets('ReaderReadingSettingsSection renders 5 default highlight color swatches and triggers callback', (tester) async {
      HighlightColor selected = HighlightColor.amber;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: StatefulBuilder(
                builder: (context, setState) => ReaderReadingSettingsSection(
                  themeId: 'paper',
                  onThemeChanged: (_) {},
                  typography: TypographySettings.defaults,
                  onTypographyChanged: (_) {},
                  fontSize: 18,
                  onFontSizeChanged: (_) {},
                  brightness: -1,
                  onBrightnessChanged: (_) {},
                  verticalScroll: false,
                  onVerticalScrollChanged: (_) {},
                  volumePaging: true,
                  onVolumePagingChanged: (_) {},
                  edgePaging: true,
                  onEdgePagingChanged: (_) {},
                  edgeLeftNext: false,
                  onEdgeLeftNextChanged: (_) {},
                  toolbarHideSeconds: 3,
                  onToolbarHideSecondsChanged: (_) {},
                  defaultHighlightColor: selected,
                  onDefaultHighlightColorChanged: (c) =>
                      setState(() => selected = c),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('默认高亮颜色'), findsOneWidget);
      for (final color in HighlightColor.values) {
        expect(
          find.byKey(ValueKey<String>('default_highlight_color_${color.id}')),
          findsOneWidget,
        );
      }
      final mintFinder = find.byKey(
        const ValueKey<String>('default_highlight_color_mint'),
      );
      await tester.ensureVisible(mintFinder);
      await tester.pumpAndSettle();
      await tester.tap(mintFinder);
      await tester.pumpAndSettle();
      expect(selected, HighlightColor.mint);
    });
  });
}
