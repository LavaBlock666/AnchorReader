import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:flutter_test/flutter_test.dart';

GlossaryTerm term(String id, String source, String target) {
  final now = DateTime(2026, 1, 1);
  return GlossaryTerm(
    id: id,
    bookId: 'book',
    collectionId: null,
    source: source,
    target: target,
    typeKey: 'character',
    typeLabel: termTypeLabelFor('character'),
    note: '',
    priority: 0,
    active: true,
    caseSensitive: false,
    attributes: const <String, String>{},
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  test('replaces wrong variants and warns about missing terms', () {
    final arya = term('1', 'Arya Stark', '艾莉亚·史塔克');
    final result = TranslationPostprocessor().apply(
      translated: '艾莉娅·史塔克出发了。',
      matchedTerms: [arya],
      variantsByTerm: {
        '1': ['艾莉娅·史塔克'],
      },
    );

    expect(result.text, '艾莉亚·史塔克出发了。');
    expect(result.repairs, hasLength(1));
    expect(result.warnings, isEmpty);
  });

  test('strips echoed glossary and source wrappers', () {
    final arya = term('1', 'Arya Stark', '艾莉亚·史塔克');
    final result = TranslationPostprocessor().apply(
      translated:
          '这段文字翻译成自然简体中文如下：\n'
          '<词汇表>\n[character] Arya Stark => 艾莉亚·史塔克\n</词汇表>\n'
          '<来源>\n艾莉亚·史塔克出发了。\n</来源>',
      matchedTerms: [arya],
      variantsByTerm: const {},
    );

    expect(result.text, '艾莉亚·史塔克出发了。');
    expect(result.text, isNot(contains('词汇表')));
    expect(result.text, isNot(contains('翻译成')));
    expect(result.text, isNot(contains('=>')));
  });

  test('missing target is flagged, not silently inserted', () {
    final arya = term('1', 'Arya Stark', '艾莉亚·史塔克');
    final result = TranslationPostprocessor().apply(
      translated: '那个女孩出发了。',
      matchedTerms: [arya],
      variantsByTerm: const {},
    );

    expect(result.text, '那个女孩出发了。');
    expect(result.warnings, isNotEmpty);
  });
}
