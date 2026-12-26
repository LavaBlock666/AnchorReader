import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../domain/glossary/glossary_codec.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/punctuation_normalizer.dart';
import '../../domain/glossary/term_type.dart';
import '../../domain/translation/translation_result.dart';
import 'note_repository.dart';

class GlossaryImportSummary {
  const GlossaryImportSummary({
    required this.inserted,
    required this.overwritten,
    required this.skipped,
  });

  final int inserted;
  final int overwritten;
  final int skipped;
}

class GlossaryRepository {
  GlossaryRepository(this._db, [NoteRepository? notes])
      : _notes = notes ?? NoteRepository(_db);

  final AppDatabase _db;
  final NoteRepository _notes;
  static const _uuid = Uuid();

  static String _defaultKey(String field, String? bookId) => bookId == null
      ? 'glossary.default.$field'
      : 'glossary.default.book.$bookId.$field';

  Future<GlossaryDefaults> getDefaults({String? bookId}) async {
    final allTypes = await types(bookId: bookId);
    final rawType =
        await _db.setting(_defaultKey('type_key', bookId)) ??
        await _db.setting(_defaultKey('type_key', null));
    final validType = rawType != null && allTypes.any((t) => t.key == rawType)
        ? rawType
        : 'character';
    final rawCase =
        await _db.setting(_defaultKey('case_sensitive', bookId)) ??
        await _db.setting(_defaultKey('case_sensitive', null));
    final rawActive =
        await _db.setting(_defaultKey('active', bookId)) ??
        await _db.setting(_defaultKey('active', null));
    final rawScope =
        await _db.setting(_defaultKey('scope', bookId)) ??
        await _db.setting(_defaultKey('scope', null));
    return GlossaryDefaults(
      typeKey: validType,
      caseSensitive: rawCase == null ? true : rawCase == '1',
      active: rawActive == null ? true : rawActive == '1',
      scope: rawScope == 'collection'
          ? GlossaryScope.collection
          : GlossaryScope.book,
    );
  }

  Future<void> saveDefaults(
    GlossaryDefaults defaults, {
    String? bookId,
  }) async {
    await _db.setSetting(_defaultKey('type_key', bookId), defaults.typeKey);
    await _db.setSetting(
      _defaultKey('case_sensitive', bookId),
      defaults.caseSensitive ? '1' : '0',
    );
    await _db.setSetting(
      _defaultKey('active', bookId),
      defaults.active ? '1' : '0',
    );
    await _db.setSetting(
      _defaultKey('scope', bookId),
      defaults.scope == GlossaryScope.collection ? 'collection' : 'book',
    );
  }

  Future<GlossaryBookSettingsSnapshot> exportBookSettings(String bookId) async {
    final defaults = await getDefaults(bookId: bookId);
    final allTypes = await types(bookId: bookId);
    final defaultTypeLabel = allTypes
        .where((t) => t.key == defaults.typeKey)
        .map((t) => t.label)
        .firstOrNull ??
        termTypeLabelFor(defaults.typeKey);
    final customTypes = <String>[
      for (final t in allTypes)
        if (!t.isBuiltIn) t.label,
    ];
    final optionsByTypeLabel = <String, List<GlossaryAttributeOptionDef>>{};
    for (final t in allTypes) {
      final defs = await attributeDefs(
        bookId: bookId,
        collectionId: null,
        typeKey: t.key,
        scope: GlossaryScope.book,
      );
      if (defs.isEmpty) continue;
      optionsByTypeLabel[t.label] = [
        for (final row in defs)
          GlossaryAttributeOptionDef(
            label: row.label,
            defaultValue: row.defaultValue,
          ),
      ];
    }
    return GlossaryBookSettingsSnapshot(
      defaults: defaults,
      defaultTypeLabel: defaultTypeLabel,
      customTypes: customTypes,
      optionsByTypeLabel: optionsByTypeLabel,
    );
  }

