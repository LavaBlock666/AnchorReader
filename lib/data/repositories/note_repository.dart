import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../domain/notes/unified_note.dart';

class NoteRepository {
  NoteRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  static const String deletePolicySettingKey = 'notes.delete_policy';
  static const String _migratedSettingKey = 'notes.migrated.v1';
  static const String _detachHighlightsSettingKey =
      'notes.detach_highlights.v1';

  Future<void>? _migrationFuture;

  /// One-time idempotent migration from legacy `GlossaryTerms.note` and
  /// `AppSettings('word.note.*')` entries into [UnifiedNotes], plus detaching
  /// book-internal reading highlights so study notes remain independent.
  Future<void> ensureMigrated() {
    return _migrationFuture ??= _runMigration().catchError((Object _) {
      _migrationFuture = null;
    });
  }

  Future<void> _runMigration() async {
    final flag = await _db.setting(_migratedSettingKey);
    final detached = await _db.setting(_detachHighlightsSettingKey);
    if (flag == '1' && detached == '1') return;

    await _db.transaction(() async {
      final doubleCheck = await _db.setting(_migratedSettingKey);
      if (doubleCheck != '1') {
        final existingNotes = await _db.select(_db.unifiedNotes).get();
        final existingTermKeys = existingNotes
            .where((n) => n.kind == NoteKind.term.key)
            .map((n) => n.targetKey)
            .toSet();
        final existingTextKeys = existingNotes
            .where((n) => n.kind != NoteKind.term.key)
            .map((n) => '${n.bookId ?? ''}|${n.targetKey}')
            .toSet();

        final terms = await _db.select(_db.glossaryTerms).get();
        for (final term in terms) {
          final content = term.note.trim();
          if (content.isEmpty || existingTermKeys.contains(term.id)) continue;
          await _db.into(_db.unifiedNotes).insert(
            UnifiedNotesCompanion.insert(
              id: _uuid.v4(),
              kind: NoteKind.term.key,
              targetKey: term.id,
              targetText: term.source,
              bookId: Value(term.bookId),
              content: content,
              createdAt: term.createdAt,
              updatedAt: term.updatedAt,
            ),
          );
          existingTermKeys.add(term.id);
        }

        final legacySettings = await (_db.select(_db.appSettings)
              ..where((s) => s.key.like('word.note.%')))
            .get();
        final now = DateTime.now();
        for (final row in legacySettings) {
          final rest = row.key.substring('word.note.'.length);
          final dot = rest.indexOf('.');
          if (dot <= 0) continue;
          final scopePart = rest.substring(0, dot);
          final wordText = rest.substring(dot + 1).trim();
          final content = row.value.trim();
          final bookId = scopePart == 'global' ? null : scopePart;
          if (wordText.isNotEmpty && content.isNotEmpty) {
            final normKey = normalizeNoteTargetKey(wordText);
            final dedupeKey = '${bookId ?? ''}|$normKey';
            if (!existingTextKeys.contains(dedupeKey)) {
              await _db.into(_db.unifiedNotes).insert(
                UnifiedNotesCompanion.insert(
                  id: _uuid.v4(),
                  kind: inferNoteKindForText(wordText).key,
                  targetKey: normKey,
                  targetText: wordText,
                  bookId: Value(bookId),
                  content: content,
                  createdAt: now,
                  updatedAt: now,
                ),
              );
              existingTextKeys.add(dedupeKey);
            }
          }
          await (_db.delete(_db.appSettings)
                ..where((s) => s.key.equals(row.key)))
              .go();
        }

        await _db.setSetting(_migratedSettingKey, '1');
      }

      final doubleDetached = await _db.setting(_detachHighlightsSettingKey);
      if (doubleDetached != '1') {
        final linkedHighlights = await (_db.select(_db.readerHighlights)
              ..where((h) => h.noteId.isNotNull()))
            .get();
        final linkedNoteIds = linkedHighlights
            .map((h) => h.noteId)
            .whereType<String>()
            .toSet()
            .toList(growable: false);
        if (linkedNoteIds.isNotEmpty) {
          await (_db.delete(_db.unifiedNotes)
                ..where((n) => n.id.isIn(linkedNoteIds)))
              .go();
          await (_db.update(_db.readerHighlights)
                ..where((h) => h.noteId.isNotNull()))
              .write(const ReaderHighlightsCompanion(noteId: Value(null)));
        }
        await _db.setSetting(_detachHighlightsSettingKey, '1');
      }
    });
  }

