import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anchor_reader/data/services/epub/epub_parser_service.dart';
import 'package:anchor_reader/domain/reader/typography/block_typography.dart';
import 'package:anchor_reader/domain/reader/navigation/bookmark_target.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/epub/inline_link_filter.dart';
import 'package:anchor_reader/domain/reader/navigation/scroll_chapter_progress.dart';
import 'package:anchor_reader/domain/reader/epub/toc_helper.dart';
import 'package:anchor_reader/domain/reader/typography/typography_settings.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Uint8List _buildTestEpub({
  required List<({String href, String title, String body, String css})> files,
  String? extraNavXhtml,
  Map<String, List<int>> extraBinaries = const {},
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

  final manifestItems = StringBuffer();
  final spineItems = StringBuffer();
  for (var i = 0; i < files.length; i++) {
    final f = files[i];
    manifestItems.writeln(
      '<item id="ch$i" href="${f.href}" media-type="application/xhtml+xml"/>',
    );
    spineItems.writeln('<itemref idref="ch$i"/>');
    addText(
      'OEBPS/${f.href}',
      '<?xml version="1.0" encoding="utf-8"?>'
      '<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">'
      '<head><title>${f.title}</title>'
      '${f.css.isEmpty ? '' : '<style>${f.css}</style>'}'
      '</head><body>${f.body}</body></html>',
    );
  }
  if (extraNavXhtml != null) {
    manifestItems.writeln(
      '<item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>',
    );
    addText('OEBPS/nav.xhtml', extraNavXhtml);
  }
  for (final entry in extraBinaries.entries) {
    final ext = entry.key.split('.').last.toLowerCase();
    final media = ext == 'png' ? 'image/png' : 'image/bmp';
    manifestItems.writeln(
      '<item id="bin_${entry.key.hashCode}" href="${entry.key}" media-type="$media"/>',
    );
    archive.addFile(
      ArchiveFile('OEBPS/${entry.key}', entry.value.length, entry.value),
    );
  }

  addText(
    'OEBPS/content.opf',
    '<?xml version="1.0" encoding="utf-8"?>'
    '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
    '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>P2.1 Spec</dc:title></metadata>'
    '<manifest>$manifestItems</manifest>'
    '<spine>$spineItems</spine>'
    '</package>',
  );

  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _fakePng(int width, int height) {
  final out = Uint8List(32);
  out[0] = 0x89;
  out[1] = 0x50;
  out[2] = 0x4E;
  out[3] = 0x47;
  out[4] = 0x0D;
  out[5] = 0x0A;
  out[6] = 0x1A;
  out[7] = 0x0A;
  out[16] = (width >> 24) & 0xFF;
  out[17] = (width >> 16) & 0xFF;
  out[18] = (width >> 8) & 0xFF;
  out[19] = width & 0xFF;
  out[20] = (height >> 24) & 0xFF;
  out[21] = (height >> 16) & 0xFF;
  out[22] = (height >> 8) & 0xFF;
  out[23] = height & 0xFF;
  return out;
}

Uint8List _fakeBmp(int width, int height) {
  final out = Uint8List(30);
  out[0] = 0x42;
  out[1] = 0x4D;
  out[18] = width & 0xFF;
  out[19] = (width >> 8) & 0xFF;
  out[20] = (width >> 16) & 0xFF;
  out[21] = (width >> 24) & 0xFF;
  out[22] = height & 0xFF;
  out[23] = (height >> 8) & 0xFF;
  out[24] = (height >> 16) & 0xFF;
  out[25] = (height >> 24) & 0xFF;
  return out;
}

