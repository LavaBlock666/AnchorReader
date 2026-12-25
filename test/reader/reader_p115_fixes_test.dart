import 'dart:convert';
import 'dart:typed_data';

import 'package:anchor_reader/data/services/epub/epub_parser_service.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/typography/hyphenator.dart';
import 'package:anchor_reader/domain/reader/typography/visible_hyphenation.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Uint8List _buildEpub({
  required String opf,
  String? nav,
  String? ncx,
  required Map<String, String> htmlFiles,
  Map<String, List<int>> binaryFiles = const <String, List<int>>{},
}) {
  final archive = Archive();
  void addStr(String path, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  addStr(
    'META-INF/container.xml',
    '<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>'
    '</container>',
  );
  addStr('OEBPS/content.opf', opf);
  if (nav != null) addStr('OEBPS/nav.xhtml', nav);
  if (ncx != null) addStr('OEBPS/toc.ncx', ncx);
  for (final entry in htmlFiles.entries) {
    addStr('OEBPS/${entry.key}', entry.value);
  }
  for (final entry in binaryFiles.entries) {
    archive.addFile(
      ArchiveFile('OEBPS/${entry.key}', entry.value.length, entry.value),
    );
  }
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

// 1x1 valid PNG bytes.
const List<int> _tinyPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x0A, 0x00, 0x00, 0x00, 0x0A,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x02, 0x50, 0x58, 0xEA, 0x00, 0x00, 0x00,
  0x01, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0x0F, 0x00, 0x01,
  0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Visible hyphenation fixes', () {
    test('materializeVisibleHyphens converts wrapped soft hyphens into explicit visible hyphens', () {
      const orig = 'It was an extraordinarilylongword indeed.';
      const candidate = 'It was an ex\u00ADtra\u00ADor\u00ADdi\u00ADna\u00ADri\u00ADly\u00ADlong\u00ADword indeed.';
      const style = TextStyle(fontSize: 18, height: 1.5);

      final result = materializeVisibleHyphens(
        origText: orig,
        candidateText: candidate,
        style: style,
        maxWidth: 160,
      );

      expect(result.contains(softHyphen), isFalse);
      expect(result.contains(syntheticHyphenMarker), isTrue);
      // Lossless mapping back to original text.
      expect(displayOffsetToOriginal(result, result.length), orig.length);
      expect(
        sliceDisplayByOriginalRange(result, 0, orig.length)
            .replaceAll(syntheticHyphenMarker, ''),
        orig,
      );
    });

    test('ChapterPaginator marks trailingHyphen when a hyphenated word crosses a page break', () {
      final candidate = 'A supercalifragilisticexpialidociousword end';
      final hyphenated =
          'A su\u00ADper\u00ADca\u00ADli\u00ADfra\u00ADgi\u00ADlis\u00ADtic\u00ADex\u00ADpi\u00ADa\u00ADli\u00ADdo\u00ADcious\u00ADword end';
      const style = TextStyle(fontSize: 20, height: 1.4);
      final pages = const ChapterPaginator().paginate(
        blocks: <EpubBlock>[EpubBlock(type: EpubBlockType.paragraph, text: candidate)],
        translations: const <int, String>{},
        styleFor: (_) => style,
        translationStyle: style,
        width: 140,
        height: 45,
        gap: 0,
        indentEmFor: (_) => 0,
        paragraphSpacingFor: (_) => 0,
        displayTextFor: (_) => hyphenated,
      );

      expect(pages.length, greaterThan(1));
      final anyTrailing = pages.take(pages.length - 1).any(
        (page) => page.entries.any((entry) => entry.trailingHyphen),
      );
      expect(anyTrailing, isTrue);
    });
  });

  group('EPUB mid-book decorative image merge fixes', () {
    test('keeps front-matter Cover & Title Page separate while merging post-text TOC-referenced chapter opener images', () async {
      const opf = '''
<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Shadow Test</dc:title>
  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="cover" href="cover.xhtml" media-type="application/xhtml+xml"/>
    <item id="title" href="title.xhtml" media-type="application/xhtml+xml"/>
    <item id="ded" href="ded.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch1art" href="ch1_art.xhtml" media-type="application/xhtml+xml"/>
    <item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="img1" href="images/c.png" media-type="image/png"/>
  </manifest>
  <spine>
    <itemref idref="cover"/>
    <itemref idref="title"/>
    <itemref idref="ded"/>
    <itemref idref="ch1art"/>
    <itemref idref="ch1"/>
  </spine>
</package>''';

      const nav = '''
<?xml version="1.0"?>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
<body>
  <nav epub:type="toc">
    <ol>
      <li><a href="cover.xhtml">Cover</a></li>
      <li><a href="title.xhtml">Title Page</a></li>
      <li><a href="ded.xhtml">Dedication</a></li>
      <li><a href="ch1_art.xhtml">Chapter One</a></li>
    </ol>
  </nav>
</body>
</html>''';

      final epubBytes = _buildEpub(
        opf: opf,
        nav: nav,
        htmlFiles: <String, String>{
          'cover.xhtml':
              '<html xmlns="http://www.w3.org/1999/xhtml"><body id="cover-body"><img src="images/c.png"/></body></html>',
          'title.xhtml':
              '<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="images/c.png"/></body></html>',
          'ded.xhtml':
              '<html xmlns="http://www.w3.org/1999/xhtml"><body><p>To readers</p></body></html>',
          'ch1_art.xhtml':
              '<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="images/c.png"/></body></html>',
          'ch1.xhtml':
              '<html xmlns="http://www.w3.org/1999/xhtml"><body><h1>Chapter One</h1><p>Story starts here.</p></body></html>',
        },
        binaryFiles: const <String, List<int>>{'images/c.png': _tinyPng},
      );

      final doc = await EpubParserService().parseBytes(epubBytes);

      // Front-matter cover + title stay distinct; ch1_art merged into ch1.
      expect(doc.chapters.map((c) => c.href), <String>[
        'OEBPS/cover.xhtml',
        'OEBPS/title.xhtml',
        'OEBPS/ded.xhtml',
        'OEBPS/ch1.xhtml',
      ]);
      // Chapter 1 starts with merged decorative image followed by heading & body.
      expect(doc.chapters[3].blocks.first.type, EpubBlockType.image);
      expect(doc.chapters[3].blocks[1].text, 'Chapter One');
      // TOC entry pointing to ch1_art.xhtml resolves cleanly via alias to ch1 (index 3).
      expect(doc.toc[3].title, 'Chapter One');
      expect(doc.toc[3].chapter, 3);
      // Body id preserved on front cover block.
      expect(doc.chapters[0].blocks.first.hasAnchor('cover-body'), isTrue);
    });

    test('repairs Calibre Cover TOC pointing to missing anchor on Title Page chapter and preserves img ids', () async {
      const opf = '''
<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>Shadow Cover Test</dc:title>
  </metadata>
  <manifest>
    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
    <item id="coverpage" href="titlepage.xhtml" media-type="application/xhtml+xml"/>
    <item id="titlepage" href="index_split_000.html" media-type="application/xhtml+xml"/>
    <item id="ded" href="index_split_001.html" media-type="application/xhtml+xml"/>
    <item id="imgcover" href="cover.jpeg" media-type="image/png"/>
    <item id="imgtitle" href="title.png" media-type="image/png"/>
  </manifest>
  <spine toc="ncx">
    <itemref idref="coverpage"/>
    <itemref idref="titlepage"/>
    <itemref idref="ded"/>
  </spine>
  <guide>
    <reference href="titlepage.xhtml" title="Cover" type="cover"/>
  </guide>
</package>''';

      const ncx = '''
<?xml version="1.0"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <navMap>
    <navPoint id="n1" playOrder="1">
      <navLabel><text>Cover</text></navLabel>
      <content src="index_split_000.html#780063050242_Cover.xhtml"/>
    </navPoint>
    <navPoint id="n2" playOrder="2">
      <navLabel><text>Title Page</text></navLabel>
      <content src="index_split_000.html#filepos27395"/>
    </navPoint>
    <navPoint id="n3" playOrder="3">
      <navLabel><text>Dedication</text></navLabel>
      <content src="index_split_001.html#filepos27495"/>
    </navPoint>
  </navMap>
</ncx>''';

      final epubBytes = _buildEpub(
        opf: opf,
        ncx: ncx,
        htmlFiles: <String, String>{
          'titlepage.xhtml': '''
<html xmlns="http://www.w3.org/1999/xhtml">
  <head><meta name="calibre:cover" content="true"/></head>
  <body><div><img src="cover.jpeg"/></div></body>
</html>''',
          'index_split_000.html': '''
<html xmlns="http://www.w3.org/1999/xhtml">
  <body><p><img id="filepos27395" src="title.png"/></p></body>
</html>''',
          'index_split_001.html': '''
<html xmlns="http://www.w3.org/1999/xhtml">
  <body><p id="filepos27495">To everyone.</p></body>
</html>''',
        },
        binaryFiles: const <String, List<int>>{
          'cover.jpeg': _tinyPng,
          'title.png': _tinyPng,
        },
      );

      final doc = await EpubParserService().parseBytes(epubBytes);

      expect(doc.chapters.map((c) => c.href), <String>[
        'OEBPS/titlepage.xhtml',
        'OEBPS/index_split_000.html',
        'OEBPS/index_split_001.html',
      ]);
      expect(doc.toc[0].title, 'Cover');
      expect(doc.toc[0].chapter, 0);
      expect(doc.toc[0].anchor, isNull);
      expect(doc.toc[1].title, 'Title Page');
      expect(doc.toc[1].chapter, 1);
      expect(doc.chapters[1].blocks.first.hasAnchor('filepos27395'), isTrue);
    });
  });
}