  Future<NoteDeletePolicy> getDeletePolicy() async {
    return NoteDeletePolicy.fromKey(await _db.setting(deletePolicySettingKey));
  }

  Stream<NoteDeletePolicy> watchDeletePolicy() {
    return _db
        .watchAllSettings()
        .map((settings) => NoteDeletePolicy.fromKey(settings[deletePolicySettingKey]))
        .distinct();
  }

  Future<void> setDeletePolicy(NoteDeletePolicy policy) async {
    await _db.setSetting(deletePolicySettingKey, policy.key);
  }

  Stream<List<UnifiedNote>> watchAll({NoteKind? kind, String? bookId}) {
    return Stream.fromFuture(ensureMigrated()).asyncExpand((_) {
      final query = _db.select(_db.unifiedNotes)
        ..orderBy([
          (n) => OrderingTerm(
            expression: n.updatedAt,
            mode: OrderingMode.desc,
          ),
        ]);
      if (kind != null) {
        query.where((n) => n.kind.equals(kind.key));
      }
      if (bookId != null) {
        query.where((n) => n.bookId.equals(bookId));
      }
      return query.watch().map((rows) => rows.map(_map).toList(growable: false));
    });
  }

  Future<List<UnifiedNote>> listAll({NoteKind? kind, String? bookId}) async {
    await ensureMigrated();
    final query = _db.select(_db.unifiedNotes)
      ..orderBy([
        (n) => OrderingTerm(expression: n.updatedAt, mode: OrderingMode.desc),
      ]);
    if (kind != null) {
      query.where((n) => n.kind.equals(kind.key));
    }
    if (bookId != null) {
      query.where((n) => n.bookId.equals(bookId));
    }
    final rows = await query.get();
    return rows.map(_map).toList(growable: false);
  }

  Future<UnifiedNote?> findForTerm(String termId) async {
    await ensureMigrated();
    final row = await (_db.select(_db.unifiedNotes)
          ..where(
            (n) => n.kind.equals(NoteKind.term.key) & n.targetKey.equals(termId),
          )
          ..limit(1))
        .getSingleOrNull();
    return row == null ? null : _map(row);
  }

  Future<UnifiedNote?> findForText(String text, {String? bookId}) async {
    await ensureMigrated();
    final key = normalizeNoteTargetKey(text);
    if (key.isEmpty) return null;
    final rows = await (_db.select(_db.unifiedNotes)
          ..where(
            (n) =>
                n.kind.isNotIn([NoteKind.term.key]) & n.targetKey.equals(key),
          )
          ..orderBy([
            (n) => OrderingTerm(
              expression: n.updatedAt,
              mode: OrderingMode.desc,
            ),
          ]))
        .get();
    if (rows.isEmpty) return null;
    if (bookId != null) {
      for (final row in rows) {
        if (row.bookId == bookId) return _map(row);
      }
    }
    for (final row in rows) {
      if (row.bookId == null) return _map(row);
    }
    return _map(rows.first);
  }

  Future<String> getNoteForText(String text, {String? bookId}) async {
    final row = await findForText(text, bookId: bookId);
    return row?.content ?? '';
  }