void main() {
  const parser = EpubParserService();

  group('P2.1 Parser formatting, Isolate, hidden links & image anchors', () {
    test('parseBytesInIsolate matches synchronous parseBytes and collapses hard source newlines', () async {
      final bytes = _buildTestEpub(
        files: [
          (
            href: 'ch1.xhtml',
            title: 'Chapter 1',
            css: '',
            body: '''
<p>Beneath the branches of the four great oak trees,
            silver moonlight shifted across <i>the\n            leaf</i>   litter.</p>
<pre>line one
line two</pre>
''',
          ),
        ],
      );

      final syncDoc = await parser.parseBytes(bytes);
      final isoDoc = await parser.parseBytesInIsolate(bytes);

      expect(isoDoc.chapters.length, syncDoc.chapters.length);
      final p = isoDoc.chapters.single.blocks[0];
      expect(p.type, EpubBlockType.paragraph);
      expect(p.text.contains('\n'), isFalse);
      expect(
        p.text,
        'Beneath the branches of the four great oak trees, silver moonlight shifted across the leaf litter.',
      );
      expect(p.inlines.map((e) => e.text).join(), p.text);
      expect(p.inlines.any((e) => e.italic && e.text.contains('the leaf')), isTrue);

      final pre = isoDoc.chapters.single.blocks[1];
      expect(pre.type, EpubBlockType.pre);
      expect(pre.text, 'line one\nline two');
    });

    test('hidden pagebreak / display:none / landmarks elements are omitted while preserving anchor ids', () async {
      final bytes = _buildTestEpub(
        files: [
          (
            href: 'ch1.xhtml',
            title: 'Chapter 1',
            css: '.ghost { display: none; } .inv { visibility: hidden; }',
            body: '''
<span epub:type="pagebreak" id="page_4" role="doc-pagebreak">4</span>
<p class="ghost" id="ghost_p">Hidden line</p>
<p class="inv">Invisible line</p>
<p hidden="hidden" id="hid_attr">Attr hidden</p>
<p>Visible <span style="display:none" id="in_hid">99</span>paragraph after hidden markers.</p>
<nav class="landmarks" epub:type="landmarks" hidden="hidden"><ol><li><a href="ch1.xhtml">Hidden Guide</a></li></ol></nav>
''',
          ),
        ],
      );

      final doc = await parser.parseBytes(bytes);
      final blocks = doc.chapters.single.blocks;
      expect(blocks.length, 1);
      expect(blocks.single.text, 'Visible paragraph after hidden markers.');
      expect(blocks.single.hasAnchor('page_4'), isTrue);
      expect(blocks.single.hasAnchor('ghost_p'), isTrue);
      expect(blocks.single.hasAnchor('hid_attr'), isTrue);
    });

    test('short noise inline links are suppressed in body prose but preserved in TOC-like chapters', () {
      const tocChapter = EpubChapter(
        index: 0,
        href: 'nav.xhtml',
        title: 'Contents',
        blocks: [
          EpubBlock(
            type: EpubBlockType.paragraph,
            text: '1',
            inlines: [EpubInline(text: '1', href: 'ch1.xhtml')],
          ),
        ],
      );
      const bodyChapter = EpubChapter(
        index: 1,
        href: 'ch1.xhtml',
        title: 'Chapter 1',
        blocks: [
          EpubBlock(type: EpubBlockType.paragraph, text: 'Regular narrative paragraph.'),
          EpubBlock(type: EpubBlockType.paragraph, text: 'Another narrative paragraph.'),
          EpubBlock(type: EpubBlockType.paragraph, text: 'Third narrative paragraph.'),
        ],
      );

      expect(isTocLikeChapter(tocChapter), isTrue);
      expect(isTocLikeChapter(bodyChapter), isFalse);

      expect(isShortNoiseInlineLink('12', isTocLike: false), isTrue);
      expect(isShortNoiseInlineLink('iv', isTocLike: false), isTrue);
      expect(isShortNoiseInlineLink('[3]', isTocLike: false), isTrue);
      expect(isShortNoiseInlineLink('*', isTocLike: false), isTrue);
      expect(isShortNoiseInlineLink('p1', isTocLike: false), isTrue);
      expect(isShortNoiseInlineLink('Chapter 1: Into the Wild', isTocLike: false), isFalse);
      expect(isShortNoiseInlineLink('Map', isTocLike: true), isFalse);
      expect(isShortNoiseInlineLink('12', isTocLike: true), isFalse);
    });

    test('image preceding anchor attaches cleanly to its own image block and BMP size is pre-read', () async {
      final png = _fakePng(320, 480);
      final bmp = _fakeBmp(640, 360);
      expect(EpubParserService.parseImageSize(bmp), (width: 640, height: 360));

      final bytes = _buildTestEpub(
        files: [
          (
            href: 'ch0.xhtml',
            title: 'Illustrations',
            css: '',
            body: '''
<p><a id="p15"></a><img src="my%20map.png" alt="Map"/></p>
<p><a id="p16"></a><img src="plate.bmp" alt="Plate"/></p>
<p><a id="after"></a>Caption text</p>
''',
          ),
        ],
        extraBinaries: {
          'my map.png': png,
          'plate.bmp': bmp,
        },
      );

      final doc = await parser.parseBytes(bytes);
      final blocks = doc.chapters.single.blocks;
      expect(blocks.length, 3);
      expect(blocks[0].type, EpubBlockType.image);
      expect(blocks[0].imageWidth, 320);
      expect(blocks[0].imageHeight, 480);
      expect(blocks[0].hasAnchor('p15'), isTrue);
      expect(blocks[0].hasAnchor('p16'), isFalse);

      expect(blocks[1].type, EpubBlockType.image);
      expect(blocks[1].imageWidth, 640);
      expect(blocks[1].imageHeight, 360);
      expect(blocks[1].hasAnchor('p16'), isTrue);

      expect(resolveTocBlockIndex(doc.chapters.single, 'p15'), 0);
      expect(resolveTocBlockIndex(doc.chapters.single, 'p16'), 1);
      expect(resolveTocBlockIndex(doc.chapters.single, 'after'), 2);
    });

    test('CSS text-align inheritance from ancestor div propagates to child heading/paragraph', () async {
      final bytes = _buildTestEpub(
        files: [
          (
            href: 'ch1.xhtml',
            title: 'Chapter 1',
            css: '.center-box { text-align: center; }',
            body: '<div class="center-box"><p>Centered subtitle</p></div>',
          ),
        ],
      );
      final doc = await parser.parseBytes(bytes);
      final block = doc.chapters.single.blocks.single;
      expect(block.align, 'center');
      expect(block.centered, isTrue);
    });
  });

  group('P2.1 Typography, non-paragraph spacing & logical scroll progress', () {
    test('HeadingAlignMode defaults to center, centers heading + TOC heading paragraph with 0 indent', () {
      const defaults = TypographySettings.defaults;
      expect(defaults.headingAlignMode, HeadingAlignMode.center);
      final roundTrip = TypographySettings.parse(defaults.encode());
      expect(roundTrip.headingAlignMode, HeadingAlignMode.center);

      const heading = EpubBlock(type: EpubBlockType.heading, text: 'Chapter 1');
      const tocTitlePara = EpubBlock(type: EpubBlockType.paragraph, text: 'Prologue');
      const bodyPara = EpubBlock(type: EpubBlockType.paragraph, text: 'Once upon a time.');

      expect(
        resolveBlockTextAlign(
          heading,
          TypographyAlignMode.start,
          headingAlignMode: defaults.headingAlignMode,
        ),
        TextAlign.center,
      );
      expect(
        resolveBlockTextAlign(
          tocTitlePara,
          TypographyAlignMode.start,
          headingAlignMode: defaults.headingAlignMode,
          isTocHeadingBlock: true,
        ),
        TextAlign.center,
      );
      expect(
        resolveBlockIndentEm(tocTitlePara, defaults, isTocHeadingBlock: true),
        0.0,
      );
      expect(
        resolveBlockTextAlign(
          tocTitlePara,
          TypographyAlignMode.start,
          headingAlignMode: HeadingAlignMode.followBook,
          isTocHeadingBlock: true,
        ),
        TextAlign.start,
      );
      expect(
        resolveBlockTextAlign(
          bodyPara,
          TypographyAlignMode.justify,
          headingAlignMode: HeadingAlignMode.center,
        ),
        TextAlign.justify,
      );
    });

    test('non-paragraph blocks exclude paragraphSpacingEm in pagination', () {
      const paginator = ChapterPaginator();
      const blocks = [
        EpubBlock(type: EpubBlockType.paragraph, text: 'First body paragraph.'),
        EpubBlock(type: EpubBlockType.heading, text: 'Subheading'),
        EpubBlock(type: EpubBlockType.quote, text: 'Quoted block line'),
        EpubBlock(type: EpubBlockType.listItem, text: 'Bullet point'),
        EpubBlock(type: EpubBlockType.paragraph, text: 'Second body paragraph.'),
      ];
      double spacingFor(EpubBlock b) =>
          b.type == EpubBlockType.paragraph ? 24.0 : 0.0;

      final pages = paginator.paginate(
        blocks: blocks,
        translations: const {},
        styleFor: (_) => const TextStyle(fontSize: 16, height: 1.5),
        translationStyle: const TextStyle(fontSize: 14, height: 1.5),
        width: 320,
        height: 800,
        gap: 0,
        indentEmFor: (_) => 0,
        paragraphSpacingFor: spacingFor,
      );

      final entries = pages.single.entries;
      expect(entries.length, 5);
      expect(entries[0].spacingBefore, 0.0);
      expect(entries[1].spacingBefore, 0.0); // heading
      expect(entries[2].spacingBefore, 0.0); // quote
      expect(entries[3].spacingBefore, 0.0); // listItem
      expect(entries[4].spacingBefore, 24.0); // paragraph
    });

    test('ScrollProgressIndex tracks multi-TOC chapter remain% smoothly and converges to 0% at end of chapter', () {
      // Single physical XHTML file hosting 2 logical TOC chapters: Prologue (0..1) and Chapter 1 (2..3).
      final doc = EpubDocument(
        title: 'Multi-Chapter Split',
        author: 'Author',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'split.html',
            title: 'Prologue',
            blocks: [
              const EpubBlock(type: EpubBlockType.paragraph, text: 'Prologue', anchor: 'p1'),
              EpubBlock(type: EpubBlockType.paragraph, text: 'A' * 200),
              const EpubBlock(type: EpubBlockType.paragraph, text: 'Chapter 1', anchor: 'p2'),
              EpubBlock(type: EpubBlockType.paragraph, text: 'B' * 200),
            ],
          ),
        ],
        toc: const [
          EpubTocEntry(title: 'Prologue', chapter: 0, anchor: 'p1'),
          EpubTocEntry(title: 'Chapter 1', chapter: 0, anchor: 'p2'),
        ],
      );

      final starts = <int>[0, 4];
      final index = ScrollProgressIndex.fromDocument(doc, starts);
      final tocHeadings = collectTocHeadingGlobalBlocks(doc, starts);
      expect(tocHeadings, {0, 2});

      // Block 1 (end of Prologue) completely visible -> chapterRemainPct hits 0.0%, total is ~10-50%.
      final endOfPrologue = index.compute(const [
        ScrollVisibleItem(index: 1, leadingEdge: 0.1, trailingEdge: 0.8),
      ]);
      expect(endOfPrologue.chapterRemainPct, 0.0);
      expect(endOfPrologue.totalPct, greaterThan(0.0));
      expect(endOfPrologue.totalPct, lessThan(60.0));

      // Reached end of book (block 3 trailingEdge <= 1.0) -> 0.0% remain and 100.0% total.
      final endOfBook = index.compute(const [
        ScrollVisibleItem(index: 3, leadingEdge: 0.2, trailingEdge: 0.9),
      ]);
      expect(endOfBook.chapterRemainPct, 0.0);
      expect(endOfBook.totalPct, 100.0);
    });

    test('TypographySettings.chapterSpacingLines persists, clamps, and participates in equality', () {
      const defaults = TypographySettings.defaults;
      expect(defaults.chapterSpacingLines, 2.0);

      final modified = defaults.copyWith(chapterSpacingLines: 3.5);
      expect(modified.chapterSpacingLines, 3.5);
      expect(modified == defaults, isFalse);
      expect(modified.hashCode == defaults.hashCode, isFalse);

      final roundTrip = TypographySettings.parse(modified.encode());
      expect(roundTrip, modified);
      expect(roundTrip.chapterSpacingLines, 3.5);

      final low = TypographySettings.parse(
        jsonEncode({'chapterSpacingLines': -1.0}),
      );
      expect(low.chapterSpacingLines, 0.0);

      final high = TypographySettings.parse(
        jsonEncode({'chapterSpacingLines': 99.0}),
      );
      expect(high.chapterSpacingLines, 6.0);
    });

    test('ScrollProgressIndex boundary helpers, pageBreakBeforeBlocks & computePagedRemainingPages work cleanly', () {
      // Multi-TOC inside chapter 0: blocks 0..1 (Prologue), 2..4 (Chapter 1)
      // Multi-XHTML chapter 2: chapters 1 (blocks 5..6) & 2 (blocks 7..8) belong to Chapter 2 TOC entry.
      final doc = EpubDocument(
        title: 'Boundary & Paged Progress Spec',
        author: 'Author',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'split0.html',
            title: 'Part 1',
            blocks: [
              const EpubBlock(type: EpubBlockType.heading, text: 'Prologue', anchor: 'p1'),
              const EpubBlock(type: EpubBlockType.paragraph, text: 'Prologue short line.'),
              const EpubBlock(type: EpubBlockType.heading, text: 'Chapter 1', anchor: 'p2'),
              EpubBlock(type: EpubBlockType.paragraph, text: 'Word ' * 80),
              EpubBlock(type: EpubBlockType.paragraph, text: 'More ' * 80),
            ],
          ),
          EpubChapter(
            index: 1,
            href: 'split1.html',
            title: 'Chapter 2',
            blocks: [
              const EpubBlock(type: EpubBlockType.heading, text: 'Chapter 2', anchor: 'p3'),
              EpubBlock(type: EpubBlockType.paragraph, text: 'Part A ' * 60),
            ],
          ),
          EpubChapter(
            index: 2,
            href: 'split2.html',
            title: 'Chapter 2 cont',
            blocks: [
              EpubBlock(type: EpubBlockType.paragraph, text: 'Part B ' * 60),
              EpubBlock(type: EpubBlockType.paragraph, text: 'Final line of book.'),
            ],
          ),
        ],
        toc: const [
          EpubTocEntry(title: 'Prologue', chapter: 0, anchor: 'p1'),
          EpubTocEntry(title: 'Chapter 1', chapter: 0, anchor: 'p2'),
          EpubTocEntry(title: 'Chapter 2', chapter: 1, anchor: 'p3'),
        ],
      );

      final starts = <int>[0, 5, 7, 9];
      final idx = ScrollProgressIndex.fromDocument(doc, starts);
      expect(idx.isLogicalChapterStart(0), isTrue);
      expect(idx.isLogicalChapterStart(2), isTrue);
      expect(idx.isLogicalChapterStart(5), isTrue);
      expect(idx.isLogicalChapterStart(1), isFalse);

      // End blocks of Prologue (1) and Chapter 1 (4); book last block (8) must be false.
      expect(idx.isLogicalChapterEnd(1), isTrue);
      expect(idx.isLogicalChapterEnd(4), isTrue);
      expect(idx.isLogicalChapterEnd(8), isFalse);

      final breaksCh0 = idx.localPageBreakBlocksForChapter(0, starts);
      expect(breaksCh0, {2});
      expect(idx.localPageBreakBlocksForChapter(1, starts), isEmpty);

      const paginator = ChapterPaginator();
      final pages0 = paginator.paginate(
        blocks: doc.chapters[0].blocks,
        translations: const {},
        styleFor: (_) => const TextStyle(fontSize: 16, height: 1.5),
        translationStyle: const TextStyle(fontSize: 14, height: 1.5),
        width: 300,
        height: 420,
        gap: 0,
        indentEmFor: (_) => 0,
        paragraphSpacingFor: (_) => 8,
        pageBreakBeforeBlocks: breaksCh0,
      );
      expect(pages0.every((p) => p.entries.isNotEmpty), isTrue);
      final pageBlocks0 = [for (final p in pages0) p.entries.first.index];
      final ch1PageIdx = pageBlocks0.indexWhere((b) => b >= 2);
      expect(ch1PageIdx, 1);

      // Prologue spans page 0 only -> 0 remaining on page 0.
      expect(
        idx.computePagedRemainingPages(
          currentChapter: 0,
          currentPage: 0,
          chapterStarts: starts,
          currentChapterPageBlocks: pageBlocks0,
          pageCountForChapter: (_) => 2,
        ),
        0,
      );
      // Chapter 1 spans pages 1..last -> on page 1, remaining == pages0.length - 2.
      expect(
        idx.computePagedRemainingPages(
          currentChapter: 0,
          currentPage: 1,
          chapterStarts: starts,
          currentChapterPageBlocks: pageBlocks0,
          pageCountForChapter: (_) => 2,
        ),
        pages0.length - 2,
      );

      // Multi-XHTML logical Chapter 2 (physical chapters 1 & 2, estimated 3 pages in ch2).
      expect(
        idx.computePagedRemainingPages(
          currentChapter: 1,
          currentPage: 0,
          chapterStarts: starts,
          currentChapterPageBlocks: const [0, 1],
          pageCountForChapter: (c) => c == 2 ? 3 : 2,
        ),
        4, // 1 remaining in ch1 + 3 in ch2
      );
    });
  });

  group('P2.1 Real EPUB smoke verification (if local samples exist)', () {
    test('StormClan\'s Folly strips hidden pagebreaks and removes source newlines', () async {
      final file = File(
        r"D:\lib\~Warriors\Special Edition\SE-18 StormClan's Folly.epub",
      );
      if (!file.existsSync()) return;

      final doc = await parser.parseFileInIsolate(file.path);
      var paragraphCount = 0;
      for (final ch in doc.chapters) {
        for (final b in ch.blocks) {
          if (b.type == EpubBlockType.paragraph) {
            paragraphCount++;
            expect(b.text.contains('\n'), isFalse);
            expect(b.inlines.map((r) => r.text).join(), b.text);
          }
          // nav.xhtml / hidden page-list digits like 442 or 449 should never leak as listItems
          if (ch.href.toLowerCase().contains('nav')) {
            expect(b.text.trim() == '442', isFalse);
            expect(b.text.trim() == '449', isFalse);
          }
        }
      }
      expect(paragraphCount, greaterThan(500));
    });

    test('Thunder binds #p15/#p16 to distinct images, detects TOC headings & builds logical spans', () async {
      final file = File(
        r'D:\lib\~Warriors\Main Edition\M-8 A Starless Clan\8-4 Thunder.epub',
      );
      if (!file.existsSync()) return;

      final parsed = await parser.parseFileWithBytesInIsolate(file.path);
      final doc = parsed.document;
      final split0 = doc.chapters.firstWhere(
        (c) => c.href.endsWith('index_split_000.html'),
      );
      final idx15 = resolveTocBlockIndex(split0, 'p15');
      final idx16 = resolveTocBlockIndex(split0, 'p16');
      expect(split0.blocks[idx15].type, EpubBlockType.image);
      expect(split0.blocks[idx16].type, EpubBlockType.image);
      expect(idx15, isNot(idx16));

      final starts = <int>[0];
      var acc = 0;
      for (final c in doc.chapters) {
        acc += c.blocks.length;
        starts.add(acc);
      }
      final progressIndex = ScrollProgressIndex.fromDocument(doc, starts);
      expect(progressIndex.boundaries.length, greaterThan(20));

      final headingGlobals = collectTocHeadingGlobalBlocks(doc, starts);
      expect(
        headingGlobals.any((g) {
          for (var ch = 0; ch < doc.chapters.length; ch++) {
            final start = starts[ch];
            final end = starts[ch + 1];
            if (g >= start && g < end) {
              return doc.chapters[ch].blocks[g - start].text.trim() == 'Prologue';
            }
          }
          return false;
        }),
        isTrue,
      );

      // Paged logical chapter page breaks & remaining pages on Thunder split_000.
      final split0Idx = doc.chapters.indexOf(split0);
      final split0Breaks =
          progressIndex.localPageBreakBlocksForChapter(split0Idx, starts);
      expect(split0Breaks, isNotEmpty);

      const paginator = ChapterPaginator();
      final split0Pages = paginator.paginate(
        blocks: split0.blocks,
        translations: const {},
        styleFor: (_) => const TextStyle(fontSize: 16, height: 1.6),
        translationStyle: const TextStyle(fontSize: 14, height: 1.5),
        width: 340,
        height: 620,
        gap: 0,
        indentEmFor: (_) => 1.5,
        paragraphSpacingFor: (b) =>
            b.type == EpubBlockType.paragraph ? 8.0 : 0.0,
        pageBreakBeforeBlocks: split0Breaks,
      );
      expect(split0Pages.every((p) => p.entries.isNotEmpty), isTrue);
      final split0PageBlocks = [
        for (final p in split0Pages) p.entries.first.index,
      ];

      final prologueEntry = doc.toc.firstWhere(
        (t) => t.title.toLowerCase().contains('prologue'),
      );
      final ch1Entry = doc.toc.firstWhere(
        (t) => t.title.toLowerCase().contains('chapter 1'),
      );
      final prologueStartLocal =
          resolveTocBlockIndex(split0, prologueEntry.anchor);
      final ch1StartLocal = resolveTocBlockIndex(split0, ch1Entry.anchor);
      final prologuePageIdx = split0PageBlocks.indexWhere(
        (b) => b >= prologueStartLocal,
      );
      final ch1PageIdx = split0PageBlocks.indexWhere((b) => b >= ch1StartLocal);
      expect(prologuePageIdx, greaterThanOrEqualTo(0));
      expect(ch1PageIdx, greaterThan(prologuePageIdx));

      // On Prologue's first page, remaining pages should stop before Chapter 1 (much less than split0Pages.length - 1).
      final prologueStartRemain = progressIndex.computePagedRemainingPages(
        currentChapter: split0Idx,
        currentPage: prologuePageIdx,
        chapterStarts: starts,
        currentChapterPageBlocks: split0PageBlocks,
        pageCountForChapter: (_) => split0Pages.length,
      );
      expect(prologueStartRemain, ch1PageIdx - 1 - prologuePageIdx);
      expect(prologueStartRemain, lessThan(split0Pages.length - 10));

      // On the last page before Chapter 1, remaining pages for Prologue hits 0.
      final prologueEndRemain = progressIndex.computePagedRemainingPages(
        currentChapter: split0Idx,
        currentPage: ch1PageIdx - 1,
        chapterStarts: starts,
        currentChapterPageBlocks: split0PageBlocks,
        pageCountForChapter: (_) => split0Pages.length,
      );
      expect(prologueEndRemain, 0);

      // Verify Thunder trailing header carryover attaches Chapter 6's heading to split_001
      // and all logical chapter headings in split_000/split_001 are followed by body text.
      final tailCut0 = progressIndex.trailingHeaderCarryoverStart(
        doc,
        split0Idx,
        starts,
      );
      expect(tailCut0, isNotNull);
      expect(
        split0.blocks.sublist(tailCut0!).any(
              (b) =>
                  b.type == EpubBlockType.heading &&
                  b.text.trim() == 'Chapter 6',
            ),
        isTrue,
      );

      final simulatedTranslations = <int, String>{};
      for (var i = 0; i < tailCut0; i++) {
        final b = split0.blocks[i];
        if (b.type == EpubBlockType.paragraph && b.text.trim().isNotEmpty) {
          simulatedTranslations[i] = '这是对应的中文译文内容，用来验证首段与标题同页不孤立。' * 2;
        }
      }
      final split0PagesWithTrans = paginator.paginate(
        blocks: split0.blocks.sublist(0, tailCut0),
        translations: simulatedTranslations,
        styleFor: (b) => TextStyle(
          fontSize: b.type == EpubBlockType.heading ? 22 : 18,
          height: 1.6,
        ),
        translationStyle: const TextStyle(fontSize: 16, height: 1.5),
        width: 340,
        height: 560,
        gap: 0,
        indentEmFor: (_) => 1.5,
        paragraphSpacingFor: (b) =>
            b.type == EpubBlockType.paragraph ? 8.0 : 0.0,
        keepTranslationTogether: true,
        pageBreakBeforeBlocks: split0Breaks,
      );
      for (final page in split0PagesWithTrans) {
        final hasHeading = page.entries.any(
          (e) => !e.translation && e.block.type == EpubBlockType.heading,
        );
        if (!hasHeading) continue;
        final headingEntry = page.entries.lastWhere(
          (e) => !e.translation && e.block.type == EpubBlockType.heading,
        );
        final hasFollowContentAfterHeading = page.entries.any(
          (e) =>
              !e.translation &&
              e.index > headingEntry.index &&
              e.block.type != EpubBlockType.heading,
        );
        expect(
          hasFollowContentAfterHeading,
          isTrue,
          reason:
              'Heading block ${headingEntry.index} ("${headingEntry.block.text}") should be followed by content on the same page',
        );
        final lowerHeading = headingEntry.block.text.trim().toLowerCase();
        if (lowerHeading == 'prologue' || lowerHeading.startsWith('chapter')) {
          final hasBodyTextAfterHeading = page.entries.any(
            (e) =>
                !e.translation &&
                e.index > headingEntry.index &&
                e.block.type != EpubBlockType.image &&
                e.block.type != EpubBlockType.heading,
          );
          expect(
            hasBodyTextAfterHeading,
            isTrue,
            reason:
                'Chapter heading block ${headingEntry.index} ("${headingEntry.block.text}") should be followed by body text on the same page',
          );
        }
      }

      // Page 0 of split_001 carries Chapter 6's image + heading followed immediately by Chapter 6 body.
      final split1Idx = split0Idx + 1;
      final split1 = doc.chapters[split1Idx];
      final split1Breaks =
          progressIndex.localPageBreakBlocksForChapter(split1Idx, starts);
      final carryoverCh6 = [
        for (var i = tailCut0; i < split0.blocks.length; i++)
          PagedCarryoverBlock(
            sourceChapterIndex: split0Idx,
            blockIndex: i,
            block: split0.blocks[i],
          ),
      ];
      final split1Pages = paginator.paginate(
        blocks: split1.blocks,
        translations: const {},
        styleFor: (b) => TextStyle(
          fontSize: b.type == EpubBlockType.heading ? 22 : 18,
          height: 1.6,
        ),
        translationStyle: const TextStyle(fontSize: 16, height: 1.5),
        width: 340,
        height: 560,
        gap: 0,
        indentEmFor: (_) => 1.5,
        paragraphSpacingFor: (b) =>
            b.type == EpubBlockType.paragraph ? 8.0 : 0.0,
        pageBreakBeforeBlocks: split1Breaks,
        leadingCarryoverBlocks: carryoverCh6,
      );
      expect(split1Pages, isNotEmpty);
      expect(
        split1Pages.first.entries.any(
          (e) =>
              !e.translation &&
              e.sourceChapterIndex == split0Idx &&
              e.block.type == EpubBlockType.heading &&
              e.block.text.trim() == 'Chapter 6',
        ),
        isTrue,
      );
      expect(
        split1Pages.first.entries.any(
          (e) =>
              !e.translation &&
              e.sourceChapterIndex == null &&
              e.index == 0 &&
              e.block.type == EpubBlockType.paragraph,
        ),
        isTrue,
      );

      final ch7Entry = doc.toc.firstWhere(
        (t) => t.title.toLowerCase().contains('chapter 7'),
      );
      final ch7StartLocal = resolveTocBlockIndex(split1, ch7Entry.anchor);
      final split1PageFirstLocal = [
        for (final p in split1Pages)
          p.entries.isNotEmpty ? p.entries.first.index : p.firstBlock,
      ];
      final split1PageGlobals = [
        for (final p in split1Pages)
          (p.entries.isNotEmpty
                  ? starts[p.entries.first.sourceChapterIndex ?? split1Idx] +
                      p.entries.first.index
                  : starts[split1Idx] + p.firstBlock),
      ];
      final ch7PageIdx = split1PageGlobals.indexWhere(
        (g) => g >= starts[split1Idx] + ch7StartLocal,
      );
      expect(ch7PageIdx, greaterThan(0));
      final ch6Remain = progressIndex.computePagedRemainingPages(
        currentChapter: split1Idx,
        currentPage: 0,
        chapterStarts: starts,
        currentChapterPageBlocks: split1PageFirstLocal,
        currentChapterPageGlobalBlocks: split1PageGlobals,
        pageCountForChapter: (_) => split1Pages.length,
      );
      expect(ch6Remain, ch7PageIdx - 1);
    });
  });

  group('Paged chapter heading + body pairing regression', () {
    test('chapter opening heading stays paired with first body lines even under keepTranslationTogether', () {
      const paginator = ChapterPaginator();
      final blocks = [
        const EpubBlock(
          type: EpubBlockType.image,
          text: '',
          imageHref: 'banner.png',
          imageWidth: 1200,
          imageHeight: 600,
        ),
        const EpubBlock(
          type: EpubBlockType.heading,
          text: 'Chapter 1',
          level: 2,
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: List.filled(18, 'Frostpaw walked carefully through the silent frost.').join(' '),
        ),
      ];
      final pages = paginator.paginate(
        blocks: blocks,
        translations: {
          2: '霜爪小心翼翼地穿过寂静的霜原，这段较长译文在同页放不下全部但正文首行仍应紧随标题。' * 4,
        },
        styleFor: (b) => TextStyle(
          fontSize: b.type == EpubBlockType.heading ? 22 : 18,
          height: 1.6,
        ),
        translationStyle: const TextStyle(fontSize: 16, height: 1.5),
        width: 320,
        height: 460,
        gap: 0,
        indentEmFor: (_) => 1.5,
        paragraphSpacingFor: (b) =>
            b.type == EpubBlockType.paragraph ? 8.0 : 0.0,
        keepTranslationTogether: true,
      );

      expect(pages.length, greaterThanOrEqualTo(2));
      expect(
        pages.first.entries.any(
          (e) => !e.translation && e.index == 1 && e.block.type == EpubBlockType.heading,
        ),
        isTrue,
      );
      expect(
        pages.first.entries.any((e) => !e.translation && e.index == 2),
        isTrue,
      );
    });

    test('heading near page bottom flushes with following body paragraph instead of stranding alone', () {
      const paginator = ChapterPaginator();
      final blocks = [
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: List.filled(10, 'Earlier chapter closing sentence that fills most of page one cleanly.').join(' '),
        ),
        const EpubBlock(
          type: EpubBlockType.heading,
          text: 'Chapter 2',
          level: 2,
          marginTopEm: 0.4,
        ),
        const EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'The new chapter begins right below its heading on the next page.',
        ),
      ];
      // Choose height just enough for paragraph 0 + heading 1, but NOT paragraph 0 + heading 1 + line 1 of paragraph 2.
      final p0Height = ChapterPaginator.measureTextHeight(
        blocks[0].text,
        const TextStyle(fontSize: 16, height: 1.5),
        300,
        indentEm: 1.5,
      );
      final h1Height = ChapterPaginator.measureTextHeight(
        blocks[1].text,
        const TextStyle(fontSize: 20, height: 1.5),
        300,
      );
      final tightHeight = p0Height + 6.4 + h1Height + 8.0;

      final pages = paginator.paginate(
        blocks: blocks,
        translations: const {},
        styleFor: (b) => TextStyle(
          fontSize: b.type == EpubBlockType.heading ? 20 : 16,
          height: 1.5,
        ),
        translationStyle: const TextStyle(fontSize: 14, height: 1.5),
        width: 300,
        height: tightHeight,
        gap: 0,
        indentEmFor: (_) => 1.5,
        paragraphSpacingFor: (b) =>
            (b.type == EpubBlockType.paragraph ? 8.0 : 0.0) +
            b.marginTopEm * 16.0,
      );

      expect(pages.length, 2);
      expect(
        pages[0].entries.any((e) => e.block.type == EpubBlockType.heading),
        isFalse,
      );
      expect(
        pages[1].entries.any((e) => e.index == 1 && e.block.type == EpubBlockType.heading),
        isTrue,
      );
      expect(
        pages[1].entries.any((e) => e.index == 2 && e.block.type == EpubBlockType.paragraph),
        isTrue,
      );
    });

    test('ScrollProgressIndex pulls TOC boundary back across preceding heading blocks', () {
      const doc = EpubDocument(
        title: 'Test',
        author: 'Author',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'ch0.xhtml',
            title: 'Part 1',
            blocks: [
              EpubBlock(type: EpubBlockType.paragraph, text: 'Opening block.'),
              EpubBlock(type: EpubBlockType.heading, text: 'Chapter 2', level: 2),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'Chapter 2 body.',
                anchor: 'ch2_body',
                anchors: ['ch2_body'],
              ),
            ],
          ),
        ],
        toc: [
          EpubTocEntry(title: 'Chapter 1', chapter: 0, anchor: null, depth: 0),
          EpubTocEntry(title: 'Chapter 2', chapter: 0, anchor: 'ch2_body', depth: 0),
        ],
      );
      final idx = ScrollProgressIndex.fromDocument(doc, const [0, 3]);
      final breaks = idx.localPageBreakBlocksForChapter(0, const [0, 3]);
      expect(breaks, {1});
    });

    test('trailingHeaderCarryoverStart carries cross-file chapter heading into next chapter page 0', () {
      const doc = EpubDocument(
        title: 'Split Book',
        author: 'Author',
        chapters: [
          EpubChapter(
            index: 0,
            href: 'part0.xhtml',
            title: 'Part 0',
            blocks: [
              EpubBlock(type: EpubBlockType.paragraph, text: 'Chapter 1 ending paragraph.'),
              EpubBlock(
                type: EpubBlockType.image,
                text: '',
                anchor: 'ch2_img',
                anchors: ['ch2_img'],
                imageHref: 'ornament.png',
                imageWidth: 800,
                imageHeight: 200,
              ),
              EpubBlock(type: EpubBlockType.heading, text: 'Chapter 2', level: 2),
            ],
          ),
          EpubChapter(
            index: 1,
            href: 'part1.xhtml',
            title: 'Part 1',
            blocks: [
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'First sentence of Chapter 2 sits immediately under its heading.',
              ),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'Second sentence of Chapter 2.',
              ),
              EpubBlock(
                type: EpubBlockType.heading,
                text: 'Chapter 3',
                level: 2,
                anchor: 'ch3',
                anchors: ['ch3'],
              ),
              EpubBlock(type: EpubBlockType.paragraph, text: 'Chapter 3 body.'),
            ],
          ),
        ],
        toc: [
          EpubTocEntry(title: 'Chapter 1', chapter: 0, anchor: null, depth: 0),
          EpubTocEntry(title: 'Chapter 2', chapter: 0, anchor: 'ch2_img', depth: 0),
          EpubTocEntry(title: 'Chapter 3', chapter: 1, anchor: 'ch3', depth: 0),
        ],
      );
      const starts = [0, 3, 7];
      final idx = ScrollProgressIndex.fromDocument(doc, starts);
      final cut = idx.trailingHeaderCarryoverStart(doc, 0, starts);
      expect(cut, 1);

      const paginator = ChapterPaginator();
      final p0 = paginator.paginate(
        blocks: doc.chapters[0].blocks.sublist(0, cut!),
        translations: const {},
        styleFor: (_) => const TextStyle(fontSize: 16, height: 1.5),
        translationStyle: const TextStyle(fontSize: 14, height: 1.5),
        width: 320,
        height: 520,
        gap: 0,
        indentEmFor: (_) => 1.5,
        paragraphSpacingFor: (b) => b.type == EpubBlockType.paragraph ? 8.0 : 0.0,
      );
      expect(p0.length, 1);
      expect(p0.single.entries.any((e) => e.block.type == EpubBlockType.heading), isFalse);

      final p1 = paginator.paginate(
        blocks: doc.chapters[1].blocks,
        translations: const {},
        styleFor: (b) => TextStyle(
          fontSize: b.type == EpubBlockType.heading ? 20 : 16,
          height: 1.5,
        ),
        translationStyle: const TextStyle(fontSize: 14, height: 1.5),
        width: 320,
        height: 520,
        gap: 0,
        indentEmFor: (_) => 1.5,
        paragraphSpacingFor: (b) => b.type == EpubBlockType.paragraph ? 8.0 : 0.0,
        pageBreakBeforeBlocks: idx.localPageBreakBlocksForChapter(1, starts),
        leadingCarryoverBlocks: [
          for (var i = cut; i < doc.chapters[0].blocks.length; i++)
            PagedCarryoverBlock(
              sourceChapterIndex: 0,
              blockIndex: i,
              block: doc.chapters[0].blocks[i],
            ),
        ],
      );
      expect(p1.length, 2);
      expect(
        p1[0].entries.any(
          (e) =>
              e.sourceChapterIndex == 0 &&
              e.index == 2 &&
              e.block.type == EpubBlockType.heading,
        ),
        isTrue,
      );
      expect(
        p1[0].entries.any(
          (e) =>
              e.sourceChapterIndex == null &&
              e.index == 0 &&
              e.block.type == EpubBlockType.paragraph,
        ),
        isTrue,
      );
      final remainOnCh2Page0 = idx.computePagedRemainingPages(
        currentChapter: 1,
        currentPage: 0,
        chapterStarts: starts,
        currentChapterPageBlocks: [
          for (final p in p1) p.entries.first.index,
        ],
        currentChapterPageGlobalBlocks: [
          for (final p in p1)
            starts[p.entries.first.sourceChapterIndex ?? 1] +
                p.entries.first.index,
        ],
        pageCountForChapter: (_) => p1.length,
      );
      expect(remainOnCh2Page0, 0);
    });
  });
}
