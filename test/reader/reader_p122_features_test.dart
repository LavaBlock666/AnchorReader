import 'dart:convert';

import 'package:anchor_reader/app/palette.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/core/widgets/compact_option_row.dart';
import 'package:anchor_reader/data/models/shelf_book.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/reader_annotation_repository.dart';
import 'package:anchor_reader/data/services/dictionary/dictionary_service.dart';
import 'package:anchor_reader/data/services/epub/epub_parser_service.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/repositories/word_favorites_repository.dart';
import 'package:anchor_reader/domain/reader/typography/block_typography.dart';
import 'package:anchor_reader/domain/reader/navigation/reader_annotations.dart';
import 'package:anchor_reader/domain/reader/typography/reader_display_config.dart';
import 'package:anchor_reader/domain/reader/typography/typography_settings.dart';
import 'package:anchor_reader/domain/theme/app_theme_config.dart';
import 'package:anchor_reader/features/reader/canvas_reader_page.dart';
import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

List<int> _buildIndentTestEpub({
  required String css,
  required String bodyXhtml,
}) {
  final archive = Archive();
  void addText(String path, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  addText('mimetype', 'application/epub+zip');
  addText(
    'META-INF/container.xml',
    '<?xml version="1.0"?>'
    '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>'
    '</container>',
  );
  addText(
    'OEBPS/content.opf',
    '<?xml version="1.0" encoding="utf-8"?>'
    '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
    '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Indent Test</dc:title></metadata>'
    '<manifest>'
    '<item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
    '<item id="css" href="style.css" media-type="text/css"/>'
    '</manifest>'
    '<spine><itemref idref="ch1"/></spine>'
    '</package>',
  );
  addText('OEBPS/style.css', css);
  addText(
    'OEBPS/ch1.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml"><head><link rel="stylesheet" href="style.css"/></head>'
    '<body>$bodyXhtml</body></html>',
  );
  return ZipEncoder().encode(archive);
}

void main() {
  group('Theme-aware covers & CompactOptionRow', () {
    test('AnchorColors brand/onBrand change across themes with large-text contrast >= 3.0', () {
      final warm = AnchorColors.fromPreset(
        appThemePresets.firstWhere((p) => p.id == 'warm'),
      );
      final green = AnchorColors.fromPreset(
        appThemePresets.firstWhere((p) => p.id == 'green'),
      );
      final night = AnchorColors.fromPreset(
        appThemePresets.firstWhere((p) => p.id == 'night'),
      );

      expect(warm.brand, isNot(green.brand));
      expect(green.brand, isNot(night.brand));
      expect(
        colorContrastRatio(warm.brand, warm.onBrand),
        greaterThanOrEqualTo(3.0),
      );
      expect(
        colorContrastRatio(green.brand, green.onBrand),
        greaterThanOrEqualTo(3.0),
      );
      expect(
        colorContrastRatio(night.brand, night.onBrand),
        greaterThanOrEqualTo(3.0),
      );
    });

    testWidgets('CompactOptionRow keeps 5 options in one row with zero checkmarks', (tester) async {
      var selected = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: SizedBox(
              width: 340,
              child: StatefulBuilder(
                builder: (context, setState) => CompactOptionRow<int>(
                  items: const [
                    CompactOptionItem(value: 0, label: '引用'),
                    CompactOptionItem(value: 1, label: '卡片'),
                    CompactOptionItem(value: 2, label: '淡底'),
                    CompactOptionItem(value: 3, label: '淡化'),
                    CompactOptionItem(value: 4, label: '高对比'),
                  ],
                  selectedValue: selected,
                  onSelected: (v) => setState(() => selected = v),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.check), findsNothing);
      final tiles = tester
          .widgetList<CompactOptionTile>(find.byType(CompactOptionTile))
          .toList();
      expect(tiles.length, 5);
      expect(tiles[0].selected, isTrue);
      expect(tiles[1].selected, isFalse);

      // All 5 tiles share the same Y center (single row).
      final ys = [
        for (final label in ['引用', '卡片', '淡底', '淡化', '高对比'])
          tester.getCenter(find.text(label)).dy,
      ];
      expect(ys.toSet().length, 1);

      await tester.tap(find.text('高对比'));
      await tester.pumpAndSettle();
      final updated = tester
          .widgetList<CompactOptionTile>(find.byType(CompactOptionTile))
          .toList();
      expect(updated[4].selected, isTrue);
      expect(updated[0].selected, isFalse);
    });
  });

  group('EPUB first-line indent CSS matching', () {
    const parser = EpubParserService();
    const followTypography = TypographySettings(
      firstLineIndentMode: FirstLineIndentMode.followBook,
      firstLineIndentFallbackEm: 1.5,
    );

    test('h1 + p { text-indent: 0 } keeps first paragraph unindented while later p indents', () async {
      final bytes = _buildIndentTestEpub(
        css: 'p { text-indent: 1.5em; } h1 + p { text-indent: 0; }',
        bodyXhtml:
            '<h1>Chapter 1</h1><p>First paragraph.</p><p>Second paragraph.</p>',
      );
      final doc = await parser.parseBytes(bytes);
      final blocks = doc.chapters.single.blocks;
      expect(blocks.length, 3);
      expect(resolveBlockIndentEm(blocks[1], followTypography), 0.0);
      expect(resolveBlockIndentEm(blocks[2], followTypography), 1.5);
    });

    test('p + p { text-indent: 1.5em } leaves first paragraph at 0 without fallback indent', () async {
      final bytes = _buildIndentTestEpub(
        css: 'p + p { text-indent: 1.5em; }',
        bodyXhtml: '<h1>Chapter 1</h1><p>Lead paragraph.</p><p>Next paragraph.</p>',
      );
      final doc = await parser.parseBytes(bytes);
      final blocks = doc.chapters.single.blocks;
      expect(resolveBlockIndentEm(blocks[1], followTypography), 0.0);
      expect(resolveBlockIndentEm(blocks[2], followTypography), 1.5);
    });

    test('p:first-of-type { text-indent: 0 } overrides general p indent', () async {
      final bytes = _buildIndentTestEpub(
        css: 'p { text-indent: 2em; } div > p:first-of-type { text-indent: 0; }',
        bodyXhtml: '<div><h2>Title</h2><p>First</p><p>Second</p></div>',
      );
      final doc = await parser.parseBytes(bytes);
      final blocks = doc.chapters.single.blocks;
      expect(resolveBlockIndentEm(blocks[1], followTypography), 0.0);
      expect(resolveBlockIndentEm(blocks[2], followTypography), 2.0);
    });

    test('EPUB with no text-indent CSS anywhere keeps fallback indent', () async {
      final bytes = _buildIndentTestEpub(
        css: 'p { margin: 0; }',
        bodyXhtml: '<p>Plain paragraph</p>',
      );
      final doc = await parser.parseBytes(bytes);
      final block = doc.chapters.single.blocks.single;
      expect(block.hasExplicitIndent, isFalse);
      expect(resolveBlockIndentEm(block, followTypography), 1.5);
    });
  });

  group('Display config & Annotation repositories', () {
    test('BookRepository persists statusBarMode, topInfoPlacement, bottomInfoLayout, scrollInfoMode', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = BookRepository(db);
      addTearDown(db.close);

      await repo.setStatusBarMode(StatusBarMode.builtIn);
      await repo.setTopInfoPlacement(TopInfoPlacement.hidden);
      await repo.setBottomInfoLayout(BottomInfoLayout.splitEdges);
      await repo.setScrollInfoMode(ScrollInfoMode.floatingLeft);

      final prefs = await repo.getReaderPreferences();
      expect(prefs.statusBarMode, StatusBarMode.builtIn);
      expect(prefs.topInfoPlacement, TopInfoPlacement.hidden);
      expect(prefs.bottomInfoLayout, BottomInfoLayout.splitEdges);
      expect(prefs.scrollInfoMode, ScrollInfoMode.floatingLeft);
      expect(prefs.showTopInfo, isFalse);
      expect(prefs.showBottomInfo, isTrue);

      // Legacy removed enum ids fall back cleanly.
      expect(BottomInfoLayout.fromId('separator_centered'), BottomInfoLayout.centered);
      expect(TopInfoPlacement.fromId('built_in_bar'), TopInfoPlacement.pageTop);
    });

    test('ReaderAnnotationRepository stores reading notes in-book only and separates from UnifiedNotes', () async {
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

      final annRepo = ReaderAnnotationRepository(db);
      final noteRepo = NoteRepository(db);
      final customTime = DateTime(2025, 5, 1, 14, 30);

      final hl = await annRepo.createHighlight(
        bookId: 'b1',
        chapter: 0,
        startBlock: 2,
        startOffset: 3,
        endBlock: 2,
        endOffset: 15,
        selectedText: 'Shadow line',
        note: 'Initial note',
        chapterTitle: 'Ch 1',
      );
      expect(hl.color, HighlightColor.amber);
      expect(hl.noteId, isNull);
      expect(await noteRepo.listAll(bookId: 'b1'), isEmpty);

      await annRepo.updateHighlightColor(hl.id, HighlightColor.mint);
      await annRepo.updateHighlightNote(
        hl.id,
        'Updated note',
        timestamp: customTime,
      );
      final reloaded = (await annRepo.listHighlightsForBook('b1')).single;
      expect(reloaded.color, HighlightColor.mint);
      expect(reloaded.note, 'Updated note');
      expect(reloaded.updatedAt, customTime);
      expect(await noteRepo.listAll(bookId: 'b1'), isEmpty);

      await annRepo.deleteHighlight(hl.id);
      expect(await annRepo.listHighlightsForBook('b1'), isEmpty);
      expect(await noteRepo.listAll(bookId: 'b1'), isEmpty);

      final bm = await annRepo.addBookmark(
        bookId: 'b1',
        chapter: 0,
        block: 4,
        chapterTitle: 'Ch 1',
        excerpt: 'Some text here',
        progress: 0.4,
      );
      final list = await annRepo.listBookmarksForBook('b1');
      expect(list.length, 1);
      expect(
        ReaderAnnotationRepository.findMatchingBookmark(
          list,
          chapter: 0,
          minBlock: 3,
          maxBlock: 5,
        )?.id,
        bm.id,
      );
      await annRepo.deleteBookmark(bm.id);
      expect(await annRepo.listBookmarksForBook('b1'), isEmpty);
    });
  });

  group('Reader toolbar & drawer smoke test', () {
    testWidgets('CanvasReaderPage shows bookmark icon top-right and settings icon in bottom bar', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final bookRepo = BookRepository(db);
      final noteRepo = NoteRepository(db);
      final glossaryRepo = GlossaryRepository(db, noteRepo);
      final favRepo = WordFavoritesRepository(db, noteRepo);
      final trRepo = TranslationRepository(db);
      final annRepo = ReaderAnnotationRepository(db);
      final modelManager = ModelManager(db);
      final engine = LlamaTranslationEngine();
      final trService = TranslationService(
        modelManager: modelManager,
        glossary: glossaryRepo,
        translations: trRepo,
        engine: engine,
      );
      final dictService = DictionaryService();

      final book = ShelfBook(
        id: 'missing-book',
        title: 'Test Book',
        author: 'Author',
        filePath: '/tmp/nonexistent_p122_test.epub',
        sha256: 'abc',
        sizeBytes: 10,
        addedAt: DateTime(2026, 1, 1),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: CanvasReaderPage(
            book: book,
            repository: bookRepo,
            translationService: trService,
            dictionaryService: dictService,
            favoritesRepository: favRepo,
            glossaryRepository: glossaryRepo,
            annotationRepository: annRepo,
            initialFontSize: 18,
            initialVerticalScroll: false,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // Top-right actions should no longer contain Icons.tune; it has bookmark_border instead.
      expect(find.byIcon(Icons.tune), findsNothing);
      expect(find.byIcon(Icons.bookmark_border), findsOneWidget);
      // Bottom bar 2nd icon matches home tab settings icon.
      expect(find.byIcon(Icons.settings_outlined), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 4));
      trService.dispose();
      engine.dispose();
      dictService.dispose();
      await tester.runAsync(db.close);
    });
  });
}
