import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../domain/glossary/punctuation_normalizer.dart';

class DictionaryEntry {
  const DictionaryEntry({
    required this.word,
    required this.phonetic,
    required this.translation,
    required this.definition,
    required this.exchange,
    this.tag = '',
    this.bnc = 0,
    this.frq = 0,
    this.matchedFrom,
  });

  final String word;
  final String phonetic;
  final String translation;
  final String definition;
  final String exchange;
  final String tag;
  final int bnc;
  final int frq;

  /// 若查询的是变形词，这里记录原始输入（如 gave 命中 give）。
  final String? matchedFrom;
}

@immutable
class DictionaryInfo {
  const DictionaryInfo({
    required this.isCustom,
    required this.sourceLabel,
    required this.fileName,
    required this.filePath,
    required this.entryCount,
  });

  final bool isCustom;
  final String sourceLabel;
  final String fileName;
  final String filePath;
  final int entryCount;
}

typedef _DictSchemaInfo = ({
  int entryCount,
  bool hasTag,
  bool hasBnc,
  bool hasFrq,
});

const List<String> _requiredEntryColumns = <String>[
  'word',
  'phonetic',
  'translation',
  'definition',
  'exchange',
];

_DictSchemaInfo _validateDictionarySync(
  String filePath, {
  required int minEntries,
}) {
  final db = sqlite3.open(filePath, mode: OpenMode.readOnly);
  try {
    final checkRows = db.select('PRAGMA quick_check');
    final check = checkRows.isEmpty ? null : checkRows.first.values.first;
    if (check != 'ok') {
      throw const FormatException('词典 SQLite 完整性校验失败');
    }

    final tableRows = db.select(
      "SELECT name FROM sqlite_master WHERE type='table' AND name='entries' LIMIT 1",
    );
    if (tableRows.isEmpty) {
      throw const FormatException('词典缺少 entries 表');
    }

    final cols = <String>{
      for (final row in db.select('PRAGMA table_info(entries)'))
        (row['name'] as String).toLowerCase(),
    };
    for (final req in _requiredEntryColumns) {
      if (!cols.contains(req)) {
        throw FormatException('词典 entries 表缺少必要列：$req');
      }
    }

    final count = (db.select('SELECT COUNT(*) AS c FROM entries').first['c']
            as num)
        .toInt();
    if (count < minEntries) {
      throw FormatException('词典词条数量不足（至少需要 $minEntries 条，当前 $count 条）');
    }

    return (
      entryCount: count,
      hasTag: cols.contains('tag'),
      hasBnc: cols.contains('bnc'),
      hasFrq: cols.contains('frq'),
    );
  } finally {
    db.close();
  }
}

Future<_DictSchemaInfo> _validateDictionaryFileInIsolate(
  String filePath, {
  required int minEntries,
}) {
  return Isolate.run(
    () => _validateDictionarySync(filePath, minEntries: minEntries),
  );
}

class DictionaryService {
  DictionaryService({
    Future<Directory> Function()? supportDirProvider,
    Future<Uint8List> Function()? builtInAssetLoader,
  }) : _supportDirProvider = supportDirProvider ?? getApplicationSupportDirectory,
       // ignore: prefer_initializing_formals
       _builtInAssetLoader = builtInAssetLoader;

  static const assetPath = 'assets/dict/ecdict_mini.db';
  static const userDictDirName = 'user_dict';
  static const _activeMetaFileName = 'active.json';

  final Future<Directory> Function() _supportDirProvider;
  final Future<Uint8List> Function()? _builtInAssetLoader;

  Database? _db;
  int? _entryCount;
  bool _hasTag = true;
  bool _hasBnc = true;
  bool _hasFrq = true;
  Future<void> _opChain = Future<void>.value();
  final ValueNotifier<DictionaryInfo?> _info =
      ValueNotifier<DictionaryInfo?>(null);

  bool get isReady => _db != null;
  int get entryCount => _entryCount ?? 0;
  DictionaryInfo? get info => _info.value;
  ValueListenable<DictionaryInfo?> get infoListenable => _info;
  bool get isUsingCustomDictionary => _info.value?.isCustom ?? false;

