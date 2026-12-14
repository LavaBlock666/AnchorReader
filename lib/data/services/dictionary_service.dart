import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../domain/glossary/punctuation_normalizer.dart';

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

class DictionaryService {
  static const assetPath = 'assets/dict/ecdict_mini.db';

  Database? _db;
  int? _entryCount;
  Future<void>? _readyFuture;

  bool get isReady => _db != null;
  int get entryCount => _entryCount ?? 0;

  Future<void> ensureReady() {
    if (_db != null) return Future<void>.value();
    final pending = _readyFuture;
    if (pending != null) return pending;
    final future = _initialize();
    _readyFuture = future;
    unawaited(future.then<void>(
      (_) {
        if (identical(_readyFuture, future)) _readyFuture = null;
      },
      onError: (Object _) {
        if (identical(_readyFuture, future)) _readyFuture = null;
      },
    ));
    return future;
  }

  Future<void> _initialize() async {
    final dir = await getApplicationSupportDirectory();
    final dictDir = Directory('${dir.path}/dict');
    if (!await dictDir.exists()) await dictDir.create(recursive: true);

    final data = await rootBundle.load(assetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final digest = sha256.convert(bytes).toString().substring(0, 16);
    final file = File('${dictDir.path}/ecdict_mini_$digest.db');

    if (!await file.exists() || await file.length() != bytes.length) {
      await _replaceWithAsset(dictDir, file, bytes);
    }

    try {
      _openAndValidate(file);
    } catch (_) {
      // 损坏/半截文件：删除后重新复制一次。
      if (await file.exists()) await file.delete();
      await _replaceWithAsset(dictDir, file, bytes);
      _openAndValidate(file);
    }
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
          entity.path != target.path &&
          entity.path.contains('ecdict_mini_') &&
          entity.path.endsWith('.db')) {
        await entity.delete();
      }
    }
  }

  void _openAndValidate(File file) {
    final db = sqlite3.open(file.path, mode: OpenMode.readOnly);
    try {
      final check = db.select('PRAGMA quick_check').first.values.first;
      final count = db.select('SELECT COUNT(*) AS c FROM entries').first['c'];
      if (check != 'ok' || (count as int) < 1000) {
        throw const FormatException('词典完整性校验失败');
      }
      _db = db;
      _entryCount = count;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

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
      "SELECT word, phonetic, translation, definition, exchange, tag, bnc, frq "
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
      'SELECT word, phonetic, translation, definition, exchange, tag, bnc, frq '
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
      "SELECT word, phonetic, translation, definition, exchange, tag, bnc, frq "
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
    _readyFuture = null;
  }
}
