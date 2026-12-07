import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../domain/glossary/glossary_codec.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/term_type.dart';
import '../../domain/translation/translation_result.dart';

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
  GlossaryRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  Stream<List<GlossaryTerm>> watchForBook(String bookId) {
    final bookQuery = _db.select(_db.books)
      ..where((book) => book.id.equals(bookId));
    return bookQuery.watchSingleOrNull().asyncExpand((book) {
      if (book == null) return Stream<List<GlossaryTerm>>.value(const []);
      return _termsQuery(book).watch().asyncMap(_hydrate);
    });
  }

  Future<List<GlossaryTerm>> termsForBook(String bookId) async {
    final book = await _db.bookById(bookId);
    if (book == null) return const <GlossaryTerm>[];
    return _hydrate(await _termsQuery(book).get());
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
    await (_db.update(_db.glossaryTerms)
          ..where((term) => term.id.equals(match!.id)))
        .write(GlossaryTermsCompanion(note: Value(note.trim())));
  }

  Future<GlossaryTerm> upsert({
    String? id,
    required String? bookId,
    String? collectionId,
    required GlossaryTermDraft draft,
  }) async {
    final now = DateTime.now();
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

    final attributes = <String, String>{
      for (final entry in draft.attributes.entries)
        if (entry.value.trim().isNotEmpty) entry.key: entry.value.trim(),
    };
    await _db.into(_db.glossaryTerms).insertOnConflictUpdate(
      GlossaryTermsCompanion.insert(
        id: termId,
        bookId: Value(effectiveBookId),
        collectionId: Value(effectiveCollectionId),
        source: draft.source.trim(),
        target: draft.target.trim(),
        type: draft.typeKey,
        note: Value(draft.note.trim()),
        priority: Value(draft.priority),
        active: Value(draft.active),
        caseSensitive: Value(draft.caseSensitive),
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

    await _recordOptionValues(
      bookId: effectiveBookId,
      collectionId: effectiveCollectionId,
      typeKey: draft.typeKey,
      attributes: attributes,
    );

    await (_db.delete(_db.termVariants)
          ..where((variant) => variant.termId.equals(termId)))
        .go();
    for (final variant in draft.variants) {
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
    final terms = await termsForBook(bookId);

    GlossaryTerm? findIn(Iterable<GlossaryTerm> pool) {
      for (final term in pool) {
        if (term.source == clean) return term;
      }
      for (final term in pool) {
        if (term.source.toLowerCase() == lower) return term;
      }
      for (final term in pool) {
        if (term.variants.contains(clean)) return term;
      }
      for (final term in pool) {
        if (!term.caseSensitive &&
            term.variants.any((variant) => variant.toLowerCase() == lower)) {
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
    return _db.transaction(() async {
      await (_db.delete(_db.termVariants)
            ..where((variant) => variant.termId.isIn(idList)))
          .go();
      return (_db.delete(_db.glossaryTerms)
            ..where((term) => term.id.isIn(idList)))
          .go();
    });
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
      final allTypes = await types();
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

      for (final entry in entries) {
        final draft = entry.draft;
        final cleanSource = draft.source.trim();
        final cleanTarget = draft.target.trim();
        if (cleanSource.isEmpty || cleanTarget.isEmpty) {
          skipped++;
          continue;
        }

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
              label: label,
              createdAt: DateTime.now(),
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
          scope: effectiveScope,
          note: draft.note.trim(),
          priority: draft.priority,
          active: draft.active,
          caseSensitive: draft.caseSensitive,
          attributes: draft.attributes,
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
          );
          overwritten++;
        } else {
          final created = await upsert(
            bookId: bookId,
            collectionId: collectionId,
            draft: normalizedDraft,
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

  Future<List<TermTypeDef>> types() async {
    final custom = await _db.select(_db.customTermTypes).get();
    return <TermTypeDef>[
      ...builtInTermTypes,
      ...custom.map(
        (row) => TermTypeDef(key: row.key, label: row.label),
      ),
    ];
  }

  Future<TermTypeDef> addCustomType(String label) async {
    final clean = label.trim();
    if (clean.isEmpty) throw ArgumentError('类型名称不能为空。');
    final key = 'custom_${DateTime.now().microsecondsSinceEpoch}';
    await _db.into(_db.customTermTypes).insert(
      CustomTermTypesCompanion.insert(
        key: key,
        label: clean,
        createdAt: DateTime.now(),
      ),
    );
    return TermTypeDef(key: key, label: clean);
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
        sortOrder: Value(existing.length),
        createdAt: DateTime.now(),
      ),
    );
    return (_db.select(_db.termAttributeDefs)
          ..where((def) => def.id.equals(id)))
        .getSingle();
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

  Future<List<GlossaryTerm>> _hydrate(List<GlossaryTermRow> rows) async {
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
      note: row.note,
      priority: row.priority,
      active: row.active,
      caseSensitive: row.caseSensitive,
      attributes: _decodeAttributes(row),
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
      variants: variantRows.map((variant) => variant.wrongText).toList(),
      variantHits: <String, int>{
        for (final variant in variantRows) variant.wrongText: variant.hitCount,
      },
    );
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
