import 'dart:io';
import 'dart:typed_data';

import 'package:anchor_reader/data/services/system/app_data_export_service.dart';
import 'package:anchor_reader/data/services/dictionary/dictionary_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';

Uint8List _buildDictDbBytes({
  required String word,
  required String translation,
  int repeatCount = 1,
  bool includeOptionalCols = true,
  bool includeExchange = true,
}) {
  final tmp = Directory.systemTemp.createTempSync('anchor_dict_build_');
  try {
    final file = File('${tmp.path}/test.db');
    final db = sqlite3.open(file.path);
    final cols = [
      'word TEXT PRIMARY KEY',
      'phonetic TEXT',
      'translation TEXT',
      'definition TEXT',
      if (includeExchange) 'exchange TEXT',
      if (includeOptionalCols) ...[
        'tag TEXT',
        'bnc INTEGER',
        'frq INTEGER',
      ],
    ].join(', ');
    db.execute('CREATE TABLE entries ($cols);');
    db.execute('BEGIN');
    final stmt = db.prepare(
      includeExchange
          ? (includeOptionalCols
              ? 'INSERT INTO entries (word, phonetic, translation, definition, exchange, tag, bnc, frq) VALUES (?, ?, ?, ?, ?, ?, ?, ?)'
              : 'INSERT INTO entries (word, phonetic, translation, definition, exchange) VALUES (?, ?, ?, ?, ?)')
          : 'INSERT INTO entries (word, phonetic, translation, definition) VALUES (?, ?, ?, ?)',
    );
    stmt.execute(
      includeExchange
          ? (includeOptionalCols
              ? [word, '/t/', translation, 'def', '', '', 0, 0]
              : [word, '/t/', translation, 'def', ''])
          : [word, '/t/', translation, 'def'],
    );
    for (var i = 1; i < repeatCount; i++) {
      stmt.execute(
        includeExchange
            ? (includeOptionalCols
                ? ['word$i', '', '词条$i', 'def$i', '', '', 0, 0]
                : ['word$i', '', '词条$i', 'def$i', ''])
            : ['word$i', '', '词条$i', 'def$i'],
      );
    }
    stmt.close();
    db.execute('COMMIT');
    db.close();
    return file.readAsBytesSync();
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

void main() {
  group('P3.4 #27 Custom dictionary import, validation & restore', () {
    test('imports valid .db, serves lookups immediately, persists across restart, restores built-in', () async {
      final supportDir = Directory.systemTemp.createTempSync('anchor_p34_sup_');
      final importDir = Directory.systemTemp.createTempSync('anchor_p34_imp_');
      addTearDown(() => supportDir.deleteSync(recursive: true));
      addTearDown(() => importDir.deleteSync(recursive: true));

      final builtInBytes = _buildDictDbBytes(
        word: 'anchor',
        translation: '锚（内置）',
        repeatCount: 1005,
      );
      final customBytes = _buildDictDbBytes(
        word: 'starlight',
        translation: '星光（自定义）',
        repeatCount: 3,
        includeOptionalCols: false,
      );
      final customFile = File('${importDir.path}/my_dict.db')
        ..writeAsBytesSync(customBytes);

      final service = DictionaryService(
        supportDirProvider: () async => supportDir,
        builtInAssetLoader: () async => builtInBytes,
      );
      var serviceDisposed = false;
      addTearDown(() {
        if (!serviceDisposed) service.dispose();
      });

      await service.ensureReady();
      expect(service.isUsingCustomDictionary, isFalse);
      expect(service.entryCount, 1005);
      expect((await service.lookup('anchor'))?.translation, '锚（内置）');
      expect(await service.lookup('starlight'), isNull);

      // Import custom DB without restart.
      final imported = await service.importCustomDictionary(
        customFile,
        displayName: 'my_dict.db',
      );
      expect(imported.isCustom, isTrue);
      expect(imported.entryCount, 3);
      expect(service.isUsingCustomDictionary, isTrue);
      expect((await service.lookup('starlight'))?.translation, '星光（自定义）');
      expect(await service.lookup('anchor'), isNull);

      // Simulate app restart by disposing the first service before opening service2
      // (on Windows an open SQLite handle prevents deleting the file during restore).
      service.dispose();
      serviceDisposed = true;

      // Re-open on same support dir -> loads persisted custom DB automatically.
      final service2 = DictionaryService(
        supportDirProvider: () async => supportDir,
        builtInAssetLoader: () async => builtInBytes,
      );
      addTearDown(service2.dispose);
      await service2.ensureReady();
      expect(service2.isUsingCustomDictionary, isTrue);
      expect(service2.entryCount, 3);
      expect((await service2.lookup('starlight'))?.translation, '星光（自定义）');

      // Restore built-in and clean user_dict/.
      final restored = await service2.restoreBuiltInDictionary();
      expect(restored.isCustom, isFalse);
      expect(restored.entryCount, 1005);
      expect((await service2.lookup('anchor'))?.translation, '锚（内置）');

      final userDictDir = Directory('${supportDir.path}/user_dict');
      final remaining = userDictDir.existsSync()
          ? userDictDir.listSync().whereType<File>().toList()
          : const <File>[];
      expect(remaining, isEmpty);
    });

    test('rejects corrupt or incompatible .db without disrupting active dictionary', () async {
      final supportDir = Directory.systemTemp.createTempSync('anchor_p34_bad_');
      final importDir = Directory.systemTemp.createTempSync('anchor_p34_badi_');
      addTearDown(() => supportDir.deleteSync(recursive: true));
      addTearDown(() => importDir.deleteSync(recursive: true));

      final builtInBytes = _buildDictDbBytes(
        word: 'anchor',
        translation: '锚',
        repeatCount: 1001,
      );
      final service = DictionaryService(
        supportDirProvider: () async => supportDir,
        builtInAssetLoader: () async => builtInBytes,
      );
      addTearDown(service.dispose);
      await service.ensureReady();

      final corrupt = File('${importDir.path}/corrupt.db')
        ..writeAsBytesSync([0x1, 0x2, 0x3, 0x4]);
      await expectLater(
        service.importCustomDictionary(corrupt),
        throwsA(anything),
      );
      expect(service.isUsingCustomDictionary, isFalse);
      expect((await service.lookup('anchor'))?.translation, '锚');

      final missingCol = File('${importDir.path}/missing_col.db')
        ..writeAsBytesSync(
          _buildDictDbBytes(
            word: 'x',
            translation: 'y',
            includeExchange: false,
          ),
        );
      await expectLater(
        service.importCustomDictionary(missingCol),
        throwsA(isA<FormatException>()),
      );
      expect(service.isUsingCustomDictionary, isFalse);
      expect((await service.lookup('anchor'))?.translation, '锚');
    });

    test('AppDataExportService excludes user_dict from full ZIP backups', () {
      expect(
        AppDataExportService.shouldIncludeRelativePath('user_dict/custom.db'),
        isFalse,
      );
      expect(
        AppDataExportService.shouldIncludeRelativePath('user_dict/active.json'),
        isFalse,
      );
      expect(
        AppDataExportService.shouldIncludeRelativePath('dict/ecdict_mini.db'),
        isFalse,
      );
      expect(
        AppDataExportService.shouldIncludeRelativePath('books/sample.epub'),
        isTrue,
      );
    });
  });
}
