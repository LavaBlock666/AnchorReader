import 'dart:io';

import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/typography/hyphenator.dart';
import 'package:anchor_reader/domain/reader/interaction/lookup_token_rules.dart';
import 'package:anchor_reader/domain/reader/interaction/non_paragraph_lookup.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('blockTapModeFor and isNonParagraphTextBlock distinguish prose vs non-paragraph blocks', () {
    expect(blockTapModeFor(EpubBlockType.paragraph), BlockTapMode.bodyParagraph);
    expect(isNonParagraphTextBlock(EpubBlockType.paragraph), isFalse);

    expect(blockTapModeFor(EpubBlockType.quote), BlockTapMode.translatableNonParagraph);
    expect(blockTapModeFor(EpubBlockType.listItem), BlockTapMode.translatableNonParagraph);
    expect(blockTapModeFor(EpubBlockType.heading), BlockTapMode.lookupOnlyNonParagraph);
    expect(blockTapModeFor(EpubBlockType.pre), BlockTapMode.lookupOnlyNonParagraph);
    expect(blockTapModeFor(EpubBlockType.tableRow), BlockTapMode.translatableNonParagraph);
    expect(blockTapModeFor(EpubBlockType.image), BlockTapMode.nonText);

    for (final t in [
      EpubBlockType.heading,
      EpubBlockType.quote,
      EpubBlockType.listItem,
      EpubBlockType.pre,
      EpubBlockType.tableRow,
    ]) {
      expect(isNonParagraphTextBlock(t), isTrue);
    }
    expect(isNonParagraphTextBlock(EpubBlockType.image), isFalse);
  });

  test('tableCellWidth deducts column gaps for multi-column rows', () {
    expect(tableCellWidth(300, 1), 300);
    expect(tableCellWidth(300, 2), (300 - tableColumnGap) / 2);
    expect(tableCellWidth(300, 3), (300 - 2 * tableColumnGap) / 3);
  });

  test('per-cell lookup resolves exact words on 2-column Allegiances tableRow including page slices', () {
    const col0 = 'HOUSE STARK';
    const col1 = 'Eddard Stark, Lord of Winterfell and Warden of the North, i.e. liege lord.';

    // Scroll mode (sliceStart = 0): tapping 'Warden' in right column resolves right column text only.
    final wardenOffset = col1.indexOf('Warden') + 2;
    final scrollRightHit = resolveWordInSource(
      sourceText: col1,
      sliceStart: 0,
      sliceDisplay: col1,
      localDisplayOffset: wardenOffset,
      rules: LookupTokenRules.defaults,
    );
    expect(scrollRightHit, isNotNull);
    expect(scrollRightHit!.word, 'Warden');

    // Paged continuation slice starting at 'Warden': local offset 17 in slice resolves 'North'.
    final sliceStart = col1.indexOf('Warden');
    final sliceText = col1.substring(sliceStart);
    final northLocal = sliceText.indexOf('North') + 1;
    final pagedHit = resolveWordInSource(
      sourceText: col1,
      sliceStart: sliceStart,
      sliceDisplay: sliceText,
      localDisplayOffset: northLocal,
      rules: LookupTokenRules.defaults,
    );
    expect(pagedHit, isNotNull);
    expect(pagedHit!.word, 'North');

    // Dotted abbreviation in right cell stays intact.
    final ieLocal = sliceText.indexOf('i.e.') + 1;
    final ieHit = resolveWordInSource(
      sourceText: col1,
      sliceStart: sliceStart,
      sliceDisplay: sliceText,
      localDisplayOffset: ieLocal,
      rules: LookupTokenRules.defaults,
    );
    expect(ieHit?.word, 'i.e.');

    // Left column resolves independently without bleeding into right column.
    final starkOffset = col0.indexOf('STARK') + 2;
    final leftHit = resolveWordInSource(
      sourceText: col0,
      sliceStart: 0,
      sliceDisplay: col0,
      localDisplayOffset: starkOffset,
      rules: LookupTokenRules.defaults,
    );
    expect(leftHit?.word, 'STARK');
  });

  test('listItem and quote resolve original words cleanly across soft hyphens and page slices', () {
    final hyphenator = Hyphenator.parse(
      File('assets/hyphen/hyph_en_US.dic').readAsStringSync(),
    );
    const quoteText = 'Extraordinary circumstances reveal unmistakable loyalty beneath snow.';
    final sliceStart = quoteText.indexOf('unmistakable');
    final origSlice = quoteText.substring(sliceStart);
    final displaySlice = hyphenator.hyphenateText(origSlice);
    expect(displaySlice, contains('\u00AD'));

    final hyphenatedHit = resolveWordInSource(
      sourceText: quoteText,
      sliceStart: sliceStart,
      sliceDisplay: displaySlice,
      localDisplayOffset: originalOffsetToDisplay(
        displaySlice,
        origSlice.indexOf('unmistakable') + 5,
      ),
      rules: LookupTokenRules.defaults,
    );
    expect(hyphenatedHit?.word, 'unmistakable');

    final localTarget = originalOffsetToDisplay(
      displaySlice,
      origSlice.indexOf('loyalty') + 3,
    );
    final resolved = resolveWordInSource(
      sourceText: quoteText,
      sliceStart: sliceStart,
      sliceDisplay: displaySlice,
      localDisplayOffset: localTarget,
      rules: LookupTokenRules.defaults,
    );
    expect(resolved?.word, 'loyalty');
  });
}
