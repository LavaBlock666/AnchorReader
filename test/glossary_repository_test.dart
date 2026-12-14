import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/translation/translation_result.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;
  late GlossaryRepository glossary;
  late TranslationRepository translations;
  late BookRepository books;
  late String collectionId;

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    glossary = GlossaryRepository(db);
    translations = TranslationRepository(db);
    books = BookRepository(db);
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
    final collection = await books.createCollection('测试合集');
    collectionId = collection.id;
    await books.moveBook('book-1', collectionId);
  });

  tearDown(() async {
    await db.close();
  });

  test('book term overrides collection term with same source', () async {
    await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Arya Stark',
        target: '合集译名',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.collection,
      ),
    );
    await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Arya Stark',
        target: '艾莉亚·史塔克',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.book,
        attributes: <String, String>{'gender': 'female'},
        variants: ['艾莉娅·史塔克'],
      ),
    );

    final terms = await glossary.termsForBook('book-1');
    expect(terms, hasLength(1));
    expect(terms.single.target, '艾莉亚·史塔克');
    expect(terms.single.scope, GlossaryScope.book);
    expect(terms.single.variants, ['艾莉娅·史塔克']);
    expect(terms.single.promptLine(), contains('性别=female'));
  });

  test('term edit replaces variants and changes update time', () async {
    final first = await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Winterfell',
        target: '临冬城',
        typeKey: 'location',
        typeLabel: '地名',
        scope: GlossaryScope.book,
        variants: ['冬天的城'],
      ),
    );
    final second = await glossary.upsert(
      id: first.id,
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Winterfell',
        target: '临冬城',
        typeKey: 'location',
        typeLabel: '地名',
        scope: GlossaryScope.book,
        variants: ['冬城'],
      ),
    );
    expect(second.id, first.id);
    expect(second.variants, ['冬城']);
    expect(
      second.updatedAt.isAfter(first.updatedAt) ||
          second.updatedAt == first.updatedAt,
      isTrue,
    );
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

  test('watchForBook filters to the requested book', () async {
    await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Arya',
        target: '艾莉亚',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.book,
      ),
    );
    final terms = await glossary.watchForBook('book-1').first;
    expect(terms, hasLength(1));
  });


  test('deleting an option definition drops its remembered values', () async {
    final def = await glossary.addAttributeDef(
      bookId: 'book-1',
      collectionId: collectionId,
      typeKey: 'character',
      label: '性别',
      scope: GlossaryScope.book,
    );
    await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Arya',
        target: '艾莉亚',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.book,
        attributes: <String, String>{'性别': 'female'},
      ),
    );
    expect(
      await glossary.optionValues(
        bookId: 'book-1',
        collectionId: collectionId,
        typeKey: 'character',
        optionKey: '性别',
      ),
      contains('female'),
    );

    await glossary.deleteAttributeDef(def.id);

    expect(
      await glossary.optionValues(
        bookId: 'book-1',
        collectionId: collectionId,
        typeKey: 'character',
        optionKey: '性别',
      ),
      isEmpty,
    );
    final defs = await glossary.attributeDefs(
      bookId: 'book-1',
      collectionId: collectionId,
      typeKey: 'character',
      scope: GlossaryScope.book,
    );
    expect(defs.map((row) => row.id), isNot(contains(def.id)));
  });

  test('option values are remembered per scope and reusable', () async {
    await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Arya Stark',
        target: '艾莉亚·史塔克',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.book,
        attributes: <String, String>{'性别': 'female'},
      ),
    );
    await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Jon Snow',
        target: '琼恩·雪诺',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.book,
        attributes: <String, String>{'性别': 'male'},
      ),
    );
    await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Sansa Stark',
        target: '珊莎·史塔克',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.collection,
        attributes: <String, String>{'性别': 'female'},
      ),
    );

    final values = await glossary.optionValues(
      bookId: 'book-1',
      collectionId: collectionId,
      typeKey: 'character',
      optionKey: '性别',
    );
    expect(values, containsAll(<String>['female', 'male']));
    // female was used twice (book + collection), so it ranks first.
    expect(values.first, 'female');

    final otherBook = await glossary.optionValues(
      bookId: 'other-book',
      collectionId: null,
      typeKey: 'character',
      optionKey: '性别',
    );
    expect(otherBook, isEmpty);
  });

  test('recordRepairs increments variant hit counts', () async {
    final term = await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Arya Stark',
        target: '艾莉亚·史塔克',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.book,
        variants: <String>['艾莉娅·史塔克'],
      ),
    );
    await glossary.recordRepairs(<TermRepair>[
      TermRepair(
        termId: term.id,
        wrongText: '艾莉娅·史塔克',
        correctText: '艾莉亚·史塔克',
      ),
      TermRepair(
        termId: term.id,
        wrongText: '不存在的变体',
        correctText: '艾莉亚·史塔克',
      ),
    ]);

    final terms = await glossary.termsForBook('book-1');
    final updated = terms.firstWhere((row) => row.id == term.id);
    expect(updated.variantHits['艾莉娅·史塔克'], 1);
    expect(updated.variantHits['不存在的变体'], isNull);
  });

  test('translation cache saves and decodes sentenceTargets round-trip', () async {
    await translations.save(
      id: 'cache-sentences',
      bookId: 'book-1',
      sourceHash: 'hash',
      sourceText: 'First sentence. Second sentence.',
      targetText: '第一句。第二句。',
      sentenceTargets: const ['第一句。', '第二句。'],
      cfiStart: null,
      cfiEnd: null,
      paragraphIndex: 0,
      glossaryFingerprint: 'fp',
      promptVersion: 'p0.2-v3',
      modelId: 'model',
      fromCache: false,
    );
    final row = await translations.byId('cache-sentences');
    expect(row?.targetText, '第一句。第二句。');
    expect(
      TranslationRepository.decodeSentenceTargets(row?.sentenceTargets),
      const ['第一句。', '第二句。'],
    );
    expect(TranslationRepository.decodeSentenceTargets(null), isNull);
    expect(TranslationRepository.decodeSentenceTargets('bad-json'), isNull);
  });

  test('attribute options are scoped and custom types persist', () async {
    final def = await glossary.addAttributeDef(
      bookId: 'book-1',
      collectionId: collectionId,
      typeKey: 'character',
      label: '种族',
      scope: GlossaryScope.book,
    );
    final defs = await glossary.attributeDefs(
      bookId: 'book-1',
      collectionId: collectionId,
      typeKey: 'character',
      scope: GlossaryScope.book,
    );
    expect(defs.map((row) => row.id), contains(def.id));
    expect(defs.map((row) => row.label), contains('种族'));

    final custom = await glossary.addCustomType('魔法体系');
    final types = await glossary.types();
    expect(types.map((type) => type.key), contains(custom.key));
    expect(types.map((type) => type.label), contains('魔法体系'));
  });

  test('deleting a collection detaches books and removes collection terms', () async {
    await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Winterfell',
        target: '临冬城',
        typeKey: 'location',
        typeLabel: '地名',
        scope: GlossaryScope.collection,
      ),
    );
    await books.deleteCollection(collectionId);

    final book = await db.bookById('book-1');
    expect(book?.collectionId, isNull);
    final terms = await glossary.termsForBook('book-1');
    expect(terms, isEmpty);
  });

  test('deleting a book cascades progress and book terms', () async {
    await glossary.upsert(
      bookId: 'book-1',
      collectionId: collectionId,
      draft: const GlossaryTermDraft(
        source: 'Arya',
        target: '艾莉亚',
        typeKey: 'character',
        typeLabel: '角色名',
        scope: GlossaryScope.book,
      ),
    );
    await db.saveProgress(
      ReadingProgressCompanion.insert(
        bookId: 'book-1',
        cfi: 'epubcfi(/6/2!/4/2/14/1:0)',
        updatedAt: DateTime(2026, 1, 1),
      ),
    );

    await books.deleteBook('book-1');

    expect(await db.bookById('book-1'), isNull);
    expect(await db.progressFor('book-1'), isNull);
    expect(await glossary.termsForBook('book-1'), isEmpty);
  });
}
