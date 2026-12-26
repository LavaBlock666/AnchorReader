import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 26, 20, 0);

  group('Glossary ^ wildcard expansion', () {
    test('expands bare, prefix, suffix, and circumfix ^ while keeping hyphens literal', () {
      expect(expandGlossaryWildcard('^', 'warden'), 'warden');
      expect(expandGlossaryWildcard('^s', 'warden'), 'wardens');
      expect(expandGlossaryWildcard('^ed', 'guard'), 'guarded');
      expect(expandGlossaryWildcard("^'s", 'warden'), "warden's");
      expect(expandGlossaryWildcard('re^', 'watch'), 'rewatch');
      expect(expandGlossaryWildcard('re^ing', 'watch'), 'rewatching');
      expect(expandGlossaryWildcard('^们', '守卫'), '守卫们');
      expect(expandGlossaryWildcard('老^们', '守卫'), '老守卫们');
      // Hyphens are strictly literal now.
      expect(expandGlossaryWildcard('-', 'warden'), '-');
      expect(expandGlossaryWildcard('-s', 'warden'), '-s');
      expect(expandGlossaryWildcard('two-leg', 'human'), 'two-leg');
      expect(expandGlossaryWildcard('self-', 'guard'), 'self-');
    });

    test('TermMatcher matches ^ wildcard-expanded sourceAliases', () {
      final term = GlossaryTerm(
        id: 't1',
        bookId: 'b1',
        collectionId: null,
        source: 'warden',
        target: '守卫',
        typeKey: 'role',
        typeLabel: '身份',
        mode: GlossaryTermMode.fixed,
        note: '',
        priority: 10,
        active: true,
        caseSensitive: false,
        attributes: const <String, String>{},
        sourceAliases: const <String>['^s', '^ed', 'head^'],
        createdAt: now,
        updatedAt: now,
      );

      final matches = TermMatcher().match(
        'The wardens met the headwarden who wardened the gate.',
        <GlossaryTerm>[term],
      );
      expect(
        matches.map((m) => m.matchedText).toList(),
        <String>['wardens', 'headwarden', 'wardened'],
      );
    });

    test('TranslationPostprocessor expands ^ wildcard error variants against term.target', () {
      final term = GlossaryTerm(
        id: 't2',
        bookId: 'b1',
        collectionId: null,
        source: 'warden',
        target: '守卫',
        typeKey: 'role',
        typeLabel: '身份',
        mode: GlossaryTermMode.fixed,
        note: '',
        priority: 10,
        active: true,
        caseSensitive: false,
        attributes: const <String, String>{},
        variants: const <String>['^们', '^者', '老^'],
        createdAt: now,
        updatedAt: now,
      );

      final res = TranslationPostprocessor().apply(
        translated: '守卫们、守卫者和老守卫都来到了门口。',
        matchedTerms: <GlossaryTerm>[term],
        variantsByTerm: <String, List<String>>{
          term.id: term.variants,
        },
      );
      expect(res.text, '守卫、守卫和守卫都来到了门口。');
      expect(res.repairs, isNotEmpty);
    });
  });
}
