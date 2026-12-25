import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:anchor_reader/domain/translation/prompt_budget.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:characters/characters.dart';
import 'package:flutter_test/flutter_test.dart';

GlossaryTerm term({
  required String id,
  required String source,
  required String target,
  String typeKey = 'character',
  Map<String, String> attributes = const <String, String>{},
  String note = '',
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
    note: note,
    priority: 0,
    active: true,
    caseSensitive: false,
    attributes: attributes,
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
        attributes: const {'gender': 'female', 'species': 'human'},
      ),
      term(
        id: '2',
        source: 'Winterfell',
        target: '临冬城',
        typeKey: 'location',
      ),
      term(
        id: '3',
        source: 'Night Watch',
        target: '守夜人',
        typeKey: 'organization',
      ),
      term(id: '4', source: 'unused', target: '未使用', typeKey: 'term'),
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

  test('style instruction is appended to the official prompt', () {
    final result = PromptBuilder().build(
      sourceText: 'Arya left.',
      matches: const [],
      style: TranslationStyle.literal,
    );
    expect(result.user, contains('尽量贴近原文句式'));
  });

  test('hard-caps term lines at 150 characters', () {
    final long = term(
      id: '1',
      source: 'LongName',
      target: '长译名' * 100,
      typeKey: 'term',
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
        typeKey: 'term',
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
