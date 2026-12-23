import 'dart:io';
import 'dart:typed_data';

import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/word_favorites_repository.dart';
import 'package:anchor_reader/data/services/app_data_export_service.dart';
import 'package:anchor_reader/data/services/custom_font_service.dart';
import 'package:anchor_reader/features/library/library_page.dart';
import 'package:anchor_reader/features/settings/font_picker_widgets.dart';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Uint8List _minimalValidTtfBytes() =>
    Uint8List.fromList(<int>[0x00, 0x01, 0x00, 0x00, 0, 0, 0, 0, 0, 0, 0, 0]);

void main() {
  group('Release 1.0.3 pre-release bugfixes', () {
    test('AppDataExportService excludes dict directory containing bundled dictionary copy', () async {
      final tmp = Directory.systemTemp.createTempSync('anchor_export_dict_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final docs = Directory('${tmp.path}/docs')..createSync();
      final support = Directory('${tmp.path}/support')..createSync();

      File('${docs.path}/anchor_reader.sqlite').writeAsBytesSync([1, 2, 3]);
      Directory('${support.path}/dict').createSync();
      File('${support.path}/dict/ecdict_mini_abc123.db')
          .writeAsBytesSync(List<int>.filled(64, 7));
      File('${support.path}/keep_me.json').writeAsStringSync('{"ok":true}');

      expect(
        AppDataExportService.shouldIncludeRelativePath(
          'dict/ecdict_mini_abc123.db',
        ),
        isFalse,
      );
      expect(
        AppDataExportService.shouldIncludeRelativePath('keep_me.json'),
        isTrue,
      );

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final svc = AppDataExportService(
        db,
        documentsDirProvider: () async => docs,
        supportDirProvider: () async => support,
      );
      final result = await svc.buildArchive(now: DateTime(2026, 12, 19, 21, 0));
      final decoded = ZipDecoder().decodeBytes(result.zipBytes);
      final names = decoded.files.map((f) => f.name).toSet();

      expect(result.fileCount, 2);
      expect(names.any((n) => n.contains('dict/')), isFalse);
      expect(
        names,
        containsAll(['documents/anchor_reader.sqlite', 'support/keep_me.json']),
      );
    });

    test('WordFavoritesRepository trims word in lookup, update, and remove methods', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = WordFavoritesRepository(db);

      await repo.add('  Hero  ', phonetic: '', translation: '英雄');
      expect(await repo.isFavorite('Hero'), isTrue);
      expect(await repo.isFavorite('  Hero  '), isTrue);
      expect(await repo.isFavorite('   '), isFalse);

      await repo.updateTranslation('  Hero  ', '大英雄');
      expect((await repo.list()).single.translation, '大英雄');

      await repo.updateMeaning(
        '  Hero  ',
        phonetic: '/ˈhɪərəʊ/',
        translation: '勇士',
      );
      final updated = (await repo.list()).single;
      expect(updated.phonetic, '/ˈhɪərəʊ/');
      expect(updated.translation, '勇士');

      // Blank calls are safe no-ops.
      await repo.updateTranslation('   ', 'ignored');
      await repo.updateMeaning('   ', phonetic: 'x', translation: 'y');
      await repo.removeWord('   ');
      expect(await repo.list(), hasLength(1));

      await repo.removeWord('  Hero  ');
      expect(await repo.isFavorite('Hero'), isFalse);
      expect(await repo.list(), isEmpty);
    });

    test('CustomFontService rejects oversized files and cleans up on registration failure', () async {
      final tmp = Directory.systemTemp.createTempSync('anchor_font_fix_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final failingService = CustomFontService(
        db,
        documentsDirProvider: () async => tmp,
        fontRegistrar: (_, _) async {
          throw StateError('broken sfnt table');
        },
      );

      await expectLater(
        failingService.importFontBytes(
          originalFileName: 'Broken.ttf',
          bytes: _minimalValidTtfBytes(),
        ),
        throwsStateError,
      );
      final fontsDir = Directory('${tmp.path}/fonts');
      if (fontsDir.existsSync()) {
        expect(fontsDir.listSync(), isEmpty);
      }
      expect(await failingService.listCustomFonts(), isEmpty);

      final okService = CustomFontService(
        db,
        documentsDirProvider: () async => tmp,
        fontRegistrar: (_, _) async {},
      );
      await expectLater(
        okService.importFontBytes(
          originalFileName: 'Huge.ttf',
          bytes: Uint8List(CustomFontService.maxFontBytes + 1),
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('64 MB'),
          ),
        ),
      );
      if (fontsDir.existsSync()) {
        expect(fontsDir.listSync(), isEmpty);
      }
    });

    test('BookRepository.overwriteBookFile guards SHA-256 conflicts and leaves no temp/backup files', () async {
      final tmp = Directory.systemTemp.createTempSync('anchor_overwrite_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = BookRepository(db);

      final b1Bytes = Uint8List.fromList(<int>[10, 20, 30, 40]);
      final b2Bytes = Uint8List.fromList(<int>[50, 60, 70, 80]);
      final b1Patched = Uint8List.fromList(<int>[11, 22, 33, 44, 55]);

      final b1File = File('${tmp.path}/b1.epub')..writeAsBytesSync(b1Bytes);
      final b2File = File('${tmp.path}/b2.epub')..writeAsBytesSync(b2Bytes);
      final now = DateTime(2026, 12, 19);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'b1',
          title: 'Book One',
          filePath: b1File.path,
          fileSha256: sha256.convert(b1Bytes).toString(),
          fileSize: b1Bytes.length,
          addedAt: now,
        ),
      );
      await db.insertBook(
        BooksCompanion.insert(
          id: 'b2',
          title: 'Book Two',
          filePath: b2File.path,
          fileSha256: sha256.convert(b2Bytes).toString(),
          fileSize: b2Bytes.length,
          addedAt: now,
        ),
      );

      // Overwriting b1 with b2's exact bytes must abort before mutating b1 on disk.
      await expectLater(
        repo.overwriteBookFile('b1', b2Bytes),
        throwsA(
          isA<StateError>().having((e) => e.message, 'message', contains('重复')),
        ),
      );
      expect(b1File.readAsBytesSync(), b1Bytes);
      expect(File('${b1File.path}.tmp').existsSync(), isFalse);
      expect(File('${b1File.path}.bak').existsSync(), isFalse);
      expect(
        (await db.bookById('b1'))!.fileSha256,
        sha256.convert(b1Bytes).toString(),
      );

      // Unique patched bytes replace b1 cleanly and update metadata.
      final updated = await repo.overwriteBookFile('b1', b1Patched);
      expect(updated, isNotNull);
      expect(b1File.readAsBytesSync(), b1Patched);
      expect(File('${b1File.path}.tmp').existsSync(), isFalse);
      expect(File('${b1File.path}.bak').existsSync(), isFalse);
      expect(
        updated!.sha256,
        sha256.convert(b1Patched).toString(),
      );
      expect(updated.sizeBytes, b1Patched.length);
    });

    testWidgets('CustomFontManagerDialog requires confirmation before deleting a font', (tester) async {
      final tmp = Directory.systemTemp.createTempSync('anchor_font_dlg_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final service = CustomFontService(
        db,
        documentsDirProvider: () async => tmp,
        fontRegistrar: (_, _) async {},
      );
      var updatedCount = 0;

      try {
        await tester.runAsync(() async {
          await service.importFontBytes(
            originalFileName: 'MyReadingFont.ttf',
            bytes: _minimalValidTtfBytes(),
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            theme: buildAnchorTheme(),
            home: Scaffold(
              body: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showCustomFontManagerDialog(
                    context,
                    customFontService: service,
                    onUpdated: () => updatedCount++,
                  ),
                  child: const Text('打开字体管理'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('打开字体管理'));
        await tester.pumpAndSettle();
        expect(find.text('MyReadingFont'), findsOneWidget);

        // Tapping delete opens confirmation dialog; cancel keeps the font.
        await tester.tap(find.byTooltip('删除字体'));
        await tester.pumpAndSettle();
        expect(find.text('移除自定义字体'), findsOneWidget);

        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(find.text('MyReadingFont'), findsOneWidget);
        expect(await tester.runAsync(service.listCustomFonts), hasLength(1));
        expect(updatedCount, 0);

        // Confirming removal deletes the font (sequential dart:io awaits bounce
        // between real I/O and FakeAsync microtasks) and invokes onUpdated.
        await tester.tap(find.byTooltip('删除字体'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('移除'));
        await tester.pumpAndSettle();
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
          if (find.text('MyReadingFont').evaluate().isEmpty && updatedCount > 0) {
            break;
          }
        }
        await tester.pumpAndSettle();
        expect(find.text('MyReadingFont'), findsNothing);
        expect(await tester.runAsync(service.listCustomFonts), isEmpty);
        expect(updatedCount, 1);

        await tester.pump(const Duration(seconds: 4));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
      }
    });

    testWidgets('LibraryPage tag dialog formats duplicate tag ArgumentError cleanly', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final repo = BookRepository(db);
      try {
        await tester.runAsync(() async {
          await repo.createTag('奇幻');
        });

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              bookRepositoryProvider.overrideWithValue(repo),
            ],
            child: MaterialApp(
              theme: buildAnchorTheme(),
              home: const LibraryPage(seedSample: false),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.byTooltip('书架管理'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('管理标签'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextField, '输入新标签名，如：奇幻'),
          '奇幻',
        );
        await tester.tap(find.text('添加'));
        await tester.pumpAndSettle();

        expect(find.text('标签“奇幻”已存在。'), findsOneWidget);
        expect(find.textContaining('Invalid argument'), findsNothing);

        // Drain toast timer and unmount before closing Drift stream database.
        await tester.pump(const Duration(seconds: 4));
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(db.close);
      }
    });
  });
}
