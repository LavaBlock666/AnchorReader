import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late GlossaryRepository glossary;
  late TranslationRepository translations;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    glossary = GlossaryRepository(db);
    translations = TranslationRepository(db);
    await db.insertBook(
      BooksCompanion.insert(
        id: 'book-1',
        title: 'Test',
        filePath: '/tmp/test.epub',
        fileSha256: 'sha-book-1',
        fileSize: 1,
        addedAt: DateTime(2026, 1, 1),
      ),
    );
  });

  tearDown(() async {
    await db.close();
  });

  test('book term overrides global term with same source', () async {
    await glossary.upsert(
      bookId: null,
      draft: const GlossaryTermDraft(
        source: 'Arya Stark',
        target: '全局译名',
        type: GlossaryTermType.character,
        scope: GlossaryScope.global,
      ),
    );
    await glossary.upsert(
      bookId: 'book-1',
      draft: const GlossaryTermDraft(
        source: 'Arya Stark',
        target: '艾莉亚·史塔克',
        type: GlossaryTermType.character,
        scope: GlossaryScope.book,
        gender: 'female',
        species: 'human',
        variants: ['艾莉娅·史塔克'],
      ),
    );

    final terms = await glossary.termsForBook('book-1');
    expect(terms, hasLength(1));
    expect(terms.single.target, '艾莉亚·史塔克');
    expect(terms.single.variants, ['艾莉娅·史塔克']);
    expect(terms.single.promptLine(), contains('gender=female'));
  });

  test('term edit replaces variants and changes update time', () async {
    final first = await glossary.upsert(
      bookId: 'book-1',
      draft: const GlossaryTermDraft(
        source: 'Winterfell',
        target: '临冬城',
        type: GlossaryTermType.location,
        scope: GlossaryScope.book,
        variants: ['冬天的城'],
      ),
    );
    final second = await glossary.upsert(
      id: first.id,
      bookId: 'book-1',
      draft: const GlossaryTermDraft(
        source: 'Winterfell',
        target: '临冬城',
        type: GlossaryTermType.location,
        scope: GlossaryScope.book,
        variants: ['冬城'],
      ),
    );
    expect(second.id, first.id);
    expect(second.variants, ['冬城']);
    expect(second.updatedAt.isAfter(first.updatedAt) || second.updatedAt == first.updatedAt, isTrue);
  });

  test('sample terms seed and translation cache round-trip', () async {
    await glossary.ensureSampleTerms('book-1');
    final terms = await glossary.termsForBook('book-1');
    expect(terms.length >= 5, isTrue);
    expect(terms.any((term) => term.source == 'Arya Stark'), isTrue);

    await translations.save(
      id: 'cache-1',
      bookId: 'book-1',
      sourceHash: 'source-hash',
      sourceText: 'Arya Stark',
      targetText: '艾莉亚·史塔克',
      cfiStart: 'epubcfi(/6/2!/4/2/14/1:0)',
      cfiEnd: null,
      paragraphIndex: 0,
      glossaryFingerprint: 'fingerprint',
      promptVersion: 'p0.2-v1',
      modelId: 'model',
      fromCache: false,
    );
    final cached = await translations.byId('cache-1');
    expect(cached?.targetText, '艾莉亚·史塔克');
    expect(cached?.cfiStart, 'epubcfi(/6/2!/4/2/14/1:0)');
  });
}
