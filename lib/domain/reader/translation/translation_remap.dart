import '../epub/epub_document.dart';

/// Computes a monotonic mapping `oldBlockIndex -> newBlockIndex` for unchanged
/// blocks between [oldBlocks] and [newBlocks], matched by `(type, text)`.
///
/// Merged, split, edited, or deleted blocks are omitted from the returned map
/// so stale translations are invalidated instead of appearing on the wrong
/// paragraph.
Map<int, int> remapChapterBlockIndices(
  List<EpubBlock> oldBlocks,
  List<EpubBlock> newBlocks,
) {
  final map = <int, int>{};
  if (oldBlocks.isEmpty || newBlocks.isEmpty) return map;

  bool same(EpubBlock a, EpubBlock b) => a.type == b.type && a.text == b.text;

  var prefix = 0;
  final minLen = oldBlocks.length < newBlocks.length
      ? oldBlocks.length
      : newBlocks.length;
  while (prefix < minLen && same(oldBlocks[prefix], newBlocks[prefix])) {
    map[prefix] = prefix;
    prefix++;
  }

  var oldEnd = oldBlocks.length;
  var newEnd = newBlocks.length;
  while (oldEnd > prefix &&
      newEnd > prefix &&
      same(oldBlocks[oldEnd - 1], newBlocks[newEnd - 1])) {
    oldEnd--;
    newEnd--;
    map[oldEnd] = newEnd;
  }

  final m = oldEnd - prefix;
  final n = newEnd - prefix;
  if (m <= 0 || n <= 0) return map;

  // Use exact LCS DP on moderately sized middle slices; fall back to a
  // monotonic forward queue matcher on very large chapter diffs.
  if (m * n <= 120000) {
    final dp = List<List<int>>.generate(
      m + 1,
      (_) => List<int>.filled(n + 1, 0),
      growable: false,
    );
    for (var i = m - 1; i >= 0; i--) {
      final a = oldBlocks[prefix + i];
      final row = dp[i];
      final nextRow = dp[i + 1];
      for (var j = n - 1; j >= 0; j--) {
        if (same(a, newBlocks[prefix + j])) {
          row[j] = nextRow[j + 1] + 1;
        } else {
          row[j] = nextRow[j] >= row[j + 1] ? nextRow[j] : row[j + 1];
        }
      }
    }
    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (same(oldBlocks[prefix + i], newBlocks[prefix + j])) {
        map[prefix + i] = prefix + j;
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        i++;
      } else {
        j++;
      }
    }
    return map;
  }

  final buckets = <(EpubBlockType, String), List<int>>{};
  for (var j = 0; j < n; j++) {
    final b = newBlocks[prefix + j];
    buckets.putIfAbsent((b.type, b.text), () => <int>[]).add(prefix + j);
  }
  var nextNew = prefix;
  for (var i = 0; i < m; i++) {
    final a = oldBlocks[prefix + i];
    final queue = buckets[(a.type, a.text)];
    if (queue == null) continue;
    for (final candidate in queue) {
      if (candidate >= nextNew) {
        map[prefix + i] = candidate;
        nextNew = candidate + 1;
        break;
      }
    }
  }
  return map;
}

final RegExp _canvasKeyRe = RegExp(r'^canvas:(\d+):(\d+)(?::c(\d+))?$');

/// Remaps chapter/block translation maps (`_translations`, `_sentenceTranslations`,
/// `_deferredTranslations`, `_deferredSentenceTranslations`) from [oldDoc] to
/// [newDoc] and returns the set of physical chapter indices whose block list
/// changed.
Set<int> remapDocumentTranslationMaps({
  required EpubDocument oldDoc,
  required EpubDocument newDoc,
  required Map<String, String> translations,
  required Map<String, List<String>> sentenceTranslations,
  required Map<String, String> deferredTranslations,
  required Map<String, List<String>> deferredSentenceTranslations,
}) {
  final changedChapters = <int>{};
  final blockMapsByChapter = <int, Map<int, int>>{};

  final commonChapters = oldDoc.chapters.length < newDoc.chapters.length
      ? oldDoc.chapters.length
      : newDoc.chapters.length;
  for (var ch = 0; ch < commonChapters; ch++) {
    final oldBlocks = oldDoc.chapters[ch].blocks;
    final newBlocks = newDoc.chapters[ch].blocks;
    var equal = oldBlocks.length == newBlocks.length;
    if (equal) {
      for (var i = 0; i < oldBlocks.length; i++) {
        if (oldBlocks[i].type != newBlocks[i].type ||
            oldBlocks[i].text != newBlocks[i].text) {
          equal = false;
          break;
        }
      }
    }
    if (!equal) {
      changedChapters.add(ch);
      blockMapsByChapter[ch] = remapChapterBlockIndices(oldBlocks, newBlocks);
    }
  }
  for (var ch = commonChapters; ch < oldDoc.chapters.length; ch++) {
    changedChapters.add(ch);
  }
  if (changedChapters.isEmpty) {
    return changedChapters;
  }

  String? remapKey(String key) {
    final match = _canvasKeyRe.firstMatch(key);
    if (match == null) return key;
    final ch = int.parse(match.group(1)!);
    final oldBlk = int.parse(match.group(2)!);
    final cell = match.group(3);
    if (!changedChapters.contains(ch)) return key;
    final blockMap = blockMapsByChapter[ch];
    if (blockMap == null) return null;
    final newBlk = blockMap[oldBlk];
    if (newBlk == null) return null;
    return cell == null ? 'canvas:$ch:$newBlk' : 'canvas:$ch:$newBlk:c$cell';
  }

  void remapStringMap(Map<String, String> target) {
    if (target.isEmpty) return;
    final next = <String, String>{};
    for (final entry in target.entries) {
      final remapped = remapKey(entry.key);
      if (remapped != null) next[remapped] = entry.value;
    }
    target
      ..clear()
      ..addAll(next);
  }

  void remapListMap(Map<String, List<String>> target) {
    if (target.isEmpty) return;
    final next = <String, List<String>>{};
    for (final entry in target.entries) {
      final remapped = remapKey(entry.key);
      if (remapped != null) next[remapped] = entry.value;
    }
    target
      ..clear()
      ..addAll(next);
  }

  remapStringMap(translations);
  remapListMap(sentenceTranslations);
  remapStringMap(deferredTranslations);
  remapListMap(deferredSentenceTranslations);
  return changedChapters;
}
