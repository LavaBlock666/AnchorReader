import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:flutter_test/flutter_test.dart';

GlossaryTerm term({
  required String id,
  required String source,
  String target = '译名',
  String typeKey = 'character',
  bool caseSensitive = false,
}) {
  final now = DateTime(2026, 1, 1);
  return GlossaryTerm(
    id: id,
    bookId: 'book',
    collectionId: null,
    source: source,
    target: target,
    typeKey: typeKey,
    typeLabel: termTypeLabelFor(typeKey),
    note: '',
    priority: 0,
    active: true,
    caseSensitive: caseSensitive,
    attributes: const <String, String>{},
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  final matcher = TermMatcher();

  test('matches longest term and avoids substring false positives', () {
    final matches = matcher.match(
      'Arya Stark met Arya in Winterfell. William was not willing.',
      [
        term(id: '1', source: 'Arya Stark', target: '艾莉亚·史塔克'),
        term(id: '2', source: 'Arya', target: '艾莉亚'),
        term(id: '3', source: 'Winterfell', target: '临冬城'),
        term(id: '4', source: 'Will', target: '威尔'),
      ],
    );

    expect(matches.map((m) => m.matchedText), [
      'Arya Stark',
      'Arya',
      'Winterfell',
    ]);
    expect(matches.any((m) => m.matchedText == 'Will'), isFalse);
  });

  test('case sensitivity is per term', () {
    final matches = matcher.match(
      'The Night Watch and the night watch.',
      [
        term(
          id: '1',
          source: 'Night Watch',
          caseSensitive: true,
          typeKey: 'organization',
        ),
      ],
    );
    expect(matches, hasLength(1));
    expect(matches.single.start, 4);
  });

  test('does not return more than the caller cap', () {
    final terms = List.generate(
      15,
      (index) => term(
        id: 'term-$index',
        source: 'Name$index',
        typeKey: 'term',
      ),
    );
    final text = terms.map((t) => t.source).join(' ');
    final matches = matcher.match(text, terms).take(10).toList();
    expect(matches, hasLength(10));
  });
}