  Future<void> applyBookSettings(
    String bookId,
    GlossaryBookSettingsSnapshot snapshot,
  ) async {
    await _db.transaction(() async {
      final allTypes = (await types(bookId: bookId)).toList();
      final byLabel = <String, TermTypeDef>{
        for (final t in allTypes) t.label.trim().toLowerCase(): t,
      };

      Future<TermTypeDef> ensureTypeLabel(String rawLabel) async {
        final clean = rawLabel.trim();
        final existing = byLabel[clean.toLowerCase()];
        if (existing != null) return existing;
        final created = await addCustomType(clean, bookId: bookId);
        byLabel[clean.toLowerCase()] = created;
        allTypes.add(created);
        return created;
      }

      for (final label in snapshot.customTypes) {
        if (label.trim().isEmpty) continue;
        await ensureTypeLabel(label);
      }
      for (final label in snapshot.optionsByTypeLabel.keys) {
        if (label.trim().isEmpty) continue;
        await ensureTypeLabel(label);
      }

      final defaultType = await ensureTypeLabel(snapshot.defaultTypeLabel);
      await saveDefaults(
        snapshot.defaults.copyWith(typeKey: defaultType.key),
        bookId: bookId,
      );

      for (final entry in snapshot.optionsByTypeLabel.entries) {
        final typeDef = await ensureTypeLabel(entry.key);
        final existingDefs = await attributeDefs(
          bookId: bookId,
          collectionId: null,
          typeKey: typeDef.key,
          scope: GlossaryScope.book,
        );
        final existingByLabel = <String, TermAttributeDefRow>{
          for (final d in existingDefs) d.label.trim().toLowerCase(): d,
        };
        for (final opt in entry.value) {
          final cleanOpt = opt.label.trim();
          if (cleanOpt.isEmpty) continue;
          final found = existingByLabel[cleanOpt.toLowerCase()];
          if (found != null) {
            if (found.defaultValue != opt.defaultValue.trim()) {
              await updateAttributeDefDefaultValue(found.id, opt.defaultValue);
            }
          } else {
            final inserted = await addAttributeDef(
              bookId: bookId,
              collectionId: null,
              typeKey: typeDef.key,
              label: cleanOpt,
              scope: GlossaryScope.book,
              defaultValue: opt.defaultValue,
            );
            existingByLabel[cleanOpt.toLowerCase()] = inserted;
          }
        }
      }
    });
  }

  Stream<List<GlossaryTerm>> watchForBook(
    String bookId, {
    bool deduplicate = true,
  }) {
    final controller = StreamController<List<GlossaryTerm>>();
    StreamSubscription<BookRow?>? outerSub;
    StreamSubscription<List<GlossaryTermRow>>? innerSub;
    var generation = 0;

    controller.onListen = () {
      final bookQuery = _db.select(_db.books)
        ..where((book) => book.id.equals(bookId));
      outerSub = bookQuery
          .watchSingleOrNull()
          .distinct(
            (prev, next) =>
                prev?.id == next?.id && prev?.collectionId == next?.collectionId,
          )
          .listen(
            (book) {
              final currentGen = ++generation;
              unawaited(innerSub?.cancel());
              innerSub = null;
              if (book == null) {
                if (!controller.isClosed) {
                  controller.add(const <GlossaryTerm>[]);
                }
                return;
              }
              innerSub = _termsQuery(book).watch().listen(
                (rows) async {
                  try {
                    final hydrated = await _hydrate(
                      rows,
                      deduplicate: deduplicate,
                    );
                    if (currentGen == generation && !controller.isClosed) {
                      controller.add(hydrated);
                    }
                  } catch (error, stackTrace) {
                    if (currentGen == generation && !controller.isClosed) {
                      controller.addError(error, stackTrace);
                    }
                  }
                },
                onError: (Object error, StackTrace stackTrace) {
                  if (currentGen == generation && !controller.isClosed) {
                    controller.addError(error, stackTrace);
                  }
                },
              );
            },
            onError: (Object error, StackTrace stackTrace) {
              if (!controller.isClosed) {
                controller.addError(error, stackTrace);
              }
            },
          );
    };

    controller.onCancel = () async {
      generation++;
      final futures = <Future<void>>[
        ?innerSub?.cancel(),
        ?outerSub?.cancel(),
      ];
      innerSub = null;
      outerSub = null;
      if (futures.isNotEmpty) {
        await Future.wait(futures);
      }
    };

    return controller.stream;
  }

  Stream<List<GlossaryTerm>> watchManageableForBook(String bookId) =>
      watchForBook(bookId, deduplicate: false);

  Stream<({String? collectionId, String? collectionName})?> watchBookCollection(
    String bookId,
  ) {
    final query = _db.select(_db.books).join([
      leftOuterJoin(
        _db.collections,
        _db.collections.id.equalsExp(_db.books.collectionId),
      ),
    ])
      ..where(_db.books.id.equals(bookId));
    return query.watch().map((rows) {
      if (rows.isEmpty) return null;
      final row = rows.first;
      final book = row.readTable(_db.books);
      final collection = row.readTableOrNull(_db.collections);
      return (
        collectionId: book.collectionId,
        collectionName: collection?.name,
      );
    });
  }

  Future<List<GlossaryTerm>> termsForBook(String bookId) async {
    final book = await _db.bookById(bookId);
    if (book == null) return const <GlossaryTerm>[];
    return _hydrate(await _termsQuery(book).get());
  }

  Future<String> getStudyNoteForTerm(String termId) async {
    return (await _notes.findForTerm(termId))?.content ?? '';
  }

  Future<void> updateNoteForWord(
    String bookId,
    String word,
    String note,
  ) async {
    final terms = await termsForBook(bookId);
    GlossaryTerm? match;
    for (final term in terms) {
      if (term.source == word) {
        match = term;
        break;
      }
    }
    match ??= () {
      for (final term in terms) {
        if (term.source.toLowerCase() == word.toLowerCase()) return term;
      }
      return null;
    }();
    if (match == null) return;
    await _notes.saveForTerm(
      termId: match.id,
      source: match.source,
      bookId: match.bookId,
      content: note.trim(),
    );
  }

