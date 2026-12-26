import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/translation/inline_format_tags.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 26, 20, 0);

  GlossaryTerm term(String source, String target) => GlossaryTerm(
        id: 't-$source',
        bookId: 'b1',
        collectionId: null,
        source: source,
        target: target,
        typeKey: 'term',
        typeLabel: '专名',
        mode: GlossaryTermMode.fixed,
        note: '',
        priority: 10,
        active: true,
        caseSensitive: false,
        attributes: const <String, String>{},
        createdAt: now,
        updatedAt: now,
      );

  group('Inverted italic folding', () {
    test('folds majority-italic sentence with upright emphasis even when multi-word glossary term spans style boundary', () {
      const text = "Isn't she a junior scholar now?";
      const inlines = <EpubInline>[
        EpubInline(text: "Isn't she a ", italic: true),
        EpubInline(text: 'junior'),
        EpubInline(text: ' scholar now?', italic: true),
      ];

      final noTerms = injectInlineFormatTags(text: text, inlines: inlines);
      expect(noTerms.invertItalic, isTrue);
      expect(noTerms.hasItalicTags, isTrue);
      expect(noTerms.taggedText, "Isn't she a 「junior」 scholar now?");

      final phraseMatches = TermMatcher().match(
        text,
        <GlossaryTerm>[term('junior scholar', '初级学者')],
      );
      final withPhrase = injectInlineFormatTags(
        text: text,
        inlines: inlines,
        matchedTerms: phraseMatches,
      );
      expect(withPhrase.invertItalic, isTrue);
      expect(withPhrase.hasItalicTags, isTrue);
      expect(withPhrase.taggedText, "Isn't she a 「junior」 scholar now?");
    });

    test('still clears intra-word italic splits inside a single compound glossary word', () {
      const text = 'She stood before Starbridge tonight.';
      const inlines = <EpubInline>[
        EpubInline(text: 'She stood before '),
        EpubInline(text: 'Star', italic: true),
        EpubInline(text: 'bridge tonight.'),
      ];
      final matches = TermMatcher().match(
        text,
        <GlossaryTerm>[term('Starbridge', '星桥')],
      );
      final res = injectInlineFormatTags(
        text: text,
        inlines: inlines,
        matchedTerms: matches,
      );
      expect(res.hasItalicTags, isFalse);
      expect(res.invertItalic, isFalse);
      expect(res.taggedText, text);
    });

    test('foldInvertedItalicWireMarkers folds wire-marked majority-italic text cleanly', () {
      final folded = foldInvertedItalicWireMarkers(
        "「Isn't she a」 junior 「scholar now?」",
      );
      expect(folded.inverted, isTrue);
      expect(folded.text, "Isn't she a 「junior」 scholar now?");

      final singleItalic = foldInvertedItalicWireMarkers(
        'She was 「really」 tired after the long walk.',
      );
      expect(singleItalic.inverted, isFalse);
      expect(singleItalic.text, 'She was 「really」 tired after the long walk.');
    });

    test('stripIntraWordWireMarkersForMatchedTerms preserves whole-word contrasts inside multi-word terms', () {
      final kept = stripIntraWordWireMarkersForMatchedTerms(
        "「Isn't she a」 junior 「scholar now?」",
        <GlossaryTerm>[term('junior scholar', '初级学者')],
      );
      expect(kept, "「Isn't she a」 junior 「scholar now?」");

      final stripped = stripIntraWordWireMarkersForMatchedTerms(
        'She stood before 「Star」bridge tonight.',
        <GlossaryTerm>[term('Starbridge', '星桥')],
      );
      expect(stripped, 'She stood before Starbridge tonight.');
    });
  });
}
