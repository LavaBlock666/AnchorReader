import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/translation/inline_format_tags.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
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

  group('Dynamic multi-format & inverted folding', () {
    test('folds majority-italic sentence with upright emphasis even when multi-word glossary term spans style boundary', () {
      const text = "Isn't she a junior scholar now?";
      const inlines = <EpubInline>[
        EpubInline(text: "Isn't she a ", italic: true),
        EpubInline(text: 'junior'),
        EpubInline(text: ' scholar now?', italic: true),
      ];

      final noTerms = injectInlineFormatTags(text: text, inlines: inlines);
      expect(noTerms.invertItalic, isTrue);
      expect(noTerms.invertBold, isFalse);
      expect(noTerms.coupledBoldToItalic, isFalse);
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

    test('folds majority-bold sentence independently and round-trips back to <b>', () {
      const text = "Isn't she a junior scholar now?";
      const inlines = <EpubInline>[
        EpubInline(text: "Isn't she a ", bold: true),
        EpubInline(text: 'junior'),
        EpubInline(text: ' scholar now?', bold: true),
      ];

      final injected = injectInlineFormatTags(text: text, inlines: inlines);
      expect(injected.invertItalic, isFalse);
      expect(injected.invertBold, isTrue);
      expect(injected.coupledBoldToItalic, isFalse);
      expect(injected.hasItalicTags, isFalse);
      expect(injected.hasBoldTags, isTrue);
      expect(injected.taggedText, "Isn't she a 『junior』 scholar now?");

      final decoded = validateAndNormalizeInlineTags(
        translated: "她难道不是『初级』学者吗？",
        expectItalic: injected.hasItalicTags,
        expectBold: injected.hasBoldTags,
        invertBold: injected.invertBold,
      );
      expect(decoded.valid, isTrue);
      expect(decoded.text, '<b>她难道不是</b>初级<b>学者吗？</b>');
    });

    test('couples compound bold+italic runs with identical effective spans into a single 「」 pair', () {
      const text = "Isn't she a junior scholar now?";
      final bothInv = injectInlineFormatTags(
        text: text,
        inlines: const <EpubInline>[
          EpubInline(text: "Isn't she a ", bold: true, italic: true),
          EpubInline(text: 'junior'),
          EpubInline(text: ' scholar now?', bold: true, italic: true),
        ],
      );
      expect(bothInv.invertItalic, isTrue);
      expect(bothInv.invertBold, isTrue);
      expect(bothInv.coupledBoldToItalic, isTrue);
      expect(bothInv.hasItalicTags, isTrue);
      expect(bothInv.hasBoldTags, isFalse);
      expect(bothInv.taggedText, "Isn't she a 「junior」 scholar now?");
      final decodedBoth = validateAndNormalizeInlineTags(
        translated: '她难道不是「初级」学者吗？',
        expectItalic: bothInv.hasItalicTags,
        expectBold: bothInv.hasBoldTags,
        invertItalic: bothInv.invertItalic,
        invertBold: bothInv.invertBold,
        coupledBoldToItalic: bothInv.coupledBoldToItalic,
      );
      expect(decodedBoth.valid, isTrue);
      expect(decodedBoth.text, '<b><i>她难道不是</i></b>初级<b><i>学者吗？</i></b>');

      final invItNormBold = injectInlineFormatTags(
        text: text,
        inlines: const <EpubInline>[
          EpubInline(text: "Isn't she a ", italic: true),
          EpubInline(text: 'junior', bold: true),
          EpubInline(text: ' scholar now?', italic: true),
        ],
      );
      expect(invItNormBold.invertItalic, isTrue);
      expect(invItNormBold.invertBold, isFalse);
      expect(invItNormBold.coupledBoldToItalic, isTrue);
      expect(invItNormBold.hasItalicTags, isTrue);
      expect(invItNormBold.hasBoldTags, isFalse);
      expect(invItNormBold.taggedText, "Isn't she a 「junior」 scholar now?");
      final decodedMixed = validateAndNormalizeInlineTags(
        translated: '她难道不是「初级」学者吗？',
        expectItalic: invItNormBold.hasItalicTags,
        expectBold: invItNormBold.hasBoldTags,
        invertItalic: invItNormBold.invertItalic,
        invertBold: invItNormBold.invertBold,
        coupledBoldToItalic: invItNormBold.coupledBoldToItalic,
      );
      expect(decodedMixed.text, '<i>她难道不是</i><b>初级</b><i>学者吗？</i>');

      final normCompound = injectInlineFormatTags(
        text: 'She is a bright scholar.',
        inlines: const <EpubInline>[
          EpubInline(text: 'She is a '),
          EpubInline(text: 'bright', bold: true, italic: true),
          EpubInline(text: ' scholar.'),
        ],
      );
      expect(normCompound.coupledBoldToItalic, isTrue);
      expect(normCompound.hasItalicTags, isTrue);
      expect(normCompound.hasBoldTags, isFalse);
      expect(normCompound.taggedText, 'She is a 「bright」 scholar.');
      final decodedNormCompound = validateAndNormalizeInlineTags(
        translated: '她是个「聪明」的学者。',
        expectItalic: normCompound.hasItalicTags,
        expectBold: normCompound.hasBoldTags,
        coupledBoldToItalic: normCompound.coupledBoldToItalic,
      );
      expect(decodedNormCompound.text, '她是个<b><i>聪明</i></b>的学者。');
    });

    test('emits minimal nesting and preserves whole-slice style for non-coupled compound formats', () {
      const text = 'She is a bright scholar now.';
      final wholeItBoldWord = injectInlineFormatTags(
        text: text,
        inlines: const <EpubInline>[
          EpubInline(text: 'She is a ', italic: true),
          EpubInline(text: 'bright', italic: true, bold: true),
          EpubInline(text: ' scholar now.', italic: true),
        ],
      );
      expect(wholeItBoldWord.wholeSliceItalic, isTrue);
      expect(wholeItBoldWord.hasItalicTags, isFalse);
      expect(wholeItBoldWord.hasBoldTags, isTrue);
      expect(wholeItBoldWord.taggedText, 'She is a 『bright』 scholar now.');
      final decoded = validateAndNormalizeInlineTags(
        translated: '她现在是个『聪明』的学者。',
        expectItalic: wholeItBoldWord.hasItalicTags,
        expectBold: wholeItBoldWord.hasBoldTags,
        wholeSliceItalic: wholeItBoldWord.wholeSliceItalic,
      );
      expect(decoded.text, '<i>她现在是个</i><b><i>聪明</i></b><i>的学者。</i>');

      final nested = injectInlineFormatTags(
        text: 'Hello brave world waits outside today.',
        inlines: const <EpubInline>[
          EpubInline(text: 'Hello ', bold: true, italic: true),
          EpubInline(text: 'brave world', bold: true),
          EpubInline(text: ' waits outside today.'),
        ],
      );
      expect(nested.taggedText, '『「Hello」 brave world』 waits outside today.');

      final nestedInvertedBold = injectInlineFormatTags(
        text: 'Hello brave world today.',
        inlines: const <EpubInline>[
          EpubInline(text: 'Hello ', bold: true, italic: true),
          EpubInline(text: 'brave world', bold: true),
          EpubInline(text: ' today.'),
        ],
      );
      expect(nestedInvertedBold.invertBold, isTrue);
      expect(nestedInvertedBold.taggedText, '「Hello」 brave world 『today.』');
    });

    test('does not falsely invert across a sentence boundary even when styled part is 2x longer', () {
      const text = "He gasped. I can't believe this is happening right now.";
      const inlines = <EpubInline>[
        EpubInline(text: 'He gasped. '),
        EpubInline(
          text: "I can't believe this is happening right now.",
          italic: true,
        ),
      ];
      final res = injectInlineFormatTags(text: text, inlines: inlines);
      expect(res.invertItalic, isFalse);
      expect(
        res.taggedText,
        "He gasped. 「I can't believe this is happening right now.」",
      );
    });

    test('SentenceSplitter dynamically isolates inverted style regimes from normal ones', () {
      const p =
          "He gasped. Isn't she a junior scholar now? Everything seemed fine.";
      final inlines = const <EpubInline>[
        EpubInline(text: 'He gasped. '),
        EpubInline(text: "Isn't she a ", italic: true),
        EpubInline(text: 'junior'),
        EpubInline(text: ' scholar now? ', italic: true),
        EpubInline(text: 'Everything seemed fine.'),
      ];
      final slices = SentenceSplitter.split(
        p,
        mergeMode: SentenceMergeMode.longChunk,
        styleSpans: buildStyleSpansFromInlines(inlines),
      );
      expect(slices.map((s) => s.text).toList(), <String>[
        'He gasped.',
        "Isn't she a junior scholar now?",
        'Everything seemed fine.',
      ]);

      const p2 = "Isn't she a junior scholar now? Everything seemed fine.";
      const inlines2 = <EpubInline>[
        EpubInline(text: "Isn't she a ", italic: true),
        EpubInline(text: 'junior'),
        EpubInline(text: ' scholar now? Everything seemed fine.', italic: true),
      ];
      final slices2 = SentenceSplitter.split(
        p2,
        mergeMode: SentenceMergeMode.longChunk,
        styleSpans: buildStyleSpansFromInlines(inlines2),
      );
      expect(slices2, hasLength(1));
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

    test('foldInvertedFormatWireMarkers folds italic, bold, and compound wire text cleanly', () {
      final foldedIt = foldInvertedItalicWireMarkers(
        "「Isn't she a」 junior 「scholar now?」",
      );
      expect(foldedIt.inverted, isTrue);
      expect(foldedIt.text, "Isn't she a 「junior」 scholar now?");

      final foldedBold = foldInvertedFormatWireMarkers(
        "『Isn't she a』 junior 『scholar now?』",
      );
      expect(foldedBold.invertBold, isTrue);
      expect(foldedBold.text, "Isn't she a 『junior』 scholar now?");

      final foldedCompound = foldInvertedFormatWireMarkers(
        "『「Isn't she a」』 junior 『「scholar now?」』",
      );
      expect(foldedCompound.invertItalic, isTrue);
      expect(foldedCompound.invertBold, isTrue);
      expect(foldedCompound.coupledBoldToItalic, isTrue);
      expect(foldedCompound.text, "Isn't she a 「junior」 scholar now?");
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