  Future<T> _serialized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final next = _opChain.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    _opChain = next.catchError((Object _) {});
    return completer.future;
  }

  Future<void> ensureReady() {
    if (_db != null) return Future<void>.value();
    return _serialized(() async {
      if (_db != null) return;
      await _initialize();
    });
  }

  Future<Directory> _userDictDir() async {
    final dir = await _supportDirProvider();
    final userDir = Directory(p.join(dir.path, userDictDirName));
    if (!await userDir.exists()) {
      await userDir.create(recursive: true);
    }
    return userDir;
  }

  Future<Uint8List> _loadBuiltInBytes() async {
    final customLoader = _builtInAssetLoader;
    if (customLoader != null) return customLoader();
    final data = await rootBundle.load(assetPath);
    return data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
  }

  Future<void> _initialize() async {
    // Prefer a previously imported custom dictionary under user_dict/.
    final customOpened = await _tryOpenPersistedCustomDictionary();
    if (customOpened) return;
    await _openBuiltInDictionary();
  }

  Future<bool> _tryOpenPersistedCustomDictionary() async {
    try {
      final dir = await _supportDirProvider();
      final userDir = Directory(p.join(dir.path, userDictDirName));
      if (!await userDir.exists()) return false;
      final metaFile = File(p.join(userDir.path, _activeMetaFileName));
      if (!await metaFile.exists()) return false;
      final decoded = jsonDecode(await metaFile.readAsString());
      if (decoded is! Map) return false;
      final fileName = (decoded['fileName'] as String?)?.trim() ?? '';
      final displayName = (decoded['displayName'] as String?)?.trim() ?? '';
      if (fileName.isEmpty ||
          fileName.contains('/') ||
          fileName.contains('\\') ||
          fileName.contains('..')) {
        return false;
      }
      final dbFile = File(p.join(userDir.path, fileName));
      if (!await dbFile.exists() || await dbFile.length() == 0) return false;

      final schema = await _validateDictionaryFileInIsolate(
        dbFile.path,
        minEntries: 1,
      );
      _swapDatabase(
        file: dbFile,
        schema: schema,
        isCustom: true,
        sourceLabel: displayName.isNotEmpty
            ? '自定义词典（$displayName）'
            : '自定义词典（$fileName）',
        fileName: fileName,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<DictionaryInfo> _openBuiltInDictionary() async {
    final dir = await _supportDirProvider();
    final dictDir = Directory(p.join(dir.path, 'dict'));
    if (!await dictDir.exists()) await dictDir.create(recursive: true);

    final bytes = await _loadBuiltInBytes();
    final digest = sha256.convert(bytes).toString().substring(0, 16);
    final file = File(p.join(dictDir.path, 'ecdict_mini_$digest.db'));

    if (!await file.exists() || await file.length() != bytes.length) {
      await _replaceWithAsset(dictDir, file, bytes);
    }

    _DictSchemaInfo schema;
    try {
      schema = await _validateDictionaryFileInIsolate(
        file.path,
        minEntries: 1000,
      );
    } catch (_) {
      // 损坏/半截文件：删除后重新复制一次。
      if (await file.exists()) await file.delete();
      await _replaceWithAsset(dictDir, file, bytes);
      schema = await _validateDictionaryFileInIsolate(
        file.path,
        minEntries: 1000,
      );
    }

    return _swapDatabase(
      file: file,
      schema: schema,
      isCustom: false,
      sourceLabel: '内置词典（ECDICT 迷你库）',
      fileName: 'ecdict_mini_$digest.db',
    );
  }

  DictionaryInfo _swapDatabase({
    required File file,
    required _DictSchemaInfo schema,
    required bool isCustom,
    required String sourceLabel,
    required String fileName,
  }) {
    final nextDb = sqlite3.open(file.path, mode: OpenMode.readOnly);
    final prevDb = _db;
    _db = nextDb;
    _entryCount = schema.entryCount;
    _hasTag = schema.hasTag;
    _hasBnc = schema.hasBnc;
    _hasFrq = schema.hasFrq;
    final nextInfo = DictionaryInfo(
      isCustom: isCustom,
      sourceLabel: sourceLabel,
      fileName: fileName,
      filePath: file.path,
      entryCount: schema.entryCount,
    );
    _info.value = nextInfo;
    prevDb?.close();
    return nextInfo;
  }

  Future<void> _replaceWithAsset(
    Directory dictDir,
    File target,
    Uint8List bytes,
  ) async {
    final temp = File('${target.path}.part');
    if (await temp.exists()) await temp.delete();
    await temp.writeAsBytes(bytes, flush: true);
    if (await temp.length() != bytes.length) {
      await temp.delete();
      throw const FileSystemException('词典复制不完整');
    }
    if (await target.exists()) await target.delete();
    await temp.rename(target.path);

    // 清理旧版本词典文件。
    await for (final entity in dictDir.list()) {
      if (entity is File &&
          !p.equals(entity.path, target.path) &&
          entity.path.contains('ecdict_mini_') &&
          entity.path.endsWith('.db')) {
        await entity.delete();
      }
    }
  }

  /// Imports and validates a custom SQLite `.db` dictionary into
  /// `<ApplicationSupport>/user_dict/`. Leaves the currently active dictionary
  /// untouched if validation fails.
  Future<DictionaryInfo> importCustomDictionary(
    File sourceFile, {
    String? displayName,
  }) {
    return _serialized(() async {
      if (!await sourceFile.exists()) {
        throw const FileSystemException('未找到所选词典文件');
      }
      final sourceLen = await sourceFile.length();
      if (sourceLen <= 0) {
        throw const FormatException('所选词典文件为空');
      }

      final userDir = await _userDictDir();
      final ts = DateTime.now().millisecondsSinceEpoch;
      final tempFile = File(p.join(userDir.path, 'import_$ts.db.part'));
      final finalName = 'custom_$ts.db';
      final finalFile = File(p.join(userDir.path, finalName));

      try {
        await sourceFile.copy(tempFile.path);
        final schema = await _validateDictionaryFileInIsolate(
          tempFile.path,
          minEntries: 1,
        );
        await tempFile.rename(finalFile.path);

        final resolvedName = (displayName?.trim().isNotEmpty == true)
            ? displayName!.trim()
            : p.basename(sourceFile.path);
        final nextInfo = _swapDatabase(
          file: finalFile,
          schema: schema,
          isCustom: true,
          sourceLabel: '自定义词典（$resolvedName）',
          fileName: finalName,
        );

        final metaFile = File(p.join(userDir.path, _activeMetaFileName));
        await metaFile.writeAsString(
          jsonEncode(<String, Object?>{
            'fileName': finalName,
            'displayName': resolvedName,
            'importedAt': ts,
          }),
          flush: true,
        );

        // Clean up previous custom copies.
        await for (final entity in userDir.list()) {
          if (entity is File &&
              !p.equals(entity.path, finalFile.path) &&
              !p.equals(entity.path, metaFile.path) &&
              (entity.path.endsWith('.db') ||
                  entity.path.endsWith('.db.part'))) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }

        return nextInfo;
      } catch (_) {
        if (await tempFile.exists()) {
          try {
            await tempFile.delete();
          } catch (_) {}
        }
        rethrow;
      }
    });
  }

  /// Restores the bundled ECDICT mini dictionary and deletes custom copies
  /// under `<ApplicationSupport>/user_dict/`.
  Future<DictionaryInfo> restoreBuiltInDictionary() {
    return _serialized(() async {
      final info = await _openBuiltInDictionary();
      final dir = await _supportDirProvider();
      final userDir = Directory(p.join(dir.path, userDictDirName));
      if (await userDir.exists()) {
        await for (final entity in userDir.list()) {
          if (entity is File) {
            try {
              await entity.delete();
            } catch (_) {}
          }
        }
      }
      return info;
    });
  }

  String get _selectColumns =>
      'word, phonetic, translation, definition, exchange'
      '${_hasTag ? ', tag' : ", '' AS tag"}'
      '${_hasBnc ? ', bnc' : ', 0 AS bnc'}'
      '${_hasFrq ? ', frq' : ', 0 AS frq'}';

  Future<DictionaryEntry?> lookup(String raw) async {
    await ensureReady();
    final word = _normalize(raw);
    if (word.isEmpty) return null;
    final direct = _lookupSingle(word, matchedFrom: null);
    if (direct != null) return direct;

    // 所有格兜底（如 King's / dragons' -> king / dragons）。
    if (word.endsWith("'s") && word.length > 2) {
      final stem = word.substring(0, word.length - 2);
      final possessive = _lookupSingle(stem, matchedFrom: word);
      if (possessive != null) return possessive;
    }

    // 忽略内部标点兜底：依次尝试“标点转空格”（如 Dr. Watson -> dr watson）
    // 与“去除所有标点”（如 re-enter -> reenter / U.S.A. -> usa）。
    final spaced = normalizeTermPunctToSpace(word, caseSensitive: false);
    if (spaced.isNotEmpty && spaced != word) {
      final hit = _lookupSingle(spaced, matchedFrom: word);
      if (hit != null) return hit;
    }
    final compact = normalizeTermCompact(word, caseSensitive: false);
    if (compact.isNotEmpty && compact != word && compact != spaced) {
      final hit = _lookupSingle(compact, matchedFrom: word);
      if (hit != null) return hit;
    }
    return null;
  }

  DictionaryEntry? _lookupSingle(String word, {required String? matchedFrom}) {
    final exact = _query(word);
    if (exact != null) {
      return matchedFrom == null ? exact : _withMatchedFrom(exact, matchedFrom);
    }

    // 变形词：其他词条的 exchange 里记录了它（p:gave / s:mice / 0:lemma）。
    final inflected = _queryInflected(word);
    if (inflected != null) {
      return matchedFrom == null
          ? inflected
          : _withMatchedFrom(inflected, matchedFrom);
    }

    // 常见词尾兜底。
    for (final candidate in _lemmaCandidates(word)) {
      final row = _query(candidate);
      if (row != null) {
        return _withMatchedFrom(row, matchedFrom ?? word);
      }
    }
    return null;
  }

  DictionaryEntry _withMatchedFrom(DictionaryEntry row, String matchedFrom) =>
      DictionaryEntry(
        word: row.word,
        phonetic: row.phonetic,
        translation: row.translation,
        definition: row.definition,
        exchange: row.exchange,
        tag: row.tag,
        bnc: row.bnc,
        frq: row.frq,
        matchedFrom: matchedFrom,
      );

  Future<List<DictionaryEntry>> suggest(String prefix, {int limit = 8}) async {
    await ensureReady();
    final clean = _normalize(prefix);
    if (clean.isEmpty) return const [];
    final escaped = _escapeLike(clean);
    final rows = _db!.select(
      "SELECT $_selectColumns "
      "FROM entries WHERE word LIKE ? ESCAPE '\\' COLLATE NOCASE ORDER BY word LIMIT ?",
      ['$escaped%', limit],
    );
    return rows
        .map(
          (row) => DictionaryEntry(
            word: row['word'] as String,
            phonetic: (row['phonetic'] as String?) ?? '',
            translation: _fixNewlines((row['translation'] as String?) ?? ''),
            definition: _fixNewlines((row['definition'] as String?) ?? ''),
            exchange: (row['exchange'] as String?) ?? '',
            tag: (row['tag'] as String?) ?? '',
            bnc: (row['bnc'] as int?) ?? 0,
            frq: (row['frq'] as int?) ?? 0,
          ),
        )
        .toList();
  }

  DictionaryEntry? _query(String word) {
    final rows = _db!.select(
      'SELECT $_selectColumns '
      'FROM entries WHERE word = ? COLLATE NOCASE LIMIT 1',
      [word],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return DictionaryEntry(
      word: row['word'] as String,
      phonetic: (row['phonetic'] as String?) ?? '',
      translation: _fixNewlines((row['translation'] as String?) ?? ''),
      definition: _fixNewlines((row['definition'] as String?) ?? ''),
      exchange: (row['exchange'] as String?) ?? '',
      tag: (row['tag'] as String?) ?? '',
      bnc: (row['bnc'] as int?) ?? 0,
      frq: (row['frq'] as int?) ?? 0,
    );
  }

  DictionaryEntry? _queryInflected(String word) {
    // exchange 格式为 type:word/type:word，必须按完整 token 匹配，
    // 否则 had 会命中 haddock、has 会命中 hash。
    final escaped = _escapeLike(word);
    final rows = _db!.select(
      "SELECT $_selectColumns "
      "FROM entries WHERE exchange LIKE ? ESCAPE '\\' COLLATE NOCASE "
      "OR exchange LIKE ? ESCAPE '\\' COLLATE NOCASE LIMIT 1",
      ['%:$escaped/%', '%:$escaped'],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    return DictionaryEntry(
      word: row['word'] as String,
      phonetic: (row['phonetic'] as String?) ?? '',
      translation: _fixNewlines((row['translation'] as String?) ?? ''),
      definition: _fixNewlines((row['definition'] as String?) ?? ''),
      exchange: (row['exchange'] as String?) ?? '',
      tag: (row['tag'] as String?) ?? '',
      bnc: (row['bnc'] as int?) ?? 0,
      frq: (row['frq'] as int?) ?? 0,
      matchedFrom: word,
    );
  }

  Iterable<String> _lemmaCandidates(String word) sync* {
    if (word.endsWith('ies') && word.length > 4) {
      yield '${word.substring(0, word.length - 3)}y';
    }
    if (word.endsWith('es') && word.length > 3) {
      yield word.substring(0, word.length - 2);
    }
    if (word.endsWith('s') && word.length > 2) {
      yield word.substring(0, word.length - 1);
    }
    if (word.endsWith('ing') && word.length > 5) {
      final stem = word.substring(0, word.length - 3);
      yield stem;
      yield '${stem}e';
      if (stem.length > 1 && stem[stem.length - 1] == stem[stem.length - 2]) {
        yield stem.substring(0, stem.length - 1);
      }
    }
    if (word.endsWith('ed') && word.length > 4) {
      final stem = word.substring(0, word.length - 2);
      yield stem;
      yield '${stem}e';
      if (stem.length > 1 && stem[stem.length - 1] == stem[stem.length - 2]) {
        yield stem.substring(0, stem.length - 1);
      }
    }
    if (word.endsWith('er') && word.length > 4) {
      yield word.substring(0, word.length - 2);
    }
    if (word.endsWith('est') && word.length > 5) {
      yield word.substring(0, word.length - 3);
    }
  }

  /// ECDICT 的 CSV 用字面量 \n / \r\n / \r 表示换行；展示前统一还原成真实换行。
  static String normalizeDictionaryText(String value) => value
      .replaceAll('\\r\\n', '\n')
      .replaceAll('\\n\\r', '\n')
      .replaceAll('\\r', '\n')
      .replaceAll('\\n', '\n')
      .replaceAll('\\t', '\t')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');

  String _fixNewlines(String value) => normalizeDictionaryText(value);

  static String _escapeLike(String value) => value
      .replaceAll('\\', '\\\\')
      .replaceAll('%', '\\%')
      .replaceAll('_', '\\_');

  String _normalize(String value) => value
      .replaceAll('\u00AD', '')
      .replaceAll('\u200B', '')
      .replaceAll('\uFEFF', '')
      .trim()
      .toLowerCase()
      .replaceAll('\u2019', "'")
      .replaceAll('\u2018', "'")
      .replaceAll(RegExp(r'^[^a-z]+|[^a-z]+$'), '');

  void dispose() {
    _db?.close();
    _db = null;
    _entryCount = null;
    _info.dispose();
  }
}
