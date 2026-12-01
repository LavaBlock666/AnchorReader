import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../domain/glossary/glossary_term.dart';

class GlossaryRepository {
  GlossaryRepository(this._db);

  final AppDatabase _db;
  static const _uuid = Uuid();

  Stream<List<GlossaryTerm>> watchForBook(String? bookId) {
    final query = _db.select(_db.glossaryTerms);
    if (bookId == null) {
      query.where((term) => term.bookId.isNull());
    } else {
      query.where(
        (term) => term.bookId.isNull() | term.bookId.equals(bookId),
      );
    }
    query.orderBy([
      (term) => OrderingTerm(
        expression: term.priority,
        mode: OrderingMode.desc,
      ),
      (term) => OrderingTerm(
        expression: term.updatedAt,
        mode: OrderingMode.desc,
      ),
    ]);
    return query.watch().asyncMap(_hydrate);
  }

  Future<List<GlossaryTerm>> termsForBook(String? bookId) async {
    final query = _db.select(_db.glossaryTerms);
    if (bookId == null) {
      query.where((term) => term.bookId.isNull());
    } else {
      query.where(
        (term) => term.bookId.isNull() | term.bookId.equals(bookId),
      );
    }
    query.orderBy([
      (term) => OrderingTerm(
        expression: term.priority,
        mode: OrderingMode.desc,
      ),
      (term) => OrderingTerm(
        expression: term.updatedAt,
        mode: OrderingMode.desc,
      ),
    ]);
    return _hydrate(await query.get());
  }

  Future<GlossaryTerm> upsert({
    String? id,
    required String? bookId,
    required GlossaryTermDraft draft,
  }) async {
    final now = DateTime.now();
    final existing = id == null
        ? null
        : await (_db.select(_db.glossaryTerms)
              ..where((term) => term.id.equals(id)))
            .getSingleOrNull();
    final termId = id ?? _uuid.v4();
    final effectiveBookId =
        draft.scope == GlossaryScope.global ? null : bookId;
    if (draft.scope == GlossaryScope.book && effectiveBookId == null) {
      throw ArgumentError('本书术语必须提供 bookId。');
    }

    await _db.into(_db.glossaryTerms).insertOnConflictUpdate(
      GlossaryTermsCompanion.insert(
        id: termId,
        bookId: Value(effectiveBookId),
        source: draft.source.trim(),
        target: draft.target.trim(),
        type: draft.type.name,
        note: Value(draft.note.trim()),
        priority: Value(draft.priority),
        active: Value(draft.active),
        caseSensitive: Value(draft.caseSensitive),
        gender: Value(
          draft.type == GlossaryTermType.character ? draft.gender : null,
        ),
        species: Value(
          draft.type == GlossaryTermType.character ? draft.species : null,
        ),
        isNonhuman: Value(
          draft.type == GlossaryTermType.character && draft.isNonhuman,
        ),
        region: Value(
          draft.type == GlossaryTermType.location ? draft.region : null,
        ),
        orgKind: Value(
          draft.type == GlossaryTermType.organization ? draft.orgKind : null,
        ),
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
      ),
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
    final variants = await _variantsForTerm(termId);
    return _map(row, variants);
  }

  Future<void> delete(String id) async {
    await (_db.delete(_db.glossaryTerms)..where((term) => term.id.equals(id)))
        .go();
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

  Future<void> ensureSampleTerms(String bookId) async {
    final existing = await termsForBook(bookId);
    final hasBookTerms = existing.any((term) => term.bookId == bookId);
    if (hasBookTerms) return;

    final drafts = <GlossaryTermDraft>[
      const GlossaryTermDraft(
        source: 'Arya Stark',
        target: '艾莉亚·史塔克',
        type: GlossaryTermType.character,
        scope: GlossaryScope.book,
        gender: 'female',
        species: 'human',
        note: '史塔克家族',
        variants: <String>['艾莉娅·史塔克', '阿莉亚·史塔克'],
      ),
      const GlossaryTermDraft(
        source: 'Arya',
        target: '艾莉亚',
        type: GlossaryTermType.character,
        scope: GlossaryScope.book,
        gender: 'female',
        species: 'human',
      ),
      const GlossaryTermDraft(
        source: 'Winterfell',
        target: '临冬城',
        type: GlossaryTermType.location,
        scope: GlossaryScope.book,
        region: '北境',
      ),
      const GlossaryTermDraft(
        source: "Night's Watch",
        target: '守夜人',
        type: GlossaryTermType.organization,
        scope: GlossaryScope.book,
        orgKind: '军事修会',
      ),
      const GlossaryTermDraft(
        source: 'direwolf',
        target: '冰原狼',
        type: GlossaryTermType.term,
        scope: GlossaryScope.book,
      ),
      const GlossaryTermDraft(
        source: 'weirwood',
        target: '鱼梁木',
        type: GlossaryTermType.term,
        scope: GlossaryScope.book,
      ),
    ];
    for (final draft in drafts) {
      await upsert(bookId: bookId, draft: draft);
    }
  }

  Future<List<GlossaryTerm>> _hydrate(List<GlossaryTermRow> rows) async {
    final ids = rows.map((row) => row.id).toList();
    final variants = await variantsForTerms(ids);
    final mapped = rows
        .map((row) => _map(row, variants[row.id] ?? const <String>[]))
        .toList()
      ..sort((a, b) {
        if (a.isGlobal != b.isGlobal) return a.isGlobal ? 1 : -1;
        final byPriority = b.priority.compareTo(a.priority);
        if (byPriority != 0) return byPriority;
        return b.updatedAt.compareTo(a.updatedAt);
      });

    // Book-specific terms win over global terms with the same source/type.
    final seen = <String>{};
    final result = <GlossaryTerm>[];
    for (final term in mapped) {
      final key = '${term.type.name}|${term.source.toLowerCase()}';
      if (!seen.add(key)) continue;
      result.add(term);
    }
    return result;
  }

  Future<List<String>> _variantsForTerm(String termId) async {
    final rows = await (_db.select(_db.termVariants)
          ..where((variant) => variant.termId.equals(termId)))
        .get();
    return rows.map((row) => row.wrongText).toList(growable: false);
  }

  GlossaryTerm _map(GlossaryTermRow row, List<String> variants) {
    return GlossaryTerm(
      id: row.id,
      bookId: row.bookId,
      source: row.source,
      target: row.target,
      type: GlossaryTermType.fromDb(row.type),
      note: row.note,
      priority: row.priority,
      active: row.active,
      caseSensitive: row.caseSensitive,
      gender: row.gender,
      species: row.species,
      isNonhuman: row.isNonhuman,
      region: row.region,
      orgKind: row.orgKind,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
      variants: variants,
    );
  }

  String fingerprint(Iterable<GlossaryTerm> terms) {
    final rows = terms.map((term) => term.fingerprintJson()).toList()
      ..sort((a, b) => jsonEncode(a).compareTo(jsonEncode(b)));
    return jsonEncode(rows);
  }
}