  Future<void> saveForTerm({
    required String termId,
    required String source,
    String? bookId,
    required String content,
    DateTime? updatedAt,
  }) async {
    await ensureMigrated();
    final clean = content.trim();
    final now = updatedAt ?? DateTime.now();
    await _db.transaction(() async {
      await (_db.update(_db.glossaryTerms)
            ..where((t) => t.id.equals(termId)))
          .write(GlossaryTermsCompanion(note: Value(clean)));

      final existing = await (_db.select(_db.unifiedNotes)
            ..where(
              (n) =>
                  n.kind.equals(NoteKind.term.key) & n.targetKey.equals(termId),
            )
            ..limit(1))
          .getSingleOrNull();

      if (clean.isEmpty) {
        if (existing != null) {
          await (_db.delete(_db.unifiedNotes)
                ..where((n) => n.id.equals(existing.id)))
              .go();
        }
        return;
      }

      if (existing != null) {
        await (_db.update(_db.unifiedNotes)
              ..where((n) => n.id.equals(existing.id)))
            .write(
              UnifiedNotesCompanion(
                targetText: Value(source.trim()),
                bookId: Value(bookId),
                content: Value(clean),
                updatedAt: Value(now),
              ),
            );
      } else {
        await _db.into(_db.unifiedNotes).insert(
          UnifiedNotesCompanion.insert(
            id: _uuid.v4(),
            kind: NoteKind.term.key,
            targetKey: termId,
            targetText: source.trim(),
            bookId: Value(bookId),
            content: clean,
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
    });
  }

  Future<void> saveForText({
    required String targetText,
    String? bookId,
    NoteKind? kind,
    required String content,
  }) async {
    await ensureMigrated();
    final cleanTarget = targetText.trim();
    final key = normalizeNoteTargetKey(cleanTarget);
    if (key.isEmpty) return;
    final cleanContent = content.trim();
    final effectiveKind = kind ?? inferNoteKindForText(cleanTarget);
    final now = DateTime.now();

    await _db.transaction(() async {
      final rows = await (_db.select(_db.unifiedNotes)
            ..where(
              (n) =>
                  n.kind.isNotIn([NoteKind.term.key]) & n.targetKey.equals(key),
            ))
          .get();
      UnifiedNoteRow? existing;
      for (final row in rows) {
        if (row.bookId == bookId) {
          existing = row;
          break;
        }
      }

      if (cleanContent.isEmpty) {
        if (existing != null) {
          await (_db.delete(_db.unifiedNotes)
                ..where((n) => n.id.equals(existing!.id)))
              .go();
        } else if (bookId == null) {
          for (final row in rows) {
            await (_db.delete(_db.unifiedNotes)
                  ..where((n) => n.id.equals(row.id)))
                .go();
          }
        }
        return;
      }

      if (existing != null) {
        await (_db.update(_db.unifiedNotes)
              ..where((n) => n.id.equals(existing!.id)))
            .write(
              UnifiedNotesCompanion(
                kind: Value(effectiveKind.key),
                targetText: Value(cleanTarget),
                content: Value(cleanContent),
                updatedAt: Value(now),
              ),
            );
      } else {
        await _db.into(_db.unifiedNotes).insert(
          UnifiedNotesCompanion.insert(
            id: _uuid.v4(),
            kind: effectiveKind.key,
            targetKey: key,
            targetText: cleanTarget,
            bookId: Value(bookId),
            content: cleanContent,
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
    });
  }

  Future<void> saveById(
    String id,
    String content, {
    DateTime? updatedAt,
  }) async {
    await ensureMigrated();
    final row = await (_db.select(_db.unifiedNotes)
          ..where((n) => n.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return;
    final clean = content.trim();
    if (row.kind == NoteKind.term.key) {
      await saveForTerm(
        termId: row.targetKey,
        source: row.targetText,
        bookId: row.bookId,
        content: clean,
        updatedAt: updatedAt,
      );
      return;
    }
    if (clean.isEmpty) {
      await deleteById(id);
      return;
    }
    await (_db.update(_db.unifiedNotes)..where((n) => n.id.equals(id))).write(
      UnifiedNotesCompanion(
        content: Value(clean),
        updatedAt: Value(updatedAt ?? DateTime.now()),
      ),
    );
  }

  Future<void> updateTimestamp(String id, DateTime timestamp) async {
    await ensureMigrated();
    await (_db.update(_db.unifiedNotes)..where((n) => n.id.equals(id))).write(
      UnifiedNotesCompanion(updatedAt: Value(timestamp)),
    );
  }

  Future<void> deleteById(String id) async {
    await ensureMigrated();
    final row = await (_db.select(_db.unifiedNotes)
          ..where((n) => n.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return;
    await _db.transaction(() async {
      await (_db.delete(_db.unifiedNotes)..where((n) => n.id.equals(id))).go();
      if (row.kind == NoteKind.term.key) {
        await (_db.update(_db.glossaryTerms)
              ..where((t) => t.id.equals(row.targetKey)))
            .write(const GlossaryTermsCompanion(note: Value('')));
      }
    });
  }

  /// Coordinates cleanup when one or more glossary terms are deleted.
  Future<void> onTermsDeleted(
    List<({String id, String source, String? bookId})> deletedTerms,
  ) async {
    if (deletedTerms.isEmpty) return;
    await ensureMigrated();
    final policy = await getDeletePolicy();
    final termIds = deletedTerms.map((t) => t.id).toSet();
    final byId = {for (final t in deletedTerms) t.id: t};

    await _db.transaction(() async {
      final rows = await (_db.select(_db.unifiedNotes)
            ..where(
              (n) =>
                  n.kind.equals(NoteKind.term.key) &
                  n.targetKey.isIn(termIds.toList()),
            ))
          .get();
      if (rows.isEmpty) return;

      if (policy == NoteDeletePolicy.cascade) {
        await (_db.delete(_db.unifiedNotes)
              ..where(
                (n) =>
                    n.kind.equals(NoteKind.term.key) &
                    n.targetKey.isIn(termIds.toList()),
              ))
            .go();
        return;
      }

      final now = DateTime.now();
      for (final row in rows) {
        final term = byId[row.targetKey];
        final sourceText = term?.source ?? row.targetText;
        final textKey = normalizeNoteTargetKey(sourceText);
        final nextKind = inferNoteKindForText(sourceText);
        final existingText = await (_db.select(_db.unifiedNotes)
              ..where(
                (n) =>
                    n.kind.isNotIn([NoteKind.term.key]) &
                    n.targetKey.equals(textKey) &
                    (row.bookId == null
                        ? n.bookId.isNull()
                        : n.bookId.equals(row.bookId!)),
              )
              ..limit(1))
            .getSingleOrNull();
        if (existingText != null) {
          // Preserve both without losing content if a standalone note already exists.
          final merged = existingText.content == row.content
              ? existingText.content
              : '${existingText.content}\n\n${row.content}';
          await (_db.update(_db.unifiedNotes)
                ..where((n) => n.id.equals(existingText.id)))
              .write(
                UnifiedNotesCompanion(
                  content: Value(merged),
                  updatedAt: Value(now),
                ),
              );
          await (_db.delete(_db.unifiedNotes)
                ..where((n) => n.id.equals(row.id)))
              .go();
        } else {
          await (_db.update(_db.unifiedNotes)
                ..where((n) => n.id.equals(row.id)))
              .write(
                UnifiedNotesCompanion(
                  kind: Value(nextKind.key),
                  targetKey: Value(textKey),
                  targetText: Value(sourceText),
                  updatedAt: Value(now),
                ),
              );
        }
      }
    });
  }

  /// Unconditionally deletes all non-term notes matching [word].
  Future<void> deleteAllForText(String word) async {
    await ensureMigrated();
    final key = normalizeNoteTargetKey(word);
    if (key.isEmpty) return;
    await (_db.delete(_db.unifiedNotes)
          ..where(
            (n) =>
                n.kind.isNotIn([NoteKind.term.key]) & n.targetKey.equals(key),
          ))
        .go();
  }

  /// Coordinates cleanup when a word favorite is removed.
  Future<void> onFavoriteWordRemoved(String word) async {
    await ensureMigrated();
    final policy = await getDeletePolicy();
    if (policy == NoteDeletePolicy.keep) return;
    await deleteAllForText(word);
  }

  UnifiedNote _map(UnifiedNoteRow row) {
    return UnifiedNote(
      id: row.id,
      kind: NoteKind.fromKey(row.kind),
      targetKey: row.targetKey,
      targetText: row.targetText,
      bookId: row.bookId,
      content: row.content,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
    );
  }
}
