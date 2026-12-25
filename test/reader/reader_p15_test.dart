import 'package:anchor_reader/domain/reader/typography/first_line_indent.dart';
import 'package:anchor_reader/domain/reader/interaction/reader_tap_hit.dart';
import 'package:anchor_reader/domain/reader/navigation/scroll_stability.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('B4 blank-space tap hit testing', () {
    const style = TextStyle(fontSize: 18, height: 1.5, fontFamily: 'monospace');
    const body =
        'Winter fell across the quiet courtyard while distant bells rang softly. End.';

    TextPainter layoutIndentedParagraph() {
      final indentSpan = buildFirstLineIndentSpan(2.0, 18.0)!;
      final painter = TextPainter(
        text: TextSpan(
          style: style,
          children: [indentSpan, const TextSpan(text: body)],
        ),
        textDirection: TextDirection.ltr,
        maxLines: null,
      );
      painter.setPlaceholderDimensions(
        firstLineIndentPlaceholderDimensions(2.0, 18.0),
      );
      painter.layout(minWidth: 360, maxWidth: 360);
      return painter;
    }

    test('rejects leading first-line indent and line-end blank space', () {
      final painter = layoutIndentedParagraph();
      final contentBoxes = painter.getBoxesForSelection(
        const TextSelection(baseOffset: 1, extentOffset: 1 + body.length),
      );
      final metrics = painter.computeLineMetrics();
      expect(metrics.length, greaterThanOrEqualTo(2));

      // Tapping inside the 36px (2.0em) leading indent on line 1 must not hit text.
      final indentTap = Offset(12, metrics.first.height * 0.5);
      expect(
        pointHitsRenderedText(localPoint: indentTap, lineBoxes: contentBoxes),
        isFalse,
      );

      // Tapping far to the right of the short last line must not hit text.
      final lastLine = metrics.last;
      expect(lastLine.left + lastLine.width, lessThan(320));
      final lastLineCenterY =
          metrics.take(metrics.length - 1).fold<double>(0, (s, m) => s + m.height) +
              lastLine.height * 0.5;
      final rightBlankTap =
          Offset(lastLine.left + lastLine.width + 30, lastLineCenterY);
      expect(
        pointHitsRenderedText(localPoint: rightBlankTap, lineBoxes: contentBoxes),
        isFalse,
      );

      // Tapping directly on the first word ("Winter") hits both line & word boxes.
      final winterBoxes = painter.getBoxesForSelection(
        const TextSelection(baseOffset: 1, extentOffset: 7),
      );
      final winterCenter = Offset(
        (winterBoxes.first.left + winterBoxes.first.right) * 0.5,
        (winterBoxes.first.top + winterBoxes.first.bottom) * 0.5,
      );
      expect(
        pointHitsRenderedText(localPoint: winterCenter, lineBoxes: contentBoxes),
        isTrue,
      );
      expect(pointHitsTextBoxes(winterCenter, winterBoxes), isTrue);
    });

    test('distinguishes inter-word space from word box inside a text line', () {
      final painter = layoutIndentedParagraph();
      final contentBoxes = painter.getBoxesForSelection(
        const TextSelection(baseOffset: 1, extentOffset: 1 + body.length),
      );
      final winterBoxes = painter.getBoxesForSelection(
        const TextSelection(baseOffset: 1, extentOffset: 7),
      );
      final fellBoxes = painter.getBoxesForSelection(
        const TextSelection(baseOffset: 8, extentOffset: 12),
      );
      final spaceX = (winterBoxes.first.right + fellBoxes.first.left) * 0.5;
      final lineY = (winterBoxes.first.top + winterBoxes.first.bottom) * 0.5;
      final spaceTap = Offset(spaceX, lineY);

      expect(
        pointHitsRenderedText(localPoint: spaceTap, lineBoxes: contentBoxes),
        isTrue,
      );
      expect(pointHitsTextBoxes(spaceTap, winterBoxes), isFalse);
      expect(pointHitsTextBoxes(spaceTap, fellBoxes), isFalse);
    });

    test('rejects left and right side margins around centered short title', () {
      const title = 'PROLOGUE';
      final painter = TextPainter(
        text: const TextSpan(text: title, style: style),
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
      )..layout(minWidth: 300, maxWidth: 300);
      final lineBoxes = painter.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: title.length),
      );
      final midY = painter.height * 0.5;

      expect(
        pointHitsRenderedText(localPoint: Offset(10, midY), lineBoxes: lineBoxes),
        isFalse,
      );
      expect(
        pointHitsRenderedText(localPoint: Offset(290, midY), lineBoxes: lineBoxes),
        isFalse,
      );
      expect(
        pointHitsRenderedText(localPoint: Offset(150, midY), lineBoxes: lineBoxes),
        isTrue,
      );
    });
  });

  group('B5 scroll stability helpers', () {
    test('selectScrollAnchorForInsertion compensates only above-viewport insertions', () {
      final visible = <VisibleScrollItem>[
        (index: 10, leadingEdge: -0.02, trailingEdge: 0.03),
        (index: 11, leadingEdge: 0.04, trailingEdge: 0.35),
        (index: 12, leadingEdge: 0.36, trailingEdge: 0.80),
      ];

      // Item 10 is almost scrolled off top (trailingEdge <= 0.05), so item 11 is anchor.
      // Inserting translation at index 8 or 10 pushes item 11 down -> must compensate!
      expect(
        selectScrollAnchorForInsertion(
          visibleItems: visible,
          insertedGlobalIndex: 8,
        ),
        (index: 11, alignment: 0.04),
      );
      expect(
        selectScrollAnchorForInsertion(
          visibleItems: visible,
          insertedGlobalIndex: 10,
        ),
        (index: 11, alignment: 0.04),
      );

      // Inserting at anchor (11) or below viewport (12, 15) should expand naturally.
      expect(
        selectScrollAnchorForInsertion(
          visibleItems: visible,
          insertedGlobalIndex: 11,
        ),
        isNull,
      );
      expect(
        selectScrollAnchorForInsertion(
          visibleItems: visible,
          insertedGlobalIndex: 15,
        ),
        isNull,
      );
    });

    test('shouldEvictTranslationKey inspects chapter index parts[1]', () {
      expect(
        shouldEvictTranslationKey('canvas:3:45', currentChapter: 3),
        isFalse,
      );
      expect(
        shouldEvictTranslationKey('canvas:9:120', currentChapter: 3),
        isFalse,
      );
      expect(
        shouldEvictTranslationKey('canvas:10:0', currentChapter: 3),
        isTrue,
      );
      expect(
        shouldEvictTranslationKey('canvas:1:99', currentChapter: 9),
        isTrue,
      );
      expect(
        shouldEvictTranslationKey('badkey', currentChapter: 0),
        isTrue,
      );
    });

    test('collectScrollAutoTranslateTargets crosses chapter boundary seamlessly', () {
      final translatable = <int, Set<int>>{
        0: {2}, // only block 2 left near chapter 0 end
        1: {1, 2, 4}, // block 0 is heading/non-translatable
      };
      final targets = collectScrollAutoTranslateTargets(
        chapterBlockCounts: const [3, 5],
        isTranslatable: (c, b) => translatable[c]?.contains(b) ?? false,
        startChapter: 0,
        startBlock: 1,
        maxTargets: 4,
      );
      expect(targets, [
        (chapter: 0, block: 2),
        (chapter: 1, block: 1),
        (chapter: 1, block: 2),
        (chapter: 1, block: 4),
      ]);
    });

    test('shouldDeferScrollTranslation defers above or top-clipped blocks and reveals on scroll-up', () {
      // Block 10 is partially clipped off top (leadingEdge < 0), block 11 starts in view.
      final scrolledDown = <VisibleScrollItem>[
        (index: 10, leadingEdge: -0.05, trailingEdge: 0.12),
        (index: 11, leadingEdge: 0.13, trailingEdge: 0.45),
        (index: 12, leadingEdge: 0.46, trailingEdge: 0.85),
      ];
      expect(
        shouldDeferScrollTranslation(
          visibleItems: scrolledDown,
          translatedGlobalIndex: 8,
        ),
        isTrue,
      );
      expect(
        shouldDeferScrollTranslation(
          visibleItems: scrolledDown,
          translatedGlobalIndex: 10,
        ),
        isTrue,
      );
      expect(
        shouldDeferScrollTranslation(
          visibleItems: scrolledDown,
          translatedGlobalIndex: 11,
        ),
        isFalse,
      );
      expect(
        shouldDeferScrollTranslation(
          visibleItems: scrolledDown,
          translatedGlobalIndex: 15,
        ),
        isFalse,
      );

      // Once user scrolls back up so block 10 top edge enters viewport (>= 0), block 10 expands.
      final scrolledBackUp = <VisibleScrollItem>[
        (index: 10, leadingEdge: 0.02, trailingEdge: 0.20),
        (index: 11, leadingEdge: 0.21, trailingEdge: 0.55),
      ];
      expect(
        shouldDeferScrollTranslation(
          visibleItems: scrolledBackUp,
          translatedGlobalIndex: 10,
        ),
        isFalse,
      );
    });

    test('shouldDeferPagedTranslation defers only earlier chapters or blocks before current page', () {
      expect(
        shouldDeferPagedTranslation(
          currentChapter: 2,
          currentPageFirstBlock: 14,
          translatedChapter: 1,
          translatedBlock: 30,
        ),
        isTrue,
      );
      expect(
        shouldDeferPagedTranslation(
          currentChapter: 2,
          currentPageFirstBlock: 14,
          translatedChapter: 2,
          translatedBlock: 13,
        ),
        isTrue,
      );
      expect(
        shouldDeferPagedTranslation(
          currentChapter: 2,
          currentPageFirstBlock: 14,
          translatedChapter: 2,
          translatedBlock: 14,
        ),
        isFalse,
      );
      expect(
        shouldDeferPagedTranslation(
          currentChapter: 2,
          currentPageFirstBlock: 14,
          translatedChapter: 2,
          translatedBlock: 20,
        ),
        isFalse,
      );
    });

    test('shouldCancelTranslationTask applies tiered abort rules in paged and scroll modes', () {
      int toGlobal(int c, int b) => c * 100 + b;

      // Manual tasks stay alive within same chapter, cancelled only when crossing chapter.
      expect(
        shouldCancelTranslationTask(
          key: 'canvas:2:1',
          manual: true,
          isActive: true,
          verticalScroll: false,
          currentChapter: 2,
          currentBlock: 40,
          currentPageIndex: 5,
          queueWindow: 4,
          toGlobalBlock: toGlobal,
        ),
        isFalse,
      );
      expect(
        shouldCancelTranslationTask(
          key: 'canvas:2:1',
          manual: true,
          isActive: true,
          verticalScroll: false,
          currentChapter: 3,
          currentBlock: 0,
          currentPageIndex: 0,
          queueWindow: 4,
          toGlobalBlock: toGlobal,
        ),
        isTrue,
      );

      // Paged mode: active auto task keeps within +/- 1 page, aborts when > 1 page away.
      int? pageFor(int c, int b) => c == 1 ? b ~/ 3 : null;
      expect(
        shouldCancelTranslationTask(
          key: 'canvas:1:9', // page 3
          manual: false,
          isActive: true,
          verticalScroll: false,
          currentChapter: 1,
          currentBlock: 12,
          currentPageIndex: 4,
          queueWindow: 4,
          toGlobalBlock: toGlobal,
          pageIndexForBlock: pageFor,
        ),
        isFalse,
      );
      expect(
        shouldCancelTranslationTask(
          key: 'canvas:1:3', // page 1 vs current 4 -> distance 3 > 1
          manual: false,
          isActive: true,
          verticalScroll: false,
          currentChapter: 1,
          currentBlock: 12,
          currentPageIndex: 4,
          queueWindow: 4,
          toGlobalBlock: toGlobal,
          pageIndexForBlock: pageFor,
        ),
        isTrue,
      );

      // Scroll mode: active auto keeps -3..+10 blocks, aborts outside range; pending behind aborts immediately.
      expect(
        shouldCancelTranslationTask(
          key: 'canvas:1:18',
          manual: false,
          isActive: true,
          verticalScroll: true,
          currentChapter: 1,
          currentBlock: 20,
          currentPageIndex: 0,
          queueWindow: 4,
          toGlobalBlock: toGlobal,
        ),
        isFalse,
      );
      expect(
        shouldCancelTranslationTask(
          key: 'canvas:1:15', // -5 < -3
          manual: false,
          isActive: true,
          verticalScroll: true,
          currentChapter: 1,
          currentBlock: 20,
          currentPageIndex: 0,
          queueWindow: 4,
          toGlobalBlock: toGlobal,
        ),
        isTrue,
      );
      expect(
        shouldCancelTranslationTask(
          key: 'canvas:1:19', // queued behind currentBlock 20 -> cancel immediately
          manual: false,
          isActive: false,
          verticalScroll: true,
          currentChapter: 1,
          currentBlock: 20,
          currentPageIndex: 0,
          queueWindow: 4,
          toGlobalBlock: toGlobal,
        ),
        isTrue,
      );
    });
  });
}
