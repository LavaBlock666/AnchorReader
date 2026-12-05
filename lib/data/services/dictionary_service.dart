import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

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
  static const _version = 1;

  Database? _db;
  int? _entryCount;

  bool get isReady => _db != null;
  int get entryCount => _entryCount ?? 0;

  Future<void> ensureReady() async {
    if (_db != null) return;
    final dir = await getApplicationSupportDirectory();
    final dictDir = Directory('${dir.path}/dict');
    if (!await dictDir.exists()) await dictDir.create(recursive: true);
    final file = File('${dictDir.path}/ecdict_mini_v$_version.db');
    if (!await file.exists() || await file.length() < 100000) {
      final data = await rootBundle.load(assetPath);
      await file.writeAsBytes(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        flush: true,
      );
    }
    _db = sqlite3.open(file.path, mode: OpenMode.readOnly);
    _entryCount = _db!
        .select('SELECT COUNT(*) AS c FROM entries')
        .first['c'] as int;
  }

  Future<DictionaryEntry?> lookup(String raw) async {
    await ensureReady();
    final word = _normalize(raw);
    if (word.isEmpty) return null;
    final exact = _query(word);
    if (exact != null) return exact;

    // 变形词：其他词条的 exchange 里记录了它（p:gave / s:mice / 0:lemma）。
    final inflected = _queryInflected(word);
    if (inflected != null) return inflected;

    // 常见词尾兜底。
    for (final candidate in _lemmaCandidates(word)) {
      final row = _query(candidate);
      if (row != null) {
        return DictionaryEntry(
          word: row.word,
          phonetic: row.phonetic,
          translation: row.translation,
          definition: row.definition,
          exchange: row.exchange,
          matchedFrom: word,
        );
      }
    }
    return null;
  }

  Future<List<DictionaryEntry>> suggest(String prefix, {int limit = 8}) async {
    await ensureReady();
    final clean = _normalize(prefix);
    if (clean.isEmpty) return const [];
    final rows = _db!.select(
      'SELECT word, phonetic, translation, definition, exchange, tag, bnc, frq '
      'FROM entries WHERE word LIKE ? COLLATE NOCASE ORDER BY word LIMIT ?',
      ['$clean%', limit],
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
    final rows = _db!.select(
      'SELECT word, phonetic, translation, definition, exchange, tag, bnc, frq '
      'FROM entries WHERE exchange LIKE ? COLLATE NOCASE '
      'OR exchange LIKE ? COLLATE NOCASE LIMIT 1',
      ['%:$word/%', '%:$word'],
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

  /// ECDICT 的 CSV 用字面量 \\n 表示换行；展示前还原成真实换行。
  static String normalizeDictionaryText(String value) =>
      value.replaceAll('\\n', '\n').replaceAll('\\t', '\t');

  String _fixNewlines(String value) => normalizeDictionaryText(value);

  String _normalize(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll('’', "'")
      .replaceAll(RegExp(r'^[^a-z]+|[^a-z]+$'), '');

  void dispose() {
    _db?.close();
    _db = null;
  }
}
