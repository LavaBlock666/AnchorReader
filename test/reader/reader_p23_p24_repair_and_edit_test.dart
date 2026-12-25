import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/models/shelf_book.dart';
import 'package:anchor_reader/data/repositories/book_edit_overlay_store.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/services/epub/epub_parser_service.dart';
import 'package:anchor_reader/data/services/epub/epub_patch_exporter.dart';
import 'package:anchor_reader/domain/reader/epub/book_edit_overlay.dart';
import 'package:anchor_reader/domain/reader/epub/editor_chapters.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/epub/paragraph_repair.dart';
import 'package:anchor_reader/features/reader/paragraph_editor_page.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Uint8List _buildSamplePatchableEpub() {
  final archive = Archive();
  void addText(String path, String content, {bool compress = true}) {
    final bytes = utf8.encode(content);
    archive.addFile(
      compress
          ? ArchiveFile(path, bytes.length, bytes)
          : ArchiveFile.noCompress(path, bytes.length, bytes),
    );
  }

  addText('mimetype', 'application/epub+zip', compress: false);
  addText(
    'META-INF/container.xml',
    '<?xml version="1.0"?>'
    '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>'
    '</container>',
  );
  addText('OEBPS/style.css', 'p { text-indent: 1.5em; }');
  addText(
    'OEBPS/ch1.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter 1</title>'
    '<link rel="stylesheet" href="style.css"/></head><body>'
    '<h1>Chapter 1</h1>'
    '<p id="p1">The river faded in front of <i>Frostpaw</i></p>'
    '<p id="p2">and she saw dark shadows moving.</p>'
    '<p>Second paragraph remains untouched.</p>'
    '</body></html>',
  );
  addText(
    'OEBPS/ch2.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
    '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>Chapter 2</title>'
    '<link rel="stylesheet" href="style.css"/></head><body>'
    '<h1>Chapter 2</h1>'
    '<p>Unmodified chapter text.</p>'
    '</body></html>',
  );
  addText(
    'OEBPS/content.opf',
    '<?xml version="1.0" encoding="utf-8"?>'
    '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
    '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Patch Spec</dc:title></metadata>'
    '<manifest>'
    '<item id="css" href="style.css" media-type="text/css"/>'
    '<item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
    '<item id="ch2" href="ch2.xhtml" media-type="application/xhtml+xml"/>'
    '</manifest>'
    '<spine><itemref idref="ch1"/><itemref idref="ch2"/></spine>'
    '</package>',
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  const parser = EpubParserService();

  group('P2.3 Heuristic broken-paragraph repair', () {
    test('merges lowercase continuation, hyphenated break & unclosed quote while obeying guardrails', () {
      const blocks = [
        // 0 + 1: non-terminal lowercase break (italic preserved, anchors merged)
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'Harelight had been teaching her near the',
          anchor: 'a1',
          inlines: [
            EpubInline(text: 'Harelight had been '),
            EpubInline(text: 'teaching', italic: true),
            EpubInline(text: ' her near the'),
          ],
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'edge of the gorge.',
          anchor: 'a2',
          inlines: [EpubInline(text: 'edge of the gorge.')],
        ),
        // 2 + 3: cross-paragraph hyphen break
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'She stared into the dark-',
          inlines: [EpubInline(text: 'She stared into the dark-')],
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'ness beyond the pines.',
          inlines: [EpubInline(text: 'ness beyond the pines.')],
        ),
        // 4 + 5: unclosed quote continuation (next doesn't start with “ and contains ”)
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: '“Keep watch carefully.',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'Stop any cat who comes.”',
        ),
        // 6 + 7: standard multi-paragraph monologue (next starts with “) -> NEVER merge
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: '“We must leave tonight.',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: '“Bring all the kits before dawn.”',
        ),
        // 8 + 9: interrupted dialogue ending in —” followed by capitalized narration -> NEVER merge
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: '“If you only understood—”',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'Alderheart turned away.',
        ),
        // 10 + 11: scene-break marginTopEm >= 0.8 -> NEVER merge
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'Something incomplete in the wind',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'after the break.',
          marginTopEm: 1.2,
        ),
      ];

      final res = EpubParagraphRepairPass.repairChapterBlocks(blocks);
      expect(res.mergedCount, 3);
      expect(res.blocks[0].text, 'Harelight had been teaching her near the edge of the gorge.');
      expect(res.blocks[0].inlines.map((i) => i.text).join(), res.blocks[0].text);
      expect(res.blocks[0].hasAnchor('a1'), isTrue);
      expect(res.blocks[0].hasAnchor('a2'), isTrue);
      expect(res.blocks[0].inlines.any((i) => i.italic && i.text == 'teaching'), isTrue);

      expect(res.blocks[1].text, 'She stared into the darkness beyond the pines.');
      expect(res.blocks[2].text, '“Keep watch carefully. Stop any cat who comes.”');
      // 3 monologues/guardrailed pairs stayed unmerged (6 blocks left after the 3 merged blocks)
      expect(res.blocks.length, 9);
    });

    test('real Thunder repairs >= 40 broken paragraphs while Shadow & StormClan stay clean', () async {
      final thunderFile = File(
        r'D:\lib\~Warriors\Main Edition\M-8 A Starless Clan\8-4 Thunder.epub',
      );
      if (thunderFile.existsSync()) {
        final thunderDoc = await parser.parseFileInIsolate(thunderFile.path);
        final res = EpubParagraphRepairPass.repairDocument(thunderDoc);
        expect(res.mergedCount, greaterThanOrEqualTo(40));
        for (final ch in res.chapters) {
          for (final b in ch.blocks) {
            if (b.inlines.isNotEmpty) {
              expect(b.inlines.map((i) => i.text).join(), b.text);
            }
          }
        }
      }

      final shadowFile = File(
        r'D:\lib\~Warriors\Main Edition\M-8 A Starless Clan\8-3 Shadow.epub',
      );
      if (shadowFile.existsSync()) {
        final shadowDoc = await parser.parseFileInIsolate(shadowFile.path);
        final res = EpubParagraphRepairPass.repairDocument(shadowDoc);
        expect(res.mergedCount, lessThanOrEqualTo(3));
      }

      final stormFile = File(
        r"D:\lib\~Warriors\Special Edition\SE-18 StormClan's Folly.epub",
      );
      if (stormFile.existsSync()) {
        final stormDoc = await parser.parseFileInIsolate(stormFile.path);
        final res = EpubParagraphRepairPass.repairDocument(stormDoc);
        expect(res.mergedCount, lessThanOrEqualTo(3));
      }
    });
  });

  group('P2.4 Split/Edit primitives, BookEditOverlay & EpubPatchExporter', () {
    test('splitParagraphBlock, findRecommendedSplitOffsets & editParagraphBlockText preserve inlines and anchors', () {
      const block = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'First sentence! Second italic part.',
        anchor: 'keep-me',
        inlines: [
          EpubInline(text: 'First sentence! '),
          EpubInline(text: 'Second ', italic: true),
          EpubInline(text: 'italic part.'),
        ],
      );
      final offsets = findRecommendedSplitOffsets(block.text);
      expect(offsets, [15]);

      final split = splitParagraphBlock(block, offsets.single);
      expect(split.first.text, 'First sentence!');
      expect(split.first.anchor, 'keep-me');
      expect(split.second.text, 'Second italic part.');
      expect(split.second.anchor, isNull);
      expect(split.second.inlines.first.italic, isTrue);
      expect(split.second.inlines.map((i) => i.text).join(), split.second.text);

      final edited = editParagraphBlockText(split.second, 'Updated line.');
      expect(edited.text, 'Updated line.');
      expect(edited.inlines.single.text, 'Updated line.');
    });

    test('BookEditOverlay & BookEditOverlayStore round-trip and applyToDocument', () async {
      final tmp = await Directory.systemTemp.createTemp('anchor_overlay_test_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      final store = BookEditOverlayStore(directoryBuilder: () async => tmp);

      final overlay = BookEditOverlay(
        bookId: 'book-42',
        updatedAt: DateTime.utc(2026, 12, 14, 19),
        chapterBlocks: {
          0: [
            const EpubBlock(
              type: EpubBlockType.paragraph,
              text: 'Edited paragraph text.',
              anchor: 'p1',
              anchors: ['p1', 'p2'],
              inlines: [EpubInline(text: 'Edited paragraph text.', italic: true)],
            ),
          ],
        },
      );
      await store.save(overlay);
      final loaded = await store.load('book-42');
      expect(loaded, isNotNull);
      expect(loaded!.chapterBlocks[0]!.single.text, 'Edited paragraph text.');
      expect(loaded.chapterBlocks[0]!.single.anchors, ['p1', 'p2']);

      const origDoc = EpubDocument(
        title: 'Test',
        author: 'A',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'ch1.xhtml',
            title: 'Ch 1',
            blocks: [EpubBlock(type: EpubBlockType.paragraph, text: 'Raw')],
          ),
        ],
        toc: [],
      );
      final applied = loaded.applyToDocument(origDoc);
      expect(applied.chapters.single.blocks.single.text, 'Edited paragraph text.');

      await store.delete('book-42');
      expect(await store.load('book-42'), isNull);
    });

    test('EpubPatchExporter produces EPUB-compliant ZIP with uncompressed mimetype and re-parses edited chapter cleanly', () async {
      final origBytes = _buildSamplePatchableEpub();
      final origDoc = await parser.parseBytes(origBytes);
      final ch0 = origDoc.chapters[0].blocks;
      // Merge block 1 & block 2 inside ch0 (keep heading at 0, untouched para at 3)
      final mergedBlock = mergeTwoParagraphBlocks(ch0[1], ch0[2]);
      final patchedBytes = EpubPatchExporter.patchEpubBytes(
        originalEpubBytes: origBytes,
        originalDoc: origDoc,
        modifiedChapters: {
          0: [ch0[0], mergedBlock, ch0[3]],
        },
      );

      final patchedArchive = ZipDecoder().decodeBytes(patchedBytes);
      expect(patchedArchive.files.first.name, 'mimetype');
      // Verify EPUB OCF uncompressed first-entry requirement: local header method == 0 (STORED)
      expect(patchedBytes[8], 0);
      expect(patchedBytes[9], 0);
      expect(
        utf8.decode(patchedArchive.files.first.content),
        'application/epub+zip',
      );

      // Untouched chapter & CSS stay byte-identical
      final origArchive = ZipDecoder().decodeBytes(origBytes);
      expect(
        patchedArchive.findFile('OEBPS/style.css')!.content,
        origArchive.findFile('OEBPS/style.css')!.content,
      );
      expect(
        patchedArchive.findFile('OEBPS/ch2.xhtml')!.content,
        origArchive.findFile('OEBPS/ch2.xhtml')!.content,
      );

      // Re-parse patched EPUB via EpubParserService
      final reparsed = await parser.parseBytes(patchedBytes);
      final reparsedCh0 = reparsed.chapters[0].blocks;
      expect(reparsedCh0.length, 3);
      expect(
        reparsedCh0[1].text,
        'The river faded in front of Frostpaw and she saw dark shadows moving.',
      );
      expect(reparsedCh0[1].hasAnchor('p1'), isTrue);
      expect(reparsedCh0[1].hasAnchor('p2'), isTrue);
      expect(
        reparsedCh0[1].inlines.any((i) => i.italic && i.text == 'Frostpaw'),
        isTrue,
      );
    });
  });

  group('P2.4 Advanced mode & ParagraphEditorPage widget', () {
    test('ReaderPreferences.advancedMode & per-book repair persist cleanly', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = BookRepository(db);
      addTearDown(db.close);

      expect((await repo.getReaderPreferences()).advancedMode, isFalse);
      await repo.setAdvancedMode(true);
      expect((await repo.getReaderPreferences()).advancedMode, isTrue);

      expect(await repo.getBookParagraphRepair('b1'), isFalse);
      await repo.setBookParagraphRepair('b1', true);
      expect(await repo.getBookParagraphRepair('b1'), isTrue);
    });

    testWidgets('ParagraphEditorPage merges paragraphs, supports undo/redo & saves overlay', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = BookRepository(db);
      final tmp = Directory.systemTemp.createTempSync('anchor_ed_widget_');
      addTearDown(() async {
        await tester.runAsync(() => db.close());
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final store = BookEditOverlayStore(directoryBuilder: () async => tmp);

      const doc = EpubDocument(
        title: 'Editor Book',
        author: 'Tester',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'ch1.xhtml',
            title: 'Chapter 1',
            blocks: [
              EpubBlock(type: EpubBlockType.heading, text: 'Chapter 1'),
              EpubBlock(type: EpubBlockType.paragraph, text: 'Broken first half'),
              EpubBlock(type: EpubBlockType.paragraph, text: 'broken second half.'),
            ],
          ),
        ],
        toc: [EpubTocEntry(title: 'Chapter 1', chapter: 0)],
      );

      final book = ShelfBook(
        id: 'ed-1',
        title: 'Editor Book',
        author: 'Tester',
        filePath: '${tmp.path}/dummy.epub',
        sha256: 'abc',
        sizeBytes: 100,
        addedAt: DateTime.utc(2026, 12, 14),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: ParagraphEditorPage(
            book: book,
            rawDoc: doc,
            workingDoc: doc,
            initialChapterIndex: 0,
            initialBlockIndex: 1,
            hasExistingOverlay: false,
            bookRepository: repo,
            overlayStore: store,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Broken first half'), findsOneWidget);
      expect(find.text('与下段合并'), findsOneWidget);

      await tester.tap(find.text('与下段合并'));
      await tester.pumpAndSettle();
      expect(
        find.text('Broken first half broken second half.'),
        findsOneWidget,
      );

      // Undo restores both fragments
      await tester.tap(find.byTooltip('撤销'));
      await tester.pumpAndSettle();
      expect(find.text('Broken first half'), findsOneWidget);
      expect(find.text('broken second half.'), findsOneWidget);

      // Redo re-applies merge
      await tester.tap(find.byTooltip('重做'));
      await tester.pumpAndSettle();
      expect(
        find.text('Broken first half broken second half.'),
        findsOneWidget,
      );
    });

    test('buildEditorChapterSlices splits single-XHTML multi-TOC book accurately including Thunder', () async {
      const singleFileDoc = EpubDocument(
        title: 'Multi',
        author: 'A',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'all.xhtml',
            title: 'Book',
            blocks: [
              EpubBlock(type: EpubBlockType.paragraph, text: 'Cover note'),
              EpubBlock(type: EpubBlockType.heading, text: 'Chapter One', anchor: 'ch1'),
              EpubBlock(type: EpubBlockType.paragraph, text: 'Ch1 para.'),
              EpubBlock(type: EpubBlockType.heading, text: 'Chapter Two', anchor: 'ch2'),
              EpubBlock(type: EpubBlockType.paragraph, text: 'Ch2 para.'),
            ],
          ),
        ],
        toc: [
          EpubTocEntry(title: 'Chapter 1', chapter: 0, anchor: 'ch1'),
          EpubTocEntry(title: 'Chapter 2', chapter: 0, anchor: 'ch2'),
        ],
      );
      final slices = buildEditorChapterSlices(singleFileDoc);
      expect(slices.length, 3);
      expect(slices[0].title, 'Book');
      expect(slices[0].blockCount, 1);
      expect(slices[1].title, 'Chapter 1');
      expect(slices[1].blockCount, 2);
      expect(slices[2].title, 'Chapter 2');
      expect(slices[2].blockCount, 2);
      expect(findEditorSliceIndex(slices, 0, 3), 2);
      expect(localIndexInSlice(slices[2], 0, 4), 1);

      final thunderFile = File(
        r'D:\lib\~Warriors\Main Edition\M-8 A Starless Clan\8-4 Thunder.epub',
      );
      if (thunderFile.existsSync()) {
        final thunderDoc = await parser.parseFileInIsolate(thunderFile.path);
        final thunderSlices = buildEditorChapterSlices(thunderDoc);
        expect(thunderSlices.length, greaterThanOrEqualTo(20));
        final totalCovered =
            thunderSlices.fold<int>(0, (sum, s) => sum + s.blockCount);
        final totalDocBlocks =
            thunderDoc.chapters.fold<int>(0, (sum, c) => sum + c.blocks.length);
        expect(totalCovered, totalDocBlocks);
      }
    });

    testWidgets('ParagraphEditorPage edits single-XHTML book by TOC chapters without cross-chapter merge or leak', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = BookRepository(db);
      final tmp = Directory.systemTemp.createTempSync('anchor_ed_slices_');
      addTearDown(() async {
        await tester.runAsync(() => db.close());
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });
      final store = BookEditOverlayStore(directoryBuilder: () async => tmp);

      const doc = EpubDocument(
        title: 'Merged XHTML Book',
        author: 'Tester',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'text.xhtml',
            title: 'Book',
            blocks: [
              EpubBlock(type: EpubBlockType.heading, text: 'Chapter 1', anchor: 'c1'),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'First chapter broken first half',
              ),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'still in chapter one.',
              ),
              EpubBlock(type: EpubBlockType.heading, text: 'Chapter 2', anchor: 'c2'),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'Second chapter broken first',
              ),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'still in chapter two.',
              ),
            ],
          ),
        ],
        toc: [
          EpubTocEntry(title: 'Chapter 1', chapter: 0, anchor: 'c1'),
          EpubTocEntry(title: 'Chapter 2', chapter: 0, anchor: 'c2'),
        ],
      );

      final book = ShelfBook(
        id: 'ed-slice-1',
        title: 'Merged XHTML Book',
        author: 'Tester',
        filePath: '${tmp.path}/dummy.epub',
        sha256: 'abc',
        sizeBytes: 100,
        addedAt: DateTime.utc(2026, 12, 14),
      );

      ParagraphEditOutcome? capturedOutcome;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  capturedOutcome = await Navigator.of(ctx).push<ParagraphEditOutcome>(
                    MaterialPageRoute(
                      builder: (_) => ParagraphEditorPage(
                        book: book,
                        rawDoc: doc,
                        workingDoc: doc,
                        initialChapterIndex: 0,
                        initialBlockIndex: 2,
                        hasExistingOverlay: false,
                        bookRepository: repo,
                        overlayStore: store,
                      ),
                    ),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Shows Chapter 1 only, with chapter nav 1 / 2
      expect(find.text('第 1 / 2 章'), findsOneWidget);
      expect(find.text('First chapter broken first half'), findsOneWidget);
      expect(find.text('Second chapter broken first'), findsNothing);

      // Selected block #3 is last block of Chapter 1 -> "与下段合并" must be disabled
      final mergeDownBtn = tester.widget<OutlinedButton>(
        find.ancestor(
          of: find.text('与下段合并'),
          matching: find.byType(OutlinedButton),
        ),
      );
      expect(mergeDownBtn.onPressed, isNull);

      // Auto-repair "仅修复当前章" only merges Chapter 1, leaving Chapter 2 intact
      await tester.tap(find.byTooltip('智能修复断段'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('仅修复当前章'));
      await tester.pumpAndSettle();
      expect(
        find.text('First chapter broken first half still in chapter one.'),
        findsOneWidget,
      );
      expect(find.textContaining('已改 1 章'), findsOneWidget);

      // Open chapter picker and jump to Chapter 2
      await tester.tap(find.text('第 1 / 2 章'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chapter 2').last);
      await tester.pumpAndSettle();
      expect(find.text('第 2 / 2 章'), findsOneWidget);
      expect(find.text('Second chapter broken first'), findsOneWidget);
      expect(find.text('still in chapter two.'), findsOneWidget);

      // Save overlay maps cleanly to physical chapter 0
      await tester.tap(find.byTooltip('保存 / 导出'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('仅保存书内修订（推荐）'));
      for (var i = 0; i < 40 && capturedOutcome == null; i++) {
        await tester.pump(const Duration(milliseconds: 20));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
      }
      await tester.pumpAndSettle();
      expect(capturedOutcome, isNotNull);
      expect(capturedOutcome!.kind, ParagraphEditActionKind.savedOverlay);
      expect(capturedOutcome!.overlay!.chapterBlocks[0]!.length, 5);
    });
  });
}
