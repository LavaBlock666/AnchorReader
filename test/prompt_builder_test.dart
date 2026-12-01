import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:characters/characters.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/translation/prompt_budget.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:flutter_test/flutter_test.dart';

GlossaryTerm term({
  required String id,
  required String source,
  required String target,
  GlossaryTermType type = GlossaryTermType.character,
  String? gender,
  String? species,
  String? region,
  String? orgKind,
  String note = '',
}) {
  final now = DateTime(2026, 1, 1);
  return GlossaryTerm(
    id: id,
    bookId: 'book',
    source: source,
    target: target,
    type: type,
    note: note,
    priority: 0,
    active: true,
    caseSensitive: false,
    gender: gender,
    species: species,
    region: region,
    orgKind: orgKind,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('uses the official terminology template and only matched terms', () {
    final terms = [
      term(
        id: '1',
        source: 'Arya Stark',
        target: '艾莉亚·史塔克',
        gender: 'female',
        species: 'human',
      ),
      term(
        id: '2',
        source: 'Winterfell',
        target: '临冬城',
        type: GlossaryTermType.location,
        region: '北境',
      ),
      term(
        id: '3',
        source: 'Night Watch',
        target: '守夜人',
        type: GlossaryTermType.organization,
        orgKind: '军事修会',
      ),
      term(id: '4', source: 'unused', target: '未使用', type: GlossaryTermType.term),
    ];
    final source = 'Arya Stark left Winterfell. The Night Watch watched.';
    final matches = TermMatcher().match(source, terms);
    final result = PromptBuilder().build(sourceText: source, matches: matches);

    expect(result.report.termCount, 3);
    expect(result.user, contains('艾莉亚·史塔克'));
    expect(result.user, contains('临冬城'));
    expect(result.user, contains('守夜人'));
    expect(result.user, isNot(contains('未使用')));
    expect(result.system, isEmpty);
    expect(result.user, contains('参考下面的翻译：'));
    expect(result.user, contains('Arya Stark 翻译成 艾莉亚·史塔克'));
    expect(result.user, contains('Winterfell 翻译成 临冬城'));
    expect(result.user, contains('Night Watch 翻译成 守夜人'));
    expect(result.user, contains('将以下文本翻译为中文'));
    expect(result.user, contains('不要额外解释'));
    expect(result.user, isNot(contains('<GLOSSARY>')));
    expect(result.user, isNot(contains('gender=')));
  });

  test('hard-caps term lines at 150 characters', () {
    final long = term(
      id: '1',
      source: 'LongName',
      target: '长译名' * 100,
      type: GlossaryTermType.term,
      note: 'x' * 300,
    );
    final result = PromptBuilder().build(
      sourceText: 'LongName',
      matches: [
        TermMatch(term: long, start: 0, end: 8, matchedText: 'LongName'),
      ],
    );
    final line = result.user
        .split('\n')
        .firstWhere((line) => line.startsWith('LongName 翻译成'));
    expect(line.characters.length <= PromptBudget.termLineMaxChars, isTrue);
    expect(result.report.truncated, isTrue);
  });

  test('hard-caps injected terms at 10', () {
    final terms = List.generate(
      12,
      (index) => term(
        id: 'term-$index',
        source: 'Name$index',
        target: '名$index',
        type: GlossaryTermType.term,
      ),
    );
    final source = terms.map((term) => term.source).join(' ');
    final result = PromptBuilder().build(
      sourceText: source,
      matches: TermMatcher().match(source, terms),
    );
    expect(result.report.termCount, PromptBudget.maxTerms);
  });
}