  Future<GlossaryTerm> upsert({
    String? id,
    required String? bookId,
    String? collectionId,
    required GlossaryTermDraft draft,
    DateTime? timestampOverride,
  }) async {
    final now = timestampOverride ?? DateTime.now();
    final existing = id == null
        ? null
        : await (_db.select(_db.glossaryTerms)
              ..where((term) => term.id.equals(id)))
            .getSingleOrNull();
    final termId = id ?? _uuid.v4();

    String? effectiveBookId;
    String? effectiveCollectionId;
    switch (draft.scope) {
      case GlossaryScope.book:
        if (bookId == null) throw ArgumentError('本书术语必须提供 bookId。');
        effectiveBookId = bookId;
      case GlossaryScope.collection:
        if (collectionId == null) {
          throw ArgumentError('本合集术语必须提供 collectionId。');
        }
        effectiveCollectionId = collectionId;
      case GlossaryScope.global:
        throw ArgumentError('不再支持新建全局术语；请选择本书或本合集。');
    }

    final isGuidance = draft.mode == GlossaryTermMode.guidance;
    final attributes = isGuidance
        ? const <String, String>{}
        : <String, String>{
            for (final entry in draft.attributes.entries)
              if (entry.value.trim().isNotEmpty) entry.key: entry.value.trim(),
          };
    final effectiveVariants = isGuidance ? const <String>[] : draft.variants;
    final effectiveNote = isGuidance ? '' : draft.note.trim();
    final sourceAliases = draft.sourceAliases
        .map((alias) => alias.trim())
        .where((alias) => alias.isNotEmpty)
        .toSet()
        .toList(growable: false);
    await _db.into(_db.glossaryTerms).insertOnConflictUpdate(
      GlossaryTermsCompanion.insert(
        id: termId,
        bookId: Value(effectiveBookId),
        collectionId: Value(effectiveCollectionId),
        source: draft.source.trim(),
        target: draft.target.trim(),
        type: draft.typeKey,
        mode: Value(draft.mode.id),
        groupName: Value(draft.groupName.trim()),
        note: Value(effectiveNote),
        priority: Value(draft.priority),
        active: Value(draft.active),
        caseSensitive: Value(draft.caseSensitive),
        sourceAliases: Value(jsonEncode(sourceAliases)),
        attributes: Value(jsonEncode(attributes)),
        gender: Value(attributes['gender']),
        species: Value(attributes['species']),
        isNonhuman: Value(attributes['nonhuman'] == 'yes'),
        region: Value(attributes['region']),
        orgKind: Value(attributes['org_kind']),
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
      ),
    );

    if (!isGuidance) {
      await _recordOptionValues(
        bookId: effectiveBookId,
        collectionId: effectiveCollectionId,
        typeKey: draft.typeKey,
        attributes: attributes,
      );
    }

    await (_db.delete(_db.termVariants)
          ..where((variant) => variant.termId.equals(termId)))
        .go();
    for (final variant in effectiveVariants) {
      final clean = variant.trim();
      if (clean.isEmpty) continue;
      await _db.into(_db.termVariants).insert(
        TermVariantsCompanion.insert(
          id: _uuid.v4(),
          termId: termId,
          wrongText: clean,
          createdAt: now,
        ),
      );
    }

    final row = await (_db.select(_db.glossaryTerms)
          ..where((term) => term.id.equals(termId)))
        .getSingle();
    final variantRows = await _variantRowsForTerm(termId);
    return _map(row, variantRows, await _typeLabels());
  }

  Future<void> delete(String id) async {
    await deleteMany(<String>[id]);
  }

  Future<GlossaryTerm?> findMatchingTermForBook(
    String bookId,
    String word, {
    bool includeInactive = true,
  }) async {
    final clean = word.trim();
    if (clean.isEmpty) return null;
    final lower = clean.toLowerCase();
    final sensitiveKeys = normalizedTermMatchKeys(clean, caseSensitive: true)
        .toSet();
    final sensitiveCompact = normalizeTermCompact(clean, caseSensitive: true);
    final insensitiveKeys = normalizedTermMatchKeys(clean, caseSensitive: false)
        .toSet();
    final insensitiveCompact = normalizeTermCompact(
      clean,
      caseSensitive: false,
    );
    final terms = await termsForBook(bookId);

    bool matchesNormalized(
      String candidate, {
      required bool caseSensitive,
    }) {
      final queryKeys = caseSensitive ? sensitiveKeys : insensitiveKeys;
      final queryCompact =
          caseSensitive ? sensitiveCompact : insensitiveCompact;
      if (queryCompact.isEmpty) return false;
      final candidateKeys = normalizedTermMatchKeys(
        candidate,
        caseSensitive: caseSensitive,
      );
      for (final key in candidateKeys) {
        if (queryKeys.contains(key)) return true;
      }
      return normalizeTermCompact(
            candidate,
            caseSensitive: caseSensitive,
          ) ==
          queryCompact;
    }

    GlossaryTerm? findIn(Iterable<GlossaryTerm> pool) {
      // 1. Exact case-sensitive match.
      for (final term in pool) {
        if (term.source == clean ||
            term.resolvedSourceAliases.contains(clean)) {
          return term;
        }
      }
      // 2. Punctuation-ignored, case-sensitive match.
      if (sensitiveCompact.isNotEmpty) {
        for (final term in pool) {
          if (matchesNormalized(term.source, caseSensitive: true) ||
              term.resolvedSourceAliases.any(
                (alias) => matchesNormalized(alias, caseSensitive: true),
              )) {
            return term;
          }
        }
      }
      // 3. Case-insensitive match (exact or punctuation-ignored) for terms
      //    that do not require case sensitivity.
      for (final term in pool) {
        if (term.caseSensitive) continue;
        if (term.source.toLowerCase() == lower ||
            term.resolvedSourceAliases
                .any((alias) => alias.toLowerCase() == lower) ||
            matchesNormalized(term.source, caseSensitive: false) ||
            term.resolvedSourceAliases.any(
              (alias) => matchesNormalized(alias, caseSensitive: false),
            )) {
          return term;
        }
      }
      return null;
    }

    final activeMatch = findIn(terms.where((term) => term.active));
    if (activeMatch != null || !includeInactive) return activeMatch;
    return findIn(terms.where((term) => !term.active));
  }

