import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import '../../../domain/reader/epub/epub_document.dart';
import 'epub_parser_service.dart';

/// Two-level cache (L1 in-memory LRU + L2 temp-dir JSON) for parsed [EpubDocument].
///
/// Cold opens parse once in an Isolate and persist JSON asynchronously;
/// subsequent opens restore directly from L1 (~0ms) or L2 JSON without running
/// ZIP decompression, XML parsing, or CSS matching.
class EpubDocumentCache {
  EpubDocumentCache({
    Future<Directory> Function()? cacheDirectoryProvider,
  }) : _cacheDirectoryProvider = cacheDirectoryProvider ?? getTemporaryDirectory;

  static final EpubDocumentCache instance = EpubDocumentCache();

  static const int cacheVersion = 3;
  static const int _maxL1Entries = 2;

  final Future<Directory> Function() _cacheDirectoryProvider;
  final Map<String, EpubDocument> _l1 = <String, EpubDocument>{};
  final List<String> _l1Order = <String>[];

  bool get isL1Empty => _l1.isEmpty;

  bool containsL1ForTest(String filePath) =>
      _l1.keys.any((k) => k.startsWith('$filePath|'));

  String _cacheFileName(String filePath) {
    final digest = sha256.convert(utf8.encode(filePath)).toString();
    return '$digest.json';
  }

  Future<File> _cacheFileFor(String filePath) async {
    final base = await _cacheDirectoryProvider();
    return File('${base.path}/epub_doc_cache/${_cacheFileName(filePath)}');
  }

  void _putL1(String key, EpubDocument doc) {
    _l1[key] = doc;
    _l1Order
      ..remove(key)
      ..add(key);
    while (_l1Order.length > _maxL1Entries) {
      _l1.remove(_l1Order.removeAt(0));
    }
  }

  Future<EpubDocument> loadOrParse(
    String filePath, {
    String? sha256Hint,
  }) async {
    final file = File(filePath);
    final stat = await file.stat();
    final modifiedMs = stat.modified.millisecondsSinceEpoch;
    final l1Key = '$filePath|${stat.size}|$modifiedMs|${sha256Hint ?? ''}|$cacheVersion';
    final l1Hit = _l1[l1Key];
    if (l1Hit != null) {
      _putL1(l1Key, l1Hit);
      return l1Hit;
    }

    final cacheFile = await _cacheFileFor(filePath);
    final cachePath = cacheFile.path;
    final expectedSize = stat.size;

    final outcome = await Isolate.run(() {
      final f = File(cachePath);
      if (f.existsSync()) {
        try {
          final raw = f.readAsStringSync();
          final decoded = jsonDecode(raw);
          if (decoded is Map &&
              decoded['v'] == cacheVersion &&
              decoded['size'] == expectedSize &&
              decoded['mtime'] == modifiedMs &&
              (sha256Hint == null || decoded['sha256'] == sha256Hint)) {
            final docMap = decoded['doc'];
            if (docMap is Map) {
              return (
                doc: EpubDocument.fromJson(Map<String, dynamic>.from(docMap)),
                fromCache: true,
              );
            }
          }
        } catch (_) {
          // Corrupted or stale cache; fall through to full parse.
        }
      }
      final bytes = File(filePath).readAsBytesSync();
      final doc = const EpubParserService().parseBytesSync(bytes);
      return (doc: doc, fromCache: false);
    });

    _putL1(l1Key, outcome.doc);
    if (!outcome.fromCache) {
      unawaited(
        _writeL2Cache(
          cachePath: cachePath,
          expectedSize: expectedSize,
          modifiedMs: modifiedMs,
          sha256Hint: sha256Hint,
          doc: outcome.doc,
        ),
      );
    }
    return outcome.doc;
  }

  Future<void> _writeL2Cache({
    required String cachePath,
    required int expectedSize,
    required int modifiedMs,
    required String? sha256Hint,
    required EpubDocument doc,
  }) async {
    try {
      await Isolate.run(() {
        final target = File(cachePath);
        target.parent.createSync(recursive: true);
        final payload = jsonEncode(<String, Object?>{
          'v': cacheVersion,
          'size': expectedSize,
          'mtime': modifiedMs,
          'sha256': ?sha256Hint,
          'doc': doc.toJson(),
        });
        final tmp = File('$cachePath.tmp');
        tmp.writeAsStringSync(payload, flush: true);
        if (target.existsSync()) target.deleteSync();
        tmp.renameSync(cachePath);
      });
    } catch (_) {
      // Cache persistence is best-effort; never fail book opening.
    }
  }

  Future<void> invalidate(String filePath) async {
    final prefix = '$filePath|';
    _l1.removeWhere((k, _) => k.startsWith(prefix));
    _l1Order.removeWhere((k) => k.startsWith(prefix));
    try {
      final file = await _cacheFileFor(filePath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Future<void> clearAll() async {
    _l1.clear();
    _l1Order.clear();
    try {
      final base = await _cacheDirectoryProvider();
      final dir = Directory('${base.path}/epub_doc_cache');
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (_) {}
  }
}
