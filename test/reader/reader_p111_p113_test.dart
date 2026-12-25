import 'dart:convert';
import 'dart:io';

import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/services/epub/book_import_service.dart';
import 'package:anchor_reader/data/services/epub/epub_parser_service.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/typography/forced_hyphenation.dart';
import 'package:anchor_reader/domain/reader/typography/hyphenator.dart';
import 'package:anchor_reader/domain/reader/interaction/non_paragraph_lookup.dart';
import 'package:anchor_reader/domain/reader/epub/toc_helper.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

List<int> _buildZip(Map<String, Object> entries) {
  final archive = Archive();
  for (final e in entries.entries) {
    final val = e.value;
    final bytes = val is List<int> ? val : utf8.encode(val as String);
    archive.addFile(ArchiveFile(e.key, bytes.length, bytes));
  }
  return ZipEncoder().encode(archive);
}

final List<int> _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

void main() {
  group('P1.11 Per-column tableRow translation', () {
    test('tableCellTranslationKey round-trips and rejects non-cell keys', () {
      final key = tableCellTranslationKey(3, 14, 1);
      expect(key, 'canvas:3:14:c1');
      final parsed = parseTableCellTranslationKey(key);
      expect(parsed, (chapter: 3, paragraph: 14, cellIndex: 1));
      expect(parseTableCellTranslationKey('canvas:3:14'), isNull);
      expect(parseTableCellTranslationKey('canvas:3:14:x1'), isNull);
    });

    test('ChapterPaginator lays out independent cell translations without overflow', () {
      const paginator = ChapterPaginator();
      final row = EpubBlock(
        type: EpubBlockType.tableRow,
        text: 'Left col  Right col',
        cells: const [
          [EpubInline(text: 'HOUSE STARK')],
          [EpubInline(text: 'Eddard Stark, Lord of Winterfell and Warden of the North.')],
        ],
      );
      const baseStyle = TextStyle(fontSize: 16, height: 1.5);
      const trStyle = TextStyle(fontSize: 14, height: 1.5);
      final pages = paginator.paginate(
        blocks: [row],
        translations: const {},
        tableCellTranslations: const {
          0: {1: '艾德·史塔克，临冬城公爵兼北境守护。'},
        },
        styleFor: (_) => baseStyle,
        translationStyle: trStyle,
        width: 320,
        height: 400,
        gap: 0,
        indentEmFor: (_) => 0,
        paragraphSpacingFor: (_) => 10,
      );

      expect(pages, isNotEmpty);
      final rowEntries = pages
          .expand((p) => p.entries)
          .where((e) => !e.translation && e.cellTranslations != null)
          .toList();
      expect(rowEntries.length, 1);
      expect(rowEntries.single.cellTranslations, {1: '艾德·史塔克，临冬城公爵兼北境守护。'});
    });

    test('ChapterPaginator places short column translation directly below its column text on page 1 when sibling column overflows to page 2', () {
      const paginator = ChapterPaginator();
      final row = EpubBlock(
        type: EpubBlockType.tableRow,
        text: 'Left  Long right column',
        cells: [
          const [EpubInline(text: 'Left')],
          [EpubInline(text: List.filled(24, 'Winterfell').join(' '))],
        ],
      );
      const baseStyle = TextStyle(fontSize: 16, height: 1.5);
      const trStyle = TextStyle(fontSize: 14, height: 1.5);
      final pages = paginator.paginate(
        blocks: [row],
        translations: const {},
        tableCellTranslations: const {
          0: {0: '左栏短译文', 1: '右栏很长的译文。'},
        },
        styleFor: (_) => baseStyle,
        translationStyle: trStyle,
        width: 240,
        height: 150,
        gap: 0,
        indentEmFor: (_) => 0,
        paragraphSpacingFor: (_) => 10,
      );

      expect(pages.length, greaterThan(1));
      // Left column text finishes on page 1, so its translation must appear on page 1 immediately below it.
      final p0 = pages.first.entries.single;
      expect(p0.cellTranslations?[0], '左栏短译文');
      // Right column finishes on the final page, so its translation appears below its last lines there.
      final lastTr = pages
          .expand((p) => p.entries)
          .where((e) => e.cellTranslations?[1] != null)
          .toList();
      expect(lastTr, isNotEmpty);
    });

    test('insertForcedWordHyphens adds soft hyphens only when a word exceeds maxWidth', () {
      TestWidgetsFlutterBinding.ensureInitialized();
      const style = TextStyle(fontSize: 18);
      // Normal words inside a generous column stay untouched.
      expect(
        insertForcedWordHyphens(
          'Short words fit comfortably.',
          style: style,
          maxWidth: 260,
        ),
        'Short words fit comfortably.',
      );

      // Oversized ALL-CAPS or unbroken token gets soft hyphens so forced wraps show `-`.
      const longToken = 'SUPERCALIFRAGILISTICEXPIALIDOCIOUS';
      final forced = insertForcedWordHyphens(
        longToken,
        style: style,
        maxWidth: 80,
      );
      expect(forced, contains(softHyphen));
      expect(forced.replaceAll(softHyphen, ''), longToken);
      expect(displayOffsetToOriginal(forced, forced.length), longToken.length);
    });
  });

  group('P1.12 TOC resolution and active highlight matching', () {
    test('resolveTocBlockIndex resolves container div/anchor ids and activeTocIndex tracks subchapters', () {
      const ch0 = EpubChapter(
        index: 0,
        href: 'ch0.xhtml',
        title: 'Part I',
        blocks: [
          EpubBlock(
            type: EpubBlockType.heading,
            text: 'Part I',
            anchor: 'div_part1',
            anchors: ['div_part1', 'p_head'],
          ),
          EpubBlock(type: EpubBlockType.paragraph, text: 'Opening lines.'),
          EpubBlock(
            type: EpubBlockType.heading,
            text: 'Section 1.2',
            anchor: 'sec_1_2',
            anchors: ['sec_1_2'],
          ),
          EpubBlock(type: EpubBlockType.paragraph, text: 'More text.'),
        ],
      );
      const ch1 = EpubChapter(
        index: 1,
        href: 'ch1.xhtml',
        title: 'Part II',
        blocks: [
          EpubBlock(type: EpubBlockType.heading, text: 'Part II'),
        ],
      );
      const doc = EpubDocument(
        title: 'Sample',
        author: 'Tester',
        chapters: [ch0, ch1],
        toc: [
          EpubTocEntry(title: 'Part I', chapter: 0, anchor: 'div_part1', depth: 0),
          EpubTocEntry(title: 'Section 1.2', chapter: 0, anchor: 'sec_1_2', depth: 1),
          EpubTocEntry(title: 'Part II', chapter: 1, depth: 0),
        ],
      );

      expect(resolveTocBlockIndex(ch0, 'p_head'), 0);
      expect(resolveTocBlockIndex(ch0, 'sec_1_2'), 2);
      expect(resolveTocBlockIndex(ch0, 'missing'), 0);

      expect(activeTocIndex(doc: doc, currentChapter: 0, currentBlock: 0), 0);
      expect(activeTocIndex(doc: doc, currentChapter: 0, currentBlock: 1), 0);
      expect(activeTocIndex(doc: doc, currentChapter: 0, currentBlock: 2), 1);
      expect(activeTocIndex(doc: doc, currentChapter: 0, currentBlock: 3), 1);
      expect(activeTocIndex(doc: doc, currentChapter: 1, currentBlock: 0), 2);
    });
  });

  group('P1.13 EPUB nav/ncx/spine, metadata, and custom renaming', () {
    const parser = EpubParserService();

    test('parses EPUB 3 nav depth, URL-encoded paths, duplicate titles, container ids, and multi-author OPF', () async {
      final zipBytes = _buildZip({
        'META-INF/container.xml': '''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''',
        'OEBPS/content.opf': '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title id="sub">Annotated Edition</dc:title>
    <dc:title id="main">Real OPF Novel</dc:title>
    <meta refines="#main" property="title-type">main</meta>
    <dc:creator id="c1">Alice Writer</dc:creator>
    <meta refines="#c1" property="role">aut</meta>
    <dc:creator id="c2">Bob Coauthor</dc:creator>
    <meta refines="#c2" property="role">aut</meta>
    <dc:creator id="ed">Carol Editor</dc:creator>
    <meta refines="#ed" property="role">edt</meta>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="c1" href="Text/Chapter%20One.xhtml" media-type="application/xhtml+xml"/>
    <item id="c2" href="Text/Chapter%20Two.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine>
    <itemref idref="c1"/>
    <itemref idref="c2"/>
  </spine>
</package>''',
        'OEBPS/nav.xhtml': '''
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<body>
  <nav epub:type="toc">
    <ol>
      <li><a href="Text/Chapter%20One.xhtml">Prologue</a>
        <ol>
          <li><a href="Text/Chapter%20One.xhtml#sec_a">Interlude</a></li>
        </ol>
      </li>
      <li><a href="Text/Chapter%20Two.xhtml">Interlude</a></li>
    </ol>
  </nav>
</body>
</html>''',
        'OEBPS/Text/Chapter One.xhtml': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>Prologue</h1>
  <p>First paragraph.</p>
  <div id="sec_a"><p>Sub-section opening.</p></div>
</body>
</html>''',
        'OEBPS/Text/Chapter Two.xhtml': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <h1>Chapter 2</h1>
  <p>Second chapter paragraph.</p>
</body>
</html>''',
      });

      final meta = EpubParserService.parseMetadataBytes(zipBytes);
      expect(meta.title, 'Real OPF Novel');
      expect(meta.author, 'Alice Writer / Bob Coauthor');

      final doc = await parser.parseBytes(zipBytes);
      expect(doc.title, 'Real OPF Novel');
      expect(doc.author, 'Alice Writer / Bob Coauthor');
      expect(doc.toc.length, 3);
      expect(doc.toc[0].title, 'Prologue');
      expect(doc.toc[0].depth, 0);
      expect(doc.toc[1].title, 'Interlude');
      expect(doc.toc[1].depth, 1);
      expect(doc.toc[1].chapter, 0);
      expect(resolveTocBlockIndex(doc.chapters[0], doc.toc[1].anchor), 2);
      // Duplicate title in another chapter must NOT be dropped.
      expect(doc.toc[2].title, 'Interlude');
      expect(doc.toc[2].depth, 0);
      expect(doc.toc[2].chapter, 1);
    });

    test('parses nested EPUB 2 NCX navPoint hierarchy via spine toc attribute', () async {
      final zipBytes = _buildZip({
        'META-INF/container.xml': '''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''',
        'content.opf': '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>NCX Classic</dc:title>
    <dc:creator>Jane Author</dc:creator>
  </metadata>
  <manifest>
    <item id="ncx" href="toc.ncx" media-type="application/xml"/>
    <item id="p1" href="part1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine toc="ncx">
    <itemref idref="p1"/>
  </spine>
</package>''',
        'toc.ncx': '''
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/">
  <navMap>
    <navPoint id="n1" playOrder="1">
      <navLabel><text>Book One</text></navLabel>
      <content src="part1.xhtml"/>
      <navPoint id="n2" playOrder="2">
        <navLabel><text>Scene Two</text></navLabel>
        <content src="part1.xhtml#scene2"/>
      </navPoint>
    </navPoint>
  </navMap>
</ncx>''',
        'part1.xhtml': '''
<html xmlns="http://www.w3.org/1999/xhtml">
<body>
  <p>Intro text.</p>
  <p id="scene2">Scene two text.</p>
</body>
</html>''',
      });

      final doc = await parser.parseBytes(zipBytes);
      expect(doc.toc.length, 2);
      expect(doc.toc[0].title, 'Book One');
      expect(doc.toc[0].depth, 0);
      expect(doc.toc[1].title, 'Scene Two');
      expect(doc.toc[1].depth, 1);
      expect(resolveTocBlockIndex(doc.chapters[0], doc.toc[1].anchor), 1);
    });

    test('BookRepository.renameBook protects custom title during OPF metadata backfill', () async {
      final tempDir = await Directory.systemTemp.createTemp('anchor_rename_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final epubFile = File('${tempDir.path}/sample.epub');
      await epubFile.writeAsBytes(
        _buildZip({
          'META-INF/container.xml': '''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''',
          'content.opf': '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>OPF Title</dc:title>
    <dc:creator>OPF Author</dc:creator>
  </metadata>
  <manifest>
    <item id="p1" href="p1.xhtml" media-type="application/xhtml+xml"/>
  </manifest>
  <spine><itemref idref="p1"/></spine>
</package>''',
          'p1.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><body><p>Hello.</p></body></html>',
        }),
      );

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = BookRepository(db);
      final book = await repo.importPicked(
        PickedEpub(
          title: 'File Title',
          filePath: epubFile.path,
          sha256: 'deadbeef1234567890abcdef',
          sizeBytes: await epubFile.length(),
        ),
      );
      await repo.renameBook(book.id, 'My Custom Book Name');
      expect(await repo.hasCustomTitle(book.id), isTrue);

      await repo.backfillMissingMetadata();
      final reloaded = await repo.findBook(book.id);
      expect(reloaded, isNotNull);
      // Custom book title stays protected while author still backfills from OPF.
      expect(reloaded!.title, 'My Custom Book Name');
      expect(reloaded.author, 'OPF Author');
    });

    test('preserves TOC-referenced image-only Cover and Title Page as distinct chapters while merging unreferenced frontispiece', () async {
      final zipBytes = _buildZip({
        'META-INF/container.xml': '''
<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''',
        'OEBPS/content.opf': '''
<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Shadow</dc:title>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>
    <item id="titlepage" href="titlepage.xhtml" media-type="application/xhtml+xml"/>
    <item id="ded" href="dedication.xhtml" media-type="application/xhtml+xml"/>
    <item id="front" href="front.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="img1" href="cover.png" media-type="image/png"/>
    <item id="img2" href="title.png" media-type="image/png"/>
    <item id="img3" href="front.png" media-type="image/png"/>
  </manifest>
  <spine>
    <itemref idref="cover"/>
    <itemref idref="titlepage"/>
    <itemref idref="ded"/>
    <itemref idref="front"/>
    <itemref idref="ch1"/>
  </spine>
</package>''',
        'OEBPS/nav.xhtml': '''
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<body>
  <nav epub:type="toc">
    <ol>
      <li><a href="cover.xhtml">Cover</a></li>
      <li><a href="titlepage.xhtml">Title Page</a></li>
      <li><a href="dedication.xhtml">Dedication</a></li>
      <li><a href="ch1.xhtml">Chapter 1</a></li>
    </ol>
  </nav>
</body>
</html>''',
        'OEBPS/cover.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="cover.png"/></body></html>',
        'OEBPS/titlepage.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="title.png"/></body></html>',
        'OEBPS/dedication.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><body><p>For everyone.</p></body></html>',
        'OEBPS/front.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="front.png"/></body></html>',
        'OEBPS/ch1.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>Chapter 1</h1><p>Body begins.</p></body></html>',
        'OEBPS/cover.png': _tinyPng,
        'OEBPS/title.png': _tinyPng,
        'OEBPS/front.png': _tinyPng,
      });

      final doc = await parser.parseBytes(zipBytes);
      // Cover (0), Title Page (1), Dedication (2), merged front+ch1 (3) = 4 chapters.
      expect(doc.chapters.length, 4);
      expect(doc.toc.map((e) => e.title).toList(), [
        'Cover',
        'Title Page',
        'Dedication',
        'Chapter 1',
      ]);
      expect(doc.toc.map((e) => e.chapter).toList(), [0, 1, 2, 3]);
      // Unreferenced frontispiece image merged into Chapter 1.
      expect(doc.chapters[3].blocks.first.type, EpubBlockType.image);
      expect(activeTocIndex(doc: doc, currentChapter: 0, currentBlock: 0), 0);
      expect(activeTocIndex(doc: doc, currentChapter: 1, currentBlock: 0), 1);
      expect(activeTocIndex(doc: doc, currentChapter: 2, currentBlock: 0), 2);
      expect(activeTocIndex(doc: doc, currentChapter: 3, currentBlock: 0), 3);
    });
  });
}
