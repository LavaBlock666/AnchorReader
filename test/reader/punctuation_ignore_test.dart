import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:anchor_reader/domain/reader/interaction/lookup_token_rules.dart';
import 'package:anchor_reader/domain/reader/interaction/non_paragraph_lookup.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

GlossaryTerm _term({
  required String id,
  required String source,
  String target = '译名',
  bool caseSensitive = false,
  int priority = 0,
  List<String> aliases = const <String>[],
}) {
  final now = DateTime(2026, 12, 14);
  return GlossaryTerm(
    id: id,
    bookId: 'book-1',
    collectionId: null,
    source: source,
    target: target,
    typeKey: 'character',
    typeLabel: termTypeLabelFor('character'),
    note: '',
    priority: priority,
    active: true,
    caseSensitive: caseSensitive,
    sourceAliases: aliases,
    attributes: const <String, String>{},
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('TermMatcher preserves hyphen/apostrophe distinction while ignoring clause punctuation', () {
    final matcher = TermMatcher();

    test('canonicalizes curly/straight apostrophes and hyphens while ignoring periods, quotes and NBSP', () {
      final terms = [
        _term(id: '1', source: "Night's Watch", target: '守夜人', caseSensitive: true),
        _term(id: '2', source: 'Dr. Watson', target: '华生医生'),
        _term(id: '3', source: 'Shadow-King', target: '暗影之王'),
        _term(id: '4', source: "O'Brien", target: '奥布莱恩'),
        _term(id: '5', source: 'U.S.A.', target: '美国'),
        _term(id: '6', source: 'Arya Stark', target: '艾莉亚·史塔克'),
      ];

      final text =
          'The Night\u2019s Watch met Dr Watson, Dr.Watson, Shadow-King, '
          'O\u2019Brien, USA, and \u201cArya\u00A0Stark,\u201d today.';
      final matches = matcher.match(text, terms);

      expect(
        matches.map((m) => (m.term.id, m.matchedText)).toList(),
        [
          ('1', 'Night\u2019s Watch'),
          ('2', 'Dr Watson'),
          ('2', 'Dr.Watson'),
          ('3', 'Shadow-King'),
          ('4', 'O\u2019Brien'),
          ('5', 'USA'),
          ('6', 'Arya\u00A0Stark'),
        ],
      );
    });

    test('does not ignore hyphens or apostrophes when matching terms and boundaries', () {
      final terms = [
        _term(id: '1', source: 'Shadow-King', target: '暗影王', caseSensitive: true),
        _term(id: '2', source: "Night's Watch", target: '守夜人', caseSensitive: true),
        _term(id: '3', source: 'Frostpaw', target: '霜爪'),
        _term(id: '4', source: 'cat', target: '猫'),
        _term(id: '5', source: 'can', target: '能'),
      ];

      // Space-separated "Shadow King" must NOT match hyphenated "Shadow-King",
      // "cat" must NOT match inside "cat-like", "can" must NOT match "can't",
      // and possessive "Frostpaw’s" still matches "Frostpaw".
      final matches = matcher.match(
        'Shadow King and Shadow\u2011King; Night\u2019s Watch; Frostpaw\u2019s cat-like stance can\'t stop cat.',
        terms,
      );
      expect(matches.map((m) => (m.term.id, m.matchedText)).toList(), [
        ('1', 'Shadow\u2011King'),
        ('2', 'Night\u2019s Watch'),
        ('3', 'Frostpaw'),
        ('4', 'cat'),
      ]);
    });

    test('never matches inside words split by soft hyphens or normal letters', () {
      final terms = [
        _term(id: '1', source: 'Will', target: '威尔'),
      ];
      final matches = matcher.match(
        'William and Will\u00ADiam were willing, but "Will," stayed.',
        terms,
      );
      expect(matches.map((m) => m.matchedText).toList(), ['Will']);
    });
  });

  group('Tap lookup & GlossaryRepository ignore punctuation', () {
    test('findBodyWordRangeAtOffset ignores direct taps on punctuation and keeps curly apostrophe words intact', () {
      const text = 'O\u2019Brien said, \u201cHello!\u201d';
      // Tap directly on 'B' inside O’Brien -> resolves full word.
      final obrien = findBodyWordRangeAtOffset(
        text,
        text.indexOf('B'),
        LookupTokenRules.defaults,
        allowPreviousFallback: false,
      );
      expect(obrien, isNotNull);
      expect(text.substring(obrien!.start, obrien.end), 'O\u2019Brien');

      // Direct tap on comma/quotes/exclamation with allowPreviousFallback: false -> ignored.
      for (final ch in [',', '\u201c', '!', '\u201d']) {
        final idx = text.indexOf(ch);
        final hit = resolveWordInSource(
          sourceText: text,
          sliceStart: 0,
          sliceDisplay: text,
          localDisplayOffset: idx,
          rules: LookupTokenRules.defaults,
          allowPreviousFallback: false,
        );
        expect(hit, isNull, reason: 'Tap on "$ch" should be ignored');
      }
    });

    test('sanitizeLookupText strips surrounding punctuation while preserving dotted abbreviations', () {
      expect(
        sanitizeLookupText('\u201cWinterfell,\u201d', LookupTokenRules.defaults),
        'Winterfell',
      );
      expect(
        sanitizeLookupText('  (Arya\u00A0Stark.)  ', LookupTokenRules.defaults),
        'Arya Stark',
      );
      expect(
        sanitizeLookupText('... --- !!!', LookupTokenRules.defaults),
        '',
      );
      expect(
        sanitizeLookupText('i.e.', LookupTokenRules.defaults),
        'i.e.',
      );
    });

    test('GlossaryRepository.findMatchingTermForBook ignores punctuation for lookup', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final now = DateTime(2026, 12, 14);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'b1',
          title: 'Book 1',
          filePath: '/tmp/b1.epub',
          fileSha256: 'sha-b1',
          fileSize: 100,
          addedAt: now,
        ),
      );
      final repo = GlossaryRepository(db);
      await repo.upsert(
        bookId: 'b1',
        draft: const GlossaryTermDraft(
          source: "Night's Watch",
          target: '守夜人',
          typeKey: 'organization',
          typeLabel: '组织',
          scope: GlossaryScope.book,
          caseSensitive: true,
        ),
      );
      await repo.upsert(
        bookId: 'b1',
        draft: const GlossaryTermDraft(
          source: 'Shadow-King',
          target: '暗影王',
          typeKey: 'character',
          typeLabel: '角色',
          scope: GlossaryScope.book,
          caseSensitive: false,
        ),
      );
      await repo.upsert(
        bookId: 'b1',
        draft: const GlossaryTermDraft(
          source: 'Dr. Watson',
          target: '华生医生',
          typeKey: 'character',
          typeLabel: '角色',
          scope: GlossaryScope.book,
          caseSensitive: false,
        ),
      );

      // Curly apostrophe + surrounding quotes/comma match case-sensitive term.
      final nw = await repo.findMatchingTermForBook(
        'b1',
        '\u201cNight\u2019s Watch,\u201d',
      );
      expect(nw?.target, '守夜人');

      // Wrong case still rejected for caseSensitive: true term.
      final wrongCase = await repo.findMatchingTermForBook(
        'b1',
        'night\u2019s watch',
      );
      expect(wrongCase, isNull);

      // Hyphen variants & periods both match cleanly while preserving hyphen distinction.
      expect(
        (await repo.findMatchingTermForBook('b1', 'Shadow\u2011King!'))?.target,
        '暗影王',
      );
      expect(
        await repo.findMatchingTermForBook('b1', 'Shadow King!'),
        isNull,
      );
      expect(
        (await repo.findMatchingTermForBook('b1', 'Dr Watson,'))?.target,
        '华生医生',
      );
    });
  });
}
