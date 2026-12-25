import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';

/// Single in-memory inference debug record captured during translation.
@immutable
class TranslationDebugRecord {
  const TranslationDebugRecord({
    required this.id,
    required this.timestamp,
    required this.bookId,
    required this.blockKey,
    required this.sentenceIndex,
    required this.sentenceTotal,
    required this.sourceText,
    required this.taggedSourceText,
    required this.promptUser,
    required this.matchedFixedTerms,
    required this.matchedGuidanceTerms,
    required this.contextEntries,
    required this.styleId,
    required this.temperature,
    required this.topP,
    required this.topK,
    required this.penalty,
    required this.maxTokens,
    required this.contextSize,
    this.promptTokens,
    this.cachedPromptTokens,
    this.outputTokens,
    required this.elapsedMs,
    this.foreignScriptRetried = false,
    this.retryPromptUser,
    required this.rawOutput,
    required this.finalOutput,
    this.warnings = const <String>[],
    this.repairs = const <String>[],
    this.errorMessage,
  });

  final int id;
  final DateTime timestamp;
  final String bookId;
  final String blockKey;
  final int sentenceIndex;
  final int sentenceTotal;
  final String sourceText;
  final String taggedSourceText;
  final String promptUser;
  final List<String> matchedFixedTerms;
  final List<String> matchedGuidanceTerms;
  final List<String> contextEntries;
  final String styleId;
  final double temperature;
  final double topP;
  final int topK;
  final double penalty;
  final int maxTokens;
  final int contextSize;
  final int? promptTokens;
  final int? cachedPromptTokens;
  final int? outputTokens;
  final int elapsedMs;
  final bool foreignScriptRetried;
  final String? retryPromptUser;
  final String rawOutput;
  final String finalOutput;
  final List<String> warnings;
  final List<String> repairs;
  final String? errorMessage;

  bool get hasError => errorMessage != null && errorMessage!.isNotEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'timestamp': timestamp.toUtc().toIso8601String(),
    'bookId': bookId,
    'blockKey': blockKey,
    'sentenceIndex': sentenceIndex,
    'sentenceTotal': sentenceTotal,
    'sourceText': sourceText,
    'taggedSourceText': taggedSourceText,
    'promptUser': promptUser,
    'matchedFixedTerms': matchedFixedTerms,
    'matchedGuidanceTerms': matchedGuidanceTerms,
    'contextEntries': contextEntries,
    'styleId': styleId,
    'temperature': temperature,
    'topP': topP,
    'topK': topK,
    'penalty': penalty,
    'maxTokens': maxTokens,
    'contextSize': contextSize,
    'promptTokens': promptTokens,
    'cachedPromptTokens': cachedPromptTokens,
    'outputTokens': outputTokens,
    'elapsedMs': elapsedMs,
    'foreignScriptRetried': foreignScriptRetried,
    if (retryPromptUser != null) 'retryPromptUser': retryPromptUser,
    'rawOutput': rawOutput,
    'finalOutput': finalOutput,
    'warnings': warnings,
    'repairs': repairs,
    if (errorMessage != null) 'errorMessage': errorMessage,
  };

  String toPrettyJson() =>
      const JsonEncoder.withIndent('  ').convert(toJson());
}

/// In-memory ring buffer storing the most recent [maxRecords] translation
/// inference records. Never persisted to SQLite (zero schema migration).
class TranslationDebugLog {
  TranslationDebugLog({this.maxRecords = defaultMaxRecords});

  static const int defaultMaxRecords = 50;

  final int maxRecords;
  final ListQueue<TranslationDebugRecord> _buffer =
      ListQueue<TranslationDebugRecord>();
  final ValueNotifier<int> _revision = ValueNotifier<int>(0);
  int _nextId = 1;

  ValueListenable<int> get revision => _revision;

  int get length => _buffer.length;
  bool get isEmpty => _buffer.isEmpty;

  /// Returns records sorted newest-first by timestamp (tie-broken by id desc).
  List<TranslationDebugRecord> get records {
    final list = _buffer.toList(growable: false);
    list.sort((a, b) {
      final tsCmp = b.timestamp.compareTo(a.timestamp);
      return tsCmp != 0 ? tsCmp : b.id.compareTo(a.id);
    });
    return list;
  }

  int allocateId() => _nextId++;

  void add(TranslationDebugRecord record) {
    if (maxRecords <= 0) return;
    while (_buffer.length >= maxRecords) {
      _buffer.removeFirst();
    }
    _buffer.addLast(record);
    _revision.value++;
  }

  /// Returns records matching [blockKey], newest-first by timestamp (tie-broken by id desc).
  List<TranslationDebugRecord> recordsForBlock(String blockKey) {
    if (blockKey.isEmpty) return const <TranslationDebugRecord>[];
    final out = <TranslationDebugRecord>[];
    for (final record in _buffer) {
      if (record.blockKey == blockKey) {
        out.add(record);
      }
    }
    out.sort((a, b) {
      final tsCmp = b.timestamp.compareTo(a.timestamp);
      return tsCmp != 0 ? tsCmp : b.id.compareTo(a.id);
    });
    return out;
  }

  bool hasRecordsForBlock(String blockKey) {
    if (blockKey.isEmpty) return false;
    for (final record in _buffer) {
      if (record.blockKey == blockKey) return true;
    }
    return false;
  }

  void clear() {
    if (_buffer.isEmpty) return;
    _buffer.clear();
    _revision.value++;
  }

  String exportAllJson({String? blockKey}) {
    final items = blockKey == null ? records : recordsForBlock(blockKey);
    return const JsonEncoder.withIndent('  ').convert(
      [for (final r in items) r.toJson()],
    );
  }

  void dispose() {
    _revision.dispose();
  }
}
