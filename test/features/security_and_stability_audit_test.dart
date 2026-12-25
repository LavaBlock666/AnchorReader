import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/glossary_xlsx_codec.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:archive/archive.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeModelManager extends ModelManager {
  _FakeModelManager(super.db, this._file);

  final File _file;

  @override
  Future<File?> resolveModelFile() async => _file;

  @override
  Future<File> expectedModelFile() async => _file;
}

class _FakeEngine extends LlamaTranslationEngine {
  bool _loaded = false;

  @override
  bool get isLoaded => _loaded;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double? fraction)? onProgress,
  }) async {
    _loaded = true;
  }

  @override
  Future<String> translate({required String user, double temp = 0.0}) async => '测试译文';
}

Uint8List _buildMaliciousXlsx() {
  final archive = Archive();
  void addXml(String path, String xml) {
    final bytes = utf8.encode(xml);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  addXml(
    'xl/worksheets/sheet1.xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    '<sheetData>'
    '<row r="1">'
    '<c r="A1" t="inlineStr"><is><t>source</t></is></c>'
    '<c r="B1" t="inlineStr"><is><t>target</t></is></c>'
    '<c r="ZZZZ1" t="inlineStr"><is><t>boom</t></is></c>'
    '</row>'
    '<row r="2">'
    '<c r="A2" t="inlineStr"><is><t>Anchor</t></is></c>'
    '<c r="B2" t="inlineStr"><is><t>锚点</t></is></c>'
    '<c r="XFD2" t="inlineStr"><is><t>ignored</t></is></c>'
    '</row>'
    '</sheetData>'
    '</worksheet>',
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

void main() {
  group('Security & stability audit fixes', () {
    test('BookRepository.deleteBook safely handles apostrophes and LIKE wildcards without SQL injection or crash', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = BookRepository(db);

      final now = DateTime(2026, 12, 14);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-1',
          title: "O'Brien's Book",
          filePath: '/tmp/nonexistent-book-1.epub',
          fileSha256: 'sha-book-1',
          fileSize: 123,
          addedAt: now,
        ),
      );
      await db.into(db.glossaryTerms).insert(
        GlossaryTermsCompanion.insert(
          id: 'term-1',
          bookId: const Value('book-1'),
          source: "O'Brien's 100%_test",
          target: '奥布莱恩',
          type: 'character',
          createdAt: now,
          updatedAt: now,
        ),
      );
      await db.setSetting("word.note.global.O'Brien's 100%_test", 'legacy note');
      await db.setSetting('word.note.global.unrelated_keep', 'keep me');
      await db.setSetting('translation.mode.book-1', '1');
      await db.setSetting('translation.mode.book-2', '1');

      await repo.deleteBook('book-1');

      expect(await db.bookById('book-1'), isNull);
      expect(await db.setting("word.note.global.O'Brien's 100%_test"), isNull);
      expect(await db.setting('word.note.global.unrelated_keep'), 'keep me');
      expect(await db.setting('translation.mode.book-1'), isNull);
      expect(await db.setting('translation.mode.book-2'), '1');
    });

    test('parseGlossaryXlsx caps extreme column references to prevent OOM', () {
      final bytes = _buildMaliciousXlsx();
      final result = parseGlossaryXlsx(
        bytes,
        defaultScope: GlossaryScope.book,
      );

      expect(result.entries.length, 1);
      expect(result.entries.single.draft.source, 'Anchor');
      expect(result.entries.single.draft.target, '锚点');
    });

    test('TranslationService records real numeric file length in modelId', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);

      final tempDir = await Directory.systemTemp.createTemp('anchor_model_test_');
      addTearDown(() async {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      });
      final fakeModel = File('${tempDir.path}/fake.gguf');
      await fakeModel.writeAsBytes(List<int>.filled(42, 7), flush: true);

      final now = DateTime(2026, 12, 14);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-tr',
          title: 'Test Book',
          filePath: '/tmp/test.epub',
          fileSha256: 'sha-tr',
          fileSize: 100,
          addedAt: now,
        ),
      );

      final service = TranslationService(
        modelManager: _FakeModelManager(db, fakeModel),
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: _FakeEngine(),
      );

      final results = await service.translateBlocks(
        bookId: 'book-tr',
        blocks: const ['Hello world.'],
      );
      expect(results.length, 1);
      expect(results.single.targetText, '测试译文');

      final rows = await db.select(db.translations).get();
      expect(rows.length, 1);
      final storedModelId = rows.single.modelId;
      expect(storedModelId, isNot(contains('Future')));
      expect(storedModelId, isNot(contains('Closure')));
      expect(storedModelId.endsWith('|42'), isTrue);
    });
  });
}