  Future<int> deleteMany(Iterable<String> ids) async {
    final idList = ids.toSet().toList(growable: false);
    if (idList.isEmpty) return 0;
    final existing = await (_db.select(_db.glossaryTerms)
          ..where((term) => term.id.isIn(idList)))
        .get();
    final deletedCount = await _db.transaction(() async {
      await (_db.delete(_db.termVariants)
            ..where((variant) => variant.termId.isIn(idList)))
          .go();
      return (_db.delete(_db.glossaryTerms)
            ..where((term) => term.id.isIn(idList)))
          .go();
    });
    if (existing.isNotEmpty) {
      await _notes.onTermsDeleted([
        for (final row in existing)
          (id: row.id, source: row.source, bookId: row.bookId),
      ]);
    }
    return deletedCount;
  }

  Future<int> setActiveMany(Iterable<String> ids, bool active) async {
    final idList = ids.toSet().toList(growable: false);
    if (idList.isEmpty) return 0;
    return _db.transaction(() async {
      return (_db.update(_db.glossaryTerms)
            ..where((term) => term.id.isIn(idList)))
          .write(
            GlossaryTermsCompanion(
              active: Value(active),
              updatedAt: Value(DateTime.now()),
            ),
          );
    });
  }

  Future<int> updateTypeMany(
    Iterable<String> ids, {
    required String typeKey,
  }) async {
    final idList = ids.toSet().toList(growable: false);
    if (idList.isEmpty) return 0;
    return _db.transaction(() async {
      return (_db.update(_db.glossaryTerms)
            ..where((term) => term.id.isIn(idList)))
          .write(
            GlossaryTermsCompanion(
              type: Value(typeKey),
              updatedAt: Value(DateTime.now()),
            ),
          );
    });
  }

  Future<int> updateGroupMany(
    Iterable<String> ids, {
    required String groupName,
  }) async {
    final idList = ids.toSet().toList(growable: false);
    if (idList.isEmpty) return 0;
    final cleanGroup = groupName.trim();
    return _db.transaction(() async {
      return (_db.update(_db.glossaryTerms)
            ..where((term) => term.id.isIn(idList)))
          .write(
            GlossaryTermsCompanion(
              groupName: Value(cleanGroup),
              updatedAt: Value(DateTime.now()),
            ),
          );
    });
  }

