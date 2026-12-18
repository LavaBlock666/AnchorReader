import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/models/shelf_book.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/services/epub_parser_service.dart';
import 'package:anchor_reader/domain/library/shelf_sort.dart';
import 'package:anchor_reader/domain/reader/image_layout.dart';
import 'package:anchor_reader/features/library/library_page.dart';
import 'package:anchor_reader/features/reader/image_preview_page.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

// 1x1 valid PNG bytes.
const List<int> _tinyPng = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x0A, 0x00, 0x00, 0x00, 0x0A,
  0x08, 0x02, 0x00, 0x00, 0x00, 0x02, 0x50, 0x58, 0xEA, 0x00, 0x00, 0x00,
  0x01, 0x49, 0x44, 0x41, 0x54, 0x08, 0xD7, 0x63, 0xF8, 0x0F, 0x00, 0x01,
  0x01, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

Uint8List _fakePngWithSize(int width, int height) {
  final out = Uint8List.fromList(_tinyPng);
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

Uint8List _buildEpub({
  required String opf,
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P1.16 image layout & header size parsing', () {
    test('computeReaderImageSize stretches <= 2x images and keeps > 2x small images unstretched', () {
      // Large image downscales cleanly to maxWidth.
      final large = computeReaderImageSize(
        intrinsicWidth: 1200,
        intrinsicHeight: 600,
        maxWidth: 300,
        maxHeight: 500,
      );
      expect(large.stretchedToWidth, isTrue);
      expect(large.width, closeTo(300, 0.01));
      expect(large.height, closeTo(150, 0.01));

      // Exactly 2.0x width upscale still stretches to maxWidth.
      final exactBoundary = computeReaderImageSize(
        intrinsicWidth: 150,
        intrinsicHeight: 100,
        maxWidth: 300,
        maxHeight: 500,
      );
      expect(exactBoundary.stretchedToWidth, isTrue);
      expect(exactBoundary.width, closeTo(300, 0.01));
      expect(exactBoundary.height, closeTo(200, 0.01));

      // Over 2.0x width upscale does NOT stretch.
      final smallUnstretched = computeReaderImageSize(
        intrinsicWidth: 149,
        intrinsicHeight: 100,
        maxWidth: 300,
        maxHeight: 500,
      );
      expect(smallUnstretched.stretchedToWidth, isFalse);
      expect(smallUnstretched.width, closeTo(149, 0.01));
      expect(smallUnstretched.height, closeTo(100, 0.01));

      // Small icon stays intrinsic.
      final tiny = computeReaderImageSize(
        intrinsicWidth: 24,
        intrinsicHeight: 24,
        maxWidth: 300,
        maxHeight: 500,
      );
      expect(tiny.stretchedToWidth, isFalse);
      expect(tiny.width, closeTo(24, 0.01));
      expect(tiny.height, closeTo(24, 0.01));

      // Tall portrait scales proportionally down to fit maxHeight.
      final tall = computeReaderImageSize(
        intrinsicWidth: 600,
        intrinsicHeight: 1800,
        maxWidth: 300,
        maxHeight: 450,
      );
      expect(tall.width, closeTo(150, 0.01));
      expect(tall.height, closeTo(450, 0.01));

      // Unknown 0x0 falls back cleanly without overflow.
      final unknown = computeReaderImageSize(
        intrinsicWidth: 0,
        intrinsicHeight: 0,
        maxWidth: 300,
        maxHeight: 500,
      );
      expect(unknown.width, closeTo(300, 0.01));
      expect(unknown.height, closeTo(220, 0.01));
    });

    test('parseImageSize reads PNG, JPEG SOF0, GIF89a, and WebP VP8L headers', () {
      // PNG 640x480
      final png = _fakePngWithSize(640, 480);
      expect(EpubParserService.parseImageSize(png), (width: 640, height: 480));

      // GIF89a 320x240 (little endian)
      final gif = Uint8List.fromList(<int>[
        0x47, 0x49, 0x46, 0x38, 0x39, 0x61, 0x40, 0x01, 0xF0, 0x00, 0x00, 0x00,
      ]);
      expect(EpubParserService.parseImageSize(gif), (width: 320, height: 240));

      // WebP VP8L 400x300 -> packed ((300-1) << 14) | (400-1)
      const wMinus1 = 399;
      const hMinus1 = 299;
      final packed = (hMinus1 << 14) | wMinus1;
      final webp = Uint8List.fromList(<int>[
        0x52, 0x49, 0x46, 0x46, 0x1E, 0x00, 0x00, 0x00, 0x57, 0x45, 0x42, 0x50,
        0x56, 0x50, 0x38, 0x4C, 0x0A, 0x00, 0x00, 0x00, 0x2F,
        packed & 0xFF,
        (packed >> 8) & 0xFF,
        (packed >> 16) & 0xFF,
        (packed >> 24) & 0xFF,
        0x00, 0x00, 0x00, 0x00, 0x00,
      ]);
      expect(EpubParserService.parseImageSize(webp), (width: 400, height: 300));

      // JPEG SOI + APP0 (16 bytes) + SOF0 512x256
      final jpeg = Uint8List.fromList(<int>[
        0xFF, 0xD8,
        0xFF, 0xE0, 0x00, 0x04, 0x00, 0x00,
        0xFF, 0xC0, 0x00, 0x0B, 0x08, 0x01, 0x00, 0x02, 0x00,
        0x01, 0x01, 0x11, 0x00,
      ]);
      expect(EpubParserService.parseImageSize(jpeg), (width: 512, height: 256));
    });
  });

  group('P1.18 EPUB cover extraction & BookRepository cover lifecycle', () {
    test('extracts OPF cover hint first, skips SVG, and falls back to first real spine image', () {
      const opfWithHint = '''
<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <manifest>
    <item id="p1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="vec" href="icon.svg" media-type="image/svg+xml"/>
    <item id="im1" href="img1.png" media-type="image/png"/>
    <item id="cov" href="cover.png" media-type="image/png" properties="cover-image"/>
  </manifest>
  <spine><itemref idref="p1"/></spine>
</package>''';

      final bytesWithHint = _buildEpub(
        opf: opfWithHint,
        htmlFiles: const <String, String>{
          'ch1.xhtml':
              '<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="img1.png"/><img src="icon.svg"/><img src="cover.png"/></body></html>',
        },
        binaryFiles: <String, List<int>>{
          'icon.svg': utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"/>'),
          'img1.png': _fakePngWithSize(200, 200),
          'cover.png': _fakePngWithSize(400, 600),
        },
      );

      final cover = EpubParserService.extractDefaultCoverBytes(bytesWithHint);
      expect(cover, isNotNull);
      expect(cover!.path, 'OEBPS/cover.png');
      expect(cover.isCoverHint, isTrue);

      final all = EpubParserService.listImagesFromBytes(bytesWithHint);
      expect(all.map((e) => e.path), <String>[
        'OEBPS/cover.png',
        'OEBPS/img1.png',
      ]);

      // Without OPF cover hint: skips 10x10 tiny spacer and picks 300x400 image.
      const opfNoHint = '''
<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <manifest>
    <item id="p1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="sp" href="spacer.png" media-type="image/png"/>
    <item id="art" href="art.png" media-type="image/png"/>
  </manifest>
  <spine><itemref idref="p1"/></spine>
</package>''';
      final bytesNoHint = _buildEpub(
        opf: opfNoHint,
        htmlFiles: const <String, String>{
          'ch1.xhtml':
              '<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="spacer.png"/><img src="art.png"/></body></html>',
        },
        binaryFiles: <String, List<int>>{
          'spacer.png': _fakePngWithSize(10, 10),
          'art.png': _fakePngWithSize(300, 400),
        },
      );
      final fallbackCover =
          EpubParserService.extractDefaultCoverBytes(bytesNoHint);
      expect(fallbackCover?.path, 'OEBPS/art.png');

      // Text-only EPUB returns null.
      const opfTextOnly = '''
<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <manifest><item id="p1" href="ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
  <spine><itemref idref="p1"/></spine>
</package>''';
      final bytesTextOnly = _buildEpub(
        opf: opfTextOnly,
        htmlFiles: const <String, String>{
          'ch1.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><body><p>Hello</p></body></html>',
        },
      );
      expect(EpubParserService.extractDefaultCoverBytes(bytesTextOnly), isNull);
      expect(EpubParserService.listImagesFromBytes(bytesTextOnly), isEmpty);
    });

    test('BookRepository stores, cleans old covers, respects custom text-cover flag, resets, and deletes on book removal', () async {
      final tempDir = await Directory.systemTemp.createTemp('anchor_cover_test_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final epubFile = File('${tempDir.path}/book.epub');
      const opf = '''
<?xml version="1.0"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Book</dc:title></metadata>
  <manifest>
    <item id="p1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="cov" href="cover.png" media-type="image/png" properties="cover-image"/>
  </manifest>
  <spine><itemref idref="p1"/></spine>
</package>''';
      await epubFile.writeAsBytes(
        _buildEpub(
          opf: opf,
          htmlFiles: const <String, String>{
            'ch1.xhtml': '<html xmlns="http://www.w3.org/1999/xhtml"><body><img src="cover.png"/></body></html>',
          },
          binaryFiles: <String, List<int>>{'cover.png': _fakePngWithSize(300, 420)},
        ),
      );

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = BookRepository(
        db,
        coversDirectoryBuilder: () => Directory('${tempDir.path}/covers'),
      );

      await db.insertBook(
        BooksCompanion.insert(
          id: 'b1',
          title: 'Book',
          filePath: epubFile.path,
          fileSha256: 'sha-cover-1',
          fileSize: epubFile.lengthSync(),
          addedAt: DateTime(2026, 1, 1),
        ),
      );

      // Backfill extracts default EPUB cover.
      await repo.backfillMissingMetadata();
      var row = await db.bookById('b1');
      final initialCover = row?.coverPath;
      expect(initialCover, isNotNull);
      expect(File(initialCover!).existsSync(), isTrue);

      // Setting a new custom cover writes a fresh path and deletes the old cover file.
      final customCover = await repo.setBookCoverBytes(
        bookId: 'b1',
        bytes: _fakePngWithSize(200, 200),
        extension: 'png',
      );
      expect(customCover, isNot(equals(initialCover)));
      expect(File(customCover).existsSync(), isTrue);
      expect(File(initialCover).existsSync(), isFalse);

      // Switching to text cover clears DB coverPath and deletes file; backfill does not override user choice.
      await repo.clearBookCover('b1', markCustom: true);
      expect(File(customCover).existsSync(), isFalse);
      expect((await db.bookById('b1'))?.coverPath, isNull);
      await repo.backfillMissingMetadata();
      expect((await db.bookById('b1'))?.coverPath, isNull);

      // Reset to default restores EPUB cover.
      final restored = await repo.resetBookCoverToDefault('b1');
      expect(restored, isTrue);
      final restoredPath = (await db.bookById('b1'))?.coverPath;
      expect(restoredPath, isNotNull);
      expect(File(restoredPath!).existsSync(), isTrue);

      // Deleting the book removes its private cover file too.
      await repo.deleteBook('b1');
      expect(File(restoredPath).existsSync(), isFalse);
    });
  });

  group('P1.17 & P1.18 widget tests', () {
    testWidgets('ImagePreviewPage renders resolution, zooms on double tap, and closes on close button', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ImagePreviewPage(
                        bytes: Uint8List.fromList(_tinyPng),
                        imageWidth: 800,
                        imageHeight: 1200,
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('800 × 1200 · 100%'), findsOneWidget);
      expect(find.byTooltip('关闭预览'), findsOneWidget);
      expect(find.byTooltip('还原缩放'), findsNothing);

      // Double tap zooms to 250% and reveals reset-zoom button.
      final viewerCenter = tester.getCenter(find.byType(InteractiveViewer));
      await tester.tapAt(viewerCenter);
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tapAt(viewerCenter);
      await tester.pumpAndSettle();

      expect(find.text('800 × 1200 · 250%'), findsOneWidget);
      expect(find.byTooltip('还原缩放'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭预览'));
      await tester.pumpAndSettle();
      expect(find.text('open'), findsOneWidget);
    });

    testWidgets('ImagePreviewPage supports two-finger pinch zoom, inside-image chrome toggle, and black-area tap exit', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ImagePreviewPage(
                        bytes: _fakePngWithSize(800, 200),
                        imageWidth: 800,
                        imageHeight: 200,
                      ),
                    ),
                  );
                },
                child: const Text('openWide'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('openWide'));
      await tester.pumpAndSettle();

      final center = tester.getCenter(find.byType(InteractiveViewer));

      // Two-finger pinch zoom out increases scale past 100% and exposes 还原缩放.
      final finger1 = await tester.startGesture(center - const Offset(30, 0));
      final finger2 = await tester.startGesture(center + const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 20));
      await finger1.moveBy(const Offset(-90, 0));
      await finger2.moveBy(const Offset(90, 0));
      await tester.pump(const Duration(milliseconds: 20));
      await finger1.up();
      await finger2.up();
      await tester.pumpAndSettle();

      expect(find.byTooltip('还原缩放'), findsOneWidget);
      expect(find.text('800 × 200 · 100%'), findsNothing);

      // Reset zoom back to 100% via button.
      await tester.tap(find.byTooltip('还原缩放'));
      await tester.pumpAndSettle();
      expect(find.text('800 × 200 · 100%'), findsOneWidget);

      // Single tap inside the image toggles top/bottom HUD chrome without exiting.
      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byTooltip('关闭预览'), findsNothing);

      await tester.tapAt(center);
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.byTooltip('关闭预览'), findsOneWidget);

      // Single tap on outer black area (800x200 image in 800x600 viewport -> black bar at y=120) exits preview.
      await tester.tapAt(const Offset(400, 120));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(find.text('openWide'), findsOneWidget);
    });

    testWidgets('LibraryPage renders file cover when present, falls back to initial, and exposes 设置封面', (tester) async {
      final tempDir =
          Directory.systemTemp.createTempSync('anchor_shelf_tile_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final coverFile = File('${tempDir.path}/cov.png')
        ..writeAsBytesSync(_tinyPng);

      final withCover = ShelfBook(
        id: 'b1',
        title: 'Cover Book',
        author: 'Author',
        filePath: '/tmp/b1.epub',
        sha256: 'a'.padRight(64, '0'),
        sizeBytes: 1024,
        addedAt: DateTime(2026, 1, 1),
        coverPath: coverFile.path,
      );
      final withoutCover = ShelfBook(
        id: 'b2',
        title: 'Text Book',
        author: 'Author',
        filePath: '/tmp/b2.epub',
        sha256: 'b'.padRight(64, '0'),
        sizeBytes: 1024,
        addedAt: DateTime(2026, 1, 1),
        coverPath: null,
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            shelfProvider.overrideWith(
              (ref) => Stream<List<ShelfBook>>.value([withCover, withoutCover]),
            ),
            collectionsProvider.overrideWith(
              (ref) => Stream<List<CollectionRow>>.value(
                const <CollectionRow>[],
              ),
            ),
            bookTagsProvider.overrideWith(
              (ref) => Stream<List<BookTagRow>>.value(const <BookTagRow>[]),
            ),
            shelfSortProvider.overrideWith(
              (ref) => Stream<ShelfSortConfig>.value(ShelfSortConfig.defaults),
            ),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: const LibraryPage(seedSample: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Only the book with an existing cover file renders an Image widget (72x100); the other renders initial 'T'.
      expect(find.byType(Image), findsOneWidget);
      expect(tester.getSize(find.byType(Image)), const Size(72, 100));
      expect(find.text('C'), findsNothing);
      expect(find.text('T'), findsOneWidget);

      await tester.tap(find.byTooltip('书籍操作').first);
      await tester.pumpAndSettle();
      expect(find.text('设置封面'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
    });
  });
}