  Future<List<String>> groupNames({
    required String bookId,
    String? collectionId,
  }) async {
    final rows = await (_db.select(_db.glossaryTerms)
          ..where(
            (term) =>
                term.bookId.equals(bookId) |
                (collectionId == null
                    ? const Constant(false)
                    : term.collectionId.equals(collectionId)),
          ))
        .get();
    final names = rows
        .map((row) => row.groupName.trim())
        .where((name) => name.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    return names;
  }

  Future<int> updateScopeMany(
    Iterable<String> ids, {
    required GlossaryScope scope,
    required String? bookId,
    required String? collectionId,
  }) async {
    final idList = ids.toSet().toList(growable: false);
    if (idList.isEmpty) return 0;
    String? effectiveBookId;
    String? effectiveCollectionId;
    switch (scope) {
      case GlossaryScope.book:
        if (bookId == null) throw ArgumentError('本书术语必须提供 bookId。');
        effectiveBookId = bookId;
      case GlossaryScope.collection:
        if (collectionId == null) {
          throw ArgumentError('本合集术语必须提供 collectionId。');
        }
        effectiveCollectionId = collectionId;
      case GlossaryScope.global:
        throw ArgumentError('不再支持全局范围；请选择本书或本合集。');
    }
    return _db.transaction(() async {
      return (_db.update(_db.glossaryTerms)
            ..where((term) => term.id.isIn(idList)))
          .write(
            GlossaryTermsCompanion(
              bookId: Value(effectiveBookId),
              collectionId: Value(effectiveCollectionId),
              updatedAt: Value(DateTime.now()),
            ),
          );
    });
  }

  Future<GlossaryImportSummary> importDrafts({
    required String bookId,
    String? collectionId,
    required List<GlossaryImportEntry> entries,
    required GlossaryScope defaultScope,
    GlossaryImportConflictPolicy conflictPolicy =
        GlossaryImportConflictPolicy.skip,
  }) async {
    if (entries.isEmpty) {
      return const GlossaryImportSummary(
        inserted: 0,
        overwritten: 0,
        skipped: 0,
      );
    }

    return _db.transaction(() async {
      final allTypes = await types(bookId: bookId);
      final typesByKey = <String, TermTypeDef>{
        for (final type in allTypes) type.key: type,
      };
      final typesByLabel = <String, TermTypeDef>{
        for (final type in allTypes) type.label.trim().toLowerCase(): type,
      };

      final existingRows = await (_db.select(_db.glossaryTerms)
            ..where(
              (term) =>
                  term.bookId.equals(bookId) |
                  (collectionId == null
                      ? const Constant(false)
                      : term.collectionId.equals(collectionId)),
            ))
          .get();
      final existingByKey = <String, String>{};
      for (final row in existingRows) {
        final scope = row.bookId != null
            ? GlossaryScope.book
            : GlossaryScope.collection;
        final key = '${scope.name}|${row.source.trim().toLowerCase()}';
        existingByKey[key] = row.id;
      }

      var inserted = 0;
      var overwritten = 0;
      var skipped = 0;
      final baseTime = DateTime.now();
      var orderIndex = 0;

      for (final entry in entries) {
        final draft = entry.draft;
        final cleanSource = draft.source.trim();
        final cleanTarget = draft.target.trim();
        if (cleanSource.isEmpty || cleanTarget.isEmpty) {
          skipped++;
          continue;
        }
        final entryTimestamp = baseTime.subtract(Duration(seconds: orderIndex));
        orderIndex++;

        final GlossaryScope effectiveScope;
        if (entry.rawScope == 'collection' && collectionId != null) {
          effectiveScope = GlossaryScope.collection;
        } else if (entry.rawScope == 'book') {
          effectiveScope = GlossaryScope.book;
        } else if (defaultScope == GlossaryScope.collection &&
            collectionId != null) {
          effectiveScope = GlossaryScope.collection;
        } else {
          effectiveScope = GlossaryScope.book;
        }

        TermTypeDef? resolvedType = typesByKey[draft.typeKey];
        resolvedType ??= typesByLabel[draft.typeLabel.trim().toLowerCase()];
        resolvedType ??= typesByLabel[draft.typeKey.trim().toLowerCase()];
        if (resolvedType == null) {
          final label = draft.typeLabel.trim().isNotEmpty
              ? draft.typeLabel.trim()
              : draft.typeKey.trim();
          final customKey = 'custom_${_uuid.v4().substring(0, 8)}';
          await _db.into(_db.customTermTypes).insert(
            CustomTermTypesCompanion.insert(
              key: customKey,
              bookId: Value(bookId),
              label: label,
              createdAt: entryTimestamp,
            ),
          );
          resolvedType = TermTypeDef(key: customKey, label: label);
          typesByKey[customKey] = resolvedType;
          typesByLabel[label.toLowerCase()] = resolvedType;
        }

        final normalizedDraft = GlossaryTermDraft(
          source: cleanSource,
          target: cleanTarget,
          typeKey: resolvedType.key,
          typeLabel: resolvedType.label,
          mode: draft.mode,
          scope: effectiveScope,
          groupName: draft.groupName.trim(),
          note: draft.note.trim(),
          priority: draft.priority,
          active: draft.active,
          caseSensitive: draft.caseSensitive,
          attributes: draft.attributes,
          sourceAliases: draft.sourceAliases,
          variants: draft.variants,
        );

        final conflictKey =
            '${effectiveScope.name}|${cleanSource.toLowerCase()}';
        final existingId = existingByKey[conflictKey];
        if (existingId != null) {
          if (conflictPolicy == GlossaryImportConflictPolicy.skip) {
            skipped++;
            continue;
          }
          await upsert(
            id: existingId,
            bookId: bookId,
            collectionId: collectionId,
            draft: normalizedDraft,
            timestampOverride: entryTimestamp,
          );
          overwritten++;
        } else {
          final created = await upsert(
            bookId: bookId,
            collectionId: collectionId,
            draft: normalizedDraft,
            timestampOverride: entryTimestamp,
          );
          existingByKey[conflictKey] = created.id;
          inserted++;
        }
      }

      return GlossaryImportSummary(
        inserted: inserted,
        overwritten: overwritten,
        skipped: skipped,
      );
    });
  }

  Future<Map<String, List<String>>> variantsForTerms(
    Iterable<String> termIds,
  ) async {
    final ids = termIds.toList();
    if (ids.isEmpty) return const <String, List<String>>{};
    final rows = await (_db.select(_db.termVariants)
          ..where((variant) => variant.termId.isIn(ids)))
        .get();
    final result = <String, List<String>>{};
    for (final row in rows) {
      result.putIfAbsent(row.termId, () => <String>[]).add(row.wrongText);
    }
    return result;
  }

  Future<List<TermTypeDef>> types({String? bookId}) async {
    final query = _db.select(_db.customTermTypes);
    if (bookId != null) {
      query.where((t) => t.bookId.isNull() | t.bookId.equals(bookId));
    }
    final custom = await query.get();
    return <TermTypeDef>[
      ...builtInTermTypes,
      ...custom.map(
        (row) => TermTypeDef(key: row.key, label: row.label),
      ),
    ];
  }

  Future<TermTypeDef> addCustomType(String label, {String? bookId}) async {
    final clean = label.trim();
    if (clean.isEmpty) throw ArgumentError('类型名称不能为空。');
    final existing = await types(bookId: bookId);
    for (final t in existing) {
      if (t.label.trim().toLowerCase() == clean.toLowerCase()) return t;
    }
    final key = 'custom_${_uuid.v4().substring(0, 8)}';
    await _db.into(_db.customTermTypes).insert(
      CustomTermTypesCompanion.insert(
        key: key,
        bookId: Value(bookId),
        label: clean,
        createdAt: DateTime.now(),
      ),
    );
    return TermTypeDef(key: key, label: clean);
  }

  Future<void> deleteCustomType(String key) async {
    await _db.transaction(() async {
      await (_db.update(_db.glossaryTerms)..where((t) => t.type.equals(key)))
          .write(const GlossaryTermsCompanion(type: Value('term')));
      await (_db.delete(_db.termAttributeDefs)
            ..where((d) => d.typeKey.equals(key)))
          .go();
      await (_db.delete(_db.termOptionValues)
            ..where((v) => v.typeKey.equals(key)))
          .go();
      await (_db.delete(_db.customTermTypes)..where((c) => c.key.equals(key)))
          .go();
    });
  }

  Future<List<TermAttributeDefRow>> attributeDefs({
    required String? bookId,
    required String? collectionId,
    required String typeKey,
    required GlossaryScope scope,
  }) {
    final query = _db.select(_db.termAttributeDefs)
      ..where((def) => def.typeKey.equals(typeKey));
    switch (scope) {
      case GlossaryScope.book:
        query.where(
          (def) => def.bookId.equals(bookId ?? '') & def.collectionId.isNull(),
        );
      case GlossaryScope.collection:
        query.where(
          (def) =>
              def.collectionId.equals(collectionId ?? '') &
              def.bookId.isNull(),
        );
      case GlossaryScope.global:
        query.where(
          (def) => def.bookId.isNull() & def.collectionId.isNull(),
        );
    }
    query.orderBy([
      (def) => OrderingTerm(expression: def.sortOrder),
      (def) => OrderingTerm(expression: def.createdAt),
    ]);
    return query.get();
  }

  Future<TermAttributeDefRow> addAttributeDef({
    required String? bookId,
    required String? collectionId,
    required String typeKey,
    required String label,
    required GlossaryScope scope,
    String defaultValue = '',
  }) async {
    final clean = label.trim();
    if (clean.isEmpty) throw ArgumentError('选项名称不能为空。');
    final existing = await attributeDefs(
      bookId: bookId,
      collectionId: collectionId,
      typeKey: typeKey,
      scope: scope,
    );
    for (final def in existing) {
      if (def.label == clean) return def;
    }
    final id = _uuid.v4();
    await _db.into(_db.termAttributeDefs).insert(
      TermAttributeDefsCompanion.insert(
        id: id,
        bookId: Value(scope == GlossaryScope.book ? bookId : null),
        collectionId: Value(
          scope == GlossaryScope.collection ? collectionId : null,
        ),
        typeKey: typeKey,
        optionKey: clean,
        label: clean,
        defaultValue: Value(defaultValue.trim()),
        sortOrder: Value(existing.length),
        createdAt: DateTime.now(),
      ),
    );
    return (_db.select(_db.termAttributeDefs)
          ..where((def) => def.id.equals(id)))
        .getSingle();
  }

  Future<void> updateAttributeDefDefaultValue(
    String id,
    String defaultValue,
  ) async {
    await (_db.update(_db.termAttributeDefs)..where((row) => row.id.equals(id)))
        .write(TermAttributeDefsCompanion(defaultValue: Value(defaultValue.trim())));
  }

  Future<void> deleteAttributeDef(String id) async {
    final def = await (_db.select(_db.termAttributeDefs)
          ..where((row) => row.id.equals(id)))
        .getSingleOrNull();
    if (def == null) return;
    await (_db.delete(_db.termAttributeDefs)
          ..where((row) => row.id.equals(id)))
        .go();
    // Forgetting the option also drops its remembered values; already-saved
    // terms keep their attributes untouched.
    await (_db.delete(_db.termOptionValues)..where(
          (row) =>
              (def.bookId == null
                  ? row.bookId.isNull()
                  : row.bookId.equals(def.bookId!)) &
              (def.collectionId == null
                  ? row.collectionId.isNull()
                  : row.collectionId.equals(def.collectionId!)) &
              row.typeKey.equals(def.typeKey) &
              row.optionKey.equals(def.optionKey),
        ))
        .go();
  }


  /// Previously entered values for one option, most-used first. Values saved on
  /// a book term and on the book's collection both feed the suggestions.
  Future<List<String>> optionValues({
    required String? bookId,
    required String? collectionId,
    required String typeKey,
    required String optionKey,
  }) async {
    final rows = await (_db.select(_db.termOptionValues)..where(
          (row) =>
              row.typeKey.equals(typeKey) & row.optionKey.equals(optionKey),
        ))
        .get();
    final merged = <String, ({int count, DateTime last})>{};
    for (final row in rows) {
      final inBook = bookId != null && row.bookId == bookId;
      final inCollection =
          collectionId != null && row.collectionId == collectionId;
      if (!inBook && !inCollection) continue;
      final current = merged[row.value];
      merged[row.value] = (
        count: (current?.count ?? 0) + row.useCount,
        last: current == null || row.lastUsedAt.isAfter(current.last)
            ? row.lastUsedAt
            : current.last,
      );
    }
    final values = merged.entries.toList()
      ..sort((a, b) {
        final byCount = b.value.count.compareTo(a.value.count);
        if (byCount != 0) return byCount;
        return b.value.last.compareTo(a.value.last);
      });
    return values.map((entry) => entry.key).toList(growable: false);
  }

  Future<void> _recordOptionValues({
    required String? bookId,
    required String? collectionId,
    required String typeKey,
    required Map<String, String> attributes,
  }) async {
    if (attributes.isEmpty) return;
    final now = DateTime.now();
    for (final entry in attributes.entries) {
      final existing = await (_db.select(_db.termOptionValues)..where(
            (row) =>
                (bookId == null
                    ? row.bookId.isNull()
                    : row.bookId.equals(bookId)) &
                (collectionId == null
                    ? row.collectionId.isNull()
                    : row.collectionId.equals(collectionId)) &
                row.typeKey.equals(typeKey) &
                row.optionKey.equals(entry.key) &
                row.value.equals(entry.value),
          ))
          .getSingleOrNull();
      if (existing == null) {
        await _db.into(_db.termOptionValues).insert(
          TermOptionValuesCompanion.insert(
            id: _uuid.v4(),
            bookId: Value(bookId),
            collectionId: Value(collectionId),
            typeKey: typeKey,
            optionKey: entry.key,
            value: entry.value,
            useCount: const Value(1),
            lastUsedAt: now,
          ),
        );
      } else {
        await (_db.update(_db.termOptionValues)
              ..where((row) => row.id.equals(existing.id)))
            .write(
              TermOptionValuesCompanion(
                useCount: Value(existing.useCount + 1),
                lastUsedAt: Value(now),
              ),
            );
      }
    }
  }


  Future<void> ensureSampleTerms(String bookId) async {
    final existing = await termsForBook(bookId);
    final hasBookTerms = existing.any((term) => term.bookId == bookId);
    if (hasBookTerms) return;

    final drafts = <GlossaryTermDraft>[
      const GlossaryTermDraft(
        source: 'Arya Stark',
        target: '艾莉亚·史塔克',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.book,
        note: '史塔克家族',
        variants: <String>['艾莉娅·史塔克', '阿莉亚·史塔克'],
      ),
      const GlossaryTermDraft(
        source: 'Arya',
        target: '艾莉亚',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.book,
      ),
      const GlossaryTermDraft(
        source: 'Winterfell',
        target: '临冬城',
        typeKey: 'location',
        typeLabel: '地名',
        scope: GlossaryScope.book,
      ),
      const GlossaryTermDraft(
        source: "Night's Watch",
        target: '守夜人',
        typeKey: 'organization',
        typeLabel: '组织',
        scope: GlossaryScope.book,
      ),
      const GlossaryTermDraft(
        source: 'direwolf',
        target: '冰原狼',
        typeKey: 'term',
        typeLabel: '专名',
        scope: GlossaryScope.book,
      ),
      const GlossaryTermDraft(
        source: 'weirwood',
        target: '鱼梁木',
        typeKey: 'term',
        typeLabel: '专名',
        scope: GlossaryScope.book,
      ),
    ];
    for (final draft in drafts) {
      await upsert(bookId: bookId, draft: draft);
    }
  }

  Selectable<GlossaryTermRow> _termsQuery(BookRow book) {
    final query = _db.select(_db.glossaryTerms);
    final collectionId = book.collectionId;
    query.where(
      (term) =>
          term.bookId.equals(book.id) |
          (collectionId == null
              ? const Constant(false)
              : term.collectionId.equals(collectionId)) |
          (term.bookId.isNull() & term.collectionId.isNull()),
    );
    return query;
  }

  Future<List<GlossaryTerm>> _hydrate(
    List<GlossaryTermRow> rows, {
    bool deduplicate = true,
  }) async {
    final ids = rows.map((row) => row.id).toList();
    final variantRows = await _variantRowsByIds(ids);
    final labels = await _typeLabels();
    final mapped = rows
        .map(
          (row) => _map(row, variantRows[row.id] ?? const [], labels),
        )
        .toList()
      ..sort((a, b) {
        final byScope = _scopeRank(a.scope).compareTo(_scopeRank(b.scope));
        if (byScope != 0) return byScope;
        final byPriority = b.priority.compareTo(a.priority);
        if (byPriority != 0) return byPriority;
        return b.updatedAt.compareTo(a.updatedAt);
      });

    if (!deduplicate) return mapped;

    final seen = <String>{};
    final result = <GlossaryTerm>[];
    for (final term in mapped) {
      final key = '${term.typeKey}|${term.source.toLowerCase()}';
      if (!seen.add(key)) continue;
      result.add(term);
    }
    return result;
  }

  int _scopeRank(GlossaryScope scope) => switch (scope) {
    GlossaryScope.book => 0,
    GlossaryScope.collection => 1,
    GlossaryScope.global => 2,
  };

  Future<List<TermVariantRow>> _variantRowsForTerm(String termId) async {
    return (_db.select(_db.termVariants)
          ..where((variant) => variant.termId.equals(termId)))
        .get();
  }

  Future<Map<String, List<TermVariantRow>>> _variantRowsByIds(
    List<String> termIds,
  ) async {
    if (termIds.isEmpty) return const <String, List<TermVariantRow>>{};
    final rows = await (_db.select(_db.termVariants)
          ..where((variant) => variant.termId.isIn(termIds)))
        .get();
    final result = <String, List<TermVariantRow>>{};
    for (final row in rows) {
      result.putIfAbsent(row.termId, () => <TermVariantRow>[]).add(row);
    }
    return result;
  }

  /// Records that the postprocessor replaced a wrong variant, so the glossary
  /// can show which variants still trip the model up.
  Future<void> recordRepairs(List<TermRepair> repairs) async {
    if (repairs.isEmpty) return;
    final now = DateTime.now();
    for (final repair in repairs) {
      final row = await (_db.select(_db.termVariants)..where(
            (variant) =>
                variant.termId.equals(repair.termId) &
                variant.wrongText.equals(repair.wrongText),
          ))
          .getSingleOrNull();
      if (row == null) continue;
      await (_db.update(_db.termVariants)
            ..where((variant) => variant.id.equals(row.id)))
          .write(
            TermVariantsCompanion(
              hitCount: Value(row.hitCount + 1),
              lastHitAt: Value(now),
            ),
          );
    }
  }

  Future<Map<String, String>> _typeLabels() async {
    final custom = await _db.select(_db.customTermTypes).get();
    return <String, String>{
      for (final type in builtInTermTypes) type.key: type.label,
      for (final row in custom) row.key: row.label,
    };
  }

  GlossaryTerm _map(
    GlossaryTermRow row,
    List<TermVariantRow> variantRows,
    Map<String, String> typeLabels,
  ) {
    return GlossaryTerm(
      id: row.id,
      bookId: row.bookId,
      collectionId: row.collectionId,
      source: row.source,
      target: row.target,
      typeKey: row.type,
      typeLabel: typeLabels[row.type] ?? termTypeLabelFor(row.type),
      mode: GlossaryTermMode.fromId(row.mode),
      groupName: row.groupName,
      note: row.note,
      priority: row.priority,
      active: row.active,
      caseSensitive: row.caseSensitive,
      attributes: _decodeAttributes(row),
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
      sourceAliases: _decodeStringList(row.sourceAliases),
      variants: variantRows.map((variant) => variant.wrongText).toList(),
      variantHits: <String, int>{
        for (final variant in variantRows) variant.wrongText: variant.hitCount,
      },
    );
  }

  List<String> _decodeStringList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {}
    return const <String>[];
  }

  Map<String, String> _decodeAttributes(GlossaryTermRow row) {
    try {
      final decoded = jsonDecode(row.attributes);
      if (decoded is Map) {
        final result = <String, String>{
          for (final entry in decoded.entries)
            if (entry.value is String && entry.value.toString().trim().isNotEmpty)
              entry.key.toString(): entry.value.toString().trim(),
        };
        if (result.isNotEmpty) return result;
      }
    } catch (_) {
      // Fall through to legacy fixed columns.
    }

    final legacy = <String, String>{};
    if (row.gender?.trim().isNotEmpty ?? false) {
      legacy['gender'] = row.gender!.trim();
    }
    if (row.species?.trim().isNotEmpty ?? false) {
      legacy['species'] = row.species!.trim();
    }
    if (row.isNonhuman) legacy['nonhuman'] = 'yes';
    if (row.region?.trim().isNotEmpty ?? false) {
      legacy['region'] = row.region!.trim();
    }
    if (row.orgKind?.trim().isNotEmpty ?? false) {
      legacy['org_kind'] = row.orgKind!.trim();
    }
    return legacy;
  }
}
