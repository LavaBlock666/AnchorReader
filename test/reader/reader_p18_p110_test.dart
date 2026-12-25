import 'package:anchor_reader/core/widgets/app_toast.dart';
import 'package:anchor_reader/domain/reader/interaction/lookup_token_rules.dart';
import 'package:anchor_reader/domain/reader/interaction/text_selection_range.dart';
import 'package:anchor_reader/features/reader/selection_action_bar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const rules = LookupTokenRules.defaults;

  group('snapUnitRangeAtOffset & whitespace hygiene', () {
    test('snaps English words, abbreviations, digits, and non-ASCII units', () {
      const text = "Wait, don't check e.g. 2026 中文!";

      final waitRange = snapUnitRangeAtOffset(text, 1, rules)!;
      expect(text.substring(waitRange.start, waitRange.end), 'Wait');

      final dontOffset = text.indexOf("don't") + 2;
      final dontRange = snapUnitRangeAtOffset(text, dontOffset, rules)!;
      expect(text.substring(dontRange.start, dontRange.end), "don't");

      final abbrOffset = text.indexOf('e.g.') + 2;
      final abbrRange = snapUnitRangeAtOffset(text, abbrOffset, rules)!;
      expect(text.substring(abbrRange.start, abbrRange.end), 'e.g.');

      final numOffset = text.indexOf('2026') + 1;
      final numRange = snapUnitRangeAtOffset(text, numOffset, rules)!;
      expect(text.substring(numRange.start, numRange.end), '2026');

      final cjkOffset = text.indexOf('文');
      final cjkRange = snapUnitRangeAtOffset(text, cjkOffset, rules)!;
      expect(text.substring(cjkRange.start, cjkRange.end), '文');
    });

    test('never snaps blank-only cells/spaces to a highlight range', () {
      const blanksOnly = '   \u00A0\n\t  ';
      expect(snapUnitRangeAtOffset(blanksOnly, 2, rules), isNull);
      expect(
        snapUnitRangeAtOffset(blanksOnly, 2, rules, allowWhitespaceFallback: true),
        isNull,
      );

      const spaced = 'Alpha     Beta';
      expect(snapUnitRangeAtOffset(spaced, 7, rules), isNull);
      final snapped = snapUnitRangeAtOffset(
        spaced,
        7,
        rules,
        allowWhitespaceFallback: true,
      )!;
      expect(spaced.substring(snapped.start, snapped.end), 'Alpha');
    });

    test('computeTrimmedHighlightLineRanges strips line blanks/NBSP while keeping intra-line spaces', () {
      const codeBlock = '  foo bar  \n   \u00A0  \n\tbaz qux\t';
      final ranges =
          computeTrimmedHighlightLineRanges(codeBlock, 0, codeBlock.length);
      expect(ranges.length, 2);
      expect(codeBlock.substring(ranges[0].start, ranges[0].end), 'foo bar');
      expect(codeBlock.substring(ranges[1].start, ranges[1].end), 'baz qux');
    });
  });

  group('Punctuation boundary inclusion rule', () {
    const line = 'She said, "Hello, brave world!" quietly.';
    const block = SelectableBlockRef(
      id: 'p0',
      order: 0,
      sourceText: line,
    );

    test('keeps single-word selection free of leading/trailing punctuation', () {
      final start = line.indexOf('Hello');
      final ep = ReaderSelectionEndpoint(
        blockId: 'p0',
        order: 0,
        start: start,
        end: start + 'Hello'.length,
      );
      final raw = ReaderTextSelection(anchor: ep, focus: ep);
      final adjusted = applySelectionPunctuationRule(raw, const [block]);
      expect(adjusted.extractSelectedText(const [block]), 'Hello');
    });

    test('includes touching start and end punctuation for multi-word selection', () {
      final hStart = line.indexOf('Hello');
      final wStart = line.indexOf('world');
      final raw = ReaderTextSelection(
        anchor: ReaderSelectionEndpoint(
          blockId: 'p0',
          order: 0,
          start: hStart,
          end: hStart + 'Hello'.length,
        ),
        focus: ReaderSelectionEndpoint(
          blockId: 'p0',
          order: 0,
          start: wStart,
          end: wStart + 'world'.length,
        ),
      );
      final adjusted = applySelectionPunctuationRule(raw, const [block]);
      expect(
        adjusted.extractSelectedText(const [block]),
        '"Hello, brave world!"',
      );
    });
  });

  group('Expand selection (扩选)', () {
    const para =
        'Mr. Stark arrived at dawn. "Is it cold outside?" he asked! Finally everyone slept.';
    const nextPara = '   Second paragraph begins softly. Another line follows.  ';
    const b0 = SelectableBlockRef(id: 'b0', order: 0, sourceText: para);
    const b1 = SelectableBlockRef(id: 'b1', order: 1, sourceText: nextPara);
    const blocks = [b0, b1];

    test('expands partial sentence -> full sentence -> full paragraph -> hides button', () {
      final dawnStart = para.indexOf('dawn');
      final ep = ReaderSelectionEndpoint(
        blockId: 'b0',
        order: 0,
        start: dawnStart,
        end: dawnStart + 'dawn'.length,
      );
      final wordSel = ReaderTextSelection(anchor: ep, focus: ep);
      expect(canExpandSelection(wordSel, blocks), isTrue);

      // Step 1: < 1 sentence -> whole first sentence (Mr. does not break sentence).
      final sentSel = expandSelection(wordSel, blocks)!;
      expect(
        sentSel.extractSelectedText(blocks),
        'Mr. Stark arrived at dawn.',
      );
      expect(canExpandSelection(sentSel, blocks), isTrue);

      // Step 2: 1 sentence -> full paragraph.
      final paraSel = expandSelection(sentSel, blocks)!;
      expect(paraSel.extractSelectedText(blocks), para);
      expect(canExpandSelection(paraSel, blocks), isFalse);
      expect(expandSelection(paraSel, blocks), isNull);
    });

    test('expands multi-sentence intra-paragraph directly to full paragraph', () {
      final s1 = para.indexOf('dawn');
      final s2 = para.indexOf('cold');
      final multiSent = ReaderTextSelection(
        anchor: ReaderSelectionEndpoint(
          blockId: 'b0',
          order: 0,
          start: s1,
          end: s1 + 4,
        ),
        focus: ReaderSelectionEndpoint(
          blockId: 'b0',
          order: 0,
          start: s2,
          end: s2 + 4,
        ),
      );
      expect(canExpandSelection(multiSent, blocks), isTrue);
      final expanded = expandSelection(multiSent, blocks)!;
      expect(expanded.extractSelectedText(blocks), para);
      expect(canExpandSelection(expanded, blocks), isFalse);
    });

    test('expands cross-paragraph selection to complete spanned paragraphs', () {
      final aStart = para.indexOf('Finally');
      final bEnd = nextPara.indexOf('begins') + 'begins'.length;
      final cross = ReaderTextSelection(
        anchor: ReaderSelectionEndpoint(
          blockId: 'b0',
          order: 0,
          start: aStart,
          end: aStart + 'Finally'.length,
        ),
        focus: ReaderSelectionEndpoint(
          blockId: 'b1',
          order: 1,
          start: nextPara.indexOf('begins'),
          end: bEnd,
        ),
      );
      expect(canExpandSelection(cross, blocks), isTrue);
      final expanded = expandSelection(cross, blocks)!;
      expect(
        expanded.extractSelectedText(blocks),
        '$para\n${nextPara.trim()}',
      );
      expect(canExpandSelection(expanded, blocks), isFalse);
    });
  });

  group('ReaderTextSelection slicing & cross-page deduplication', () {
    const pText = 'First page tail fragment and second page head fragment.';
    const slice1 = SelectableBlockRef(
      id: 'ch0_b0_c0',
      order: 0,
      sourceText: pText,
      sliceStart: 0,
      sliceEnd: 24,
    );
    const slice2 = SelectableBlockRef(
      id: 'ch0_b0_c0',
      order: 0,
      sourceText: pText,
      sliceStart: 24,
      sliceEnd: pText.length,
    );

    test('deduplicates same blockId slices across pages without duplicating text', () {
      final sel = ReaderTextSelection(
        anchor: const ReaderSelectionEndpoint(
          blockId: 'ch0_b0_c0',
          order: 0,
          start: 11,
          end: 15,
        ),
        focus: ReaderSelectionEndpoint(
          blockId: 'ch0_b0_c0',
          order: 0,
          start: pText.indexOf('head'),
          end: pText.indexOf('head') + 'head'.length,
        ),
      );
      expect(
        sel.extractSelectedText(const [slice1, slice2]),
        'tail fragment and second page head',
      );
    });
  });

  group('SelectionActionBar, FadingBottomEllipsisText & AppToast widgets', () {
    testWidgets('SelectionActionBar places 扩选 between 复制 and 查词 and hides it when null', (tester) async {
      var expanded = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SelectionActionBar(
                onCopy: () {},
                onExpand: () => expanded++,
                onLookup: () {},
                onNote: () {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('复制'), findsOneWidget);
      expect(find.text('扩选'), findsOneWidget);
      expect(find.text('查词'), findsOneWidget);
      expect(find.text('笔记'), findsOneWidget);

      final copyX = tester.getCenter(find.text('复制')).dx;
      final expandX = tester.getCenter(find.text('扩选')).dx;
      final lookupX = tester.getCenter(find.text('查词')).dx;
      expect(expandX, greaterThan(copyX));
      expect(expandX, lessThan(lookupX));

      await tester.tap(find.text('扩选'));
      expect(expanded, 1);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SelectionActionBar(
                onCopy: () {},
                onLookup: () {},
                onNote: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text('扩选'), findsNothing);
    });

    testWidgets('FadingBottomEllipsisText renders faint bottom ellipsis only on overflow', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 90,
              child: FadingBottomEllipsisText(
                text: 'supercalifragilisticexpialidocious',
                style: TextStyle(fontSize: 22),
              ),
            ),
          ),
        ),
      );
      expect(find.text('...'), findsOneWidget);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              child: FadingBottomEllipsisText(
                text: 'apple',
                style: TextStyle(fontSize: 22),
              ),
            ),
          ),
        ),
      );
      expect(find.text('...'), findsNothing);
    });

    testWidgets('showAppToast renders adaptive centered pill and dismisses on timer', (tester) async {
      late BuildContext capturedContext;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                capturedContext = context;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );

      showAppToast(
        capturedContext,
        '译文已复制',
        duration: const Duration(milliseconds: 500),
      );
      await tester.pump();
      expect(find.text('译文已复制'), findsOneWidget);
      final toastRect = tester.getRect(find.text('译文已复制'));
      expect(toastRect.center.dx, closeTo(400, 1.0));
      expect(toastRect.width, lessThan(200));

      await tester.pump(const Duration(milliseconds: 550));
      expect(find.text('译文已复制'), findsNothing);
    });
  });

  group('SelectableRegionRegistry text-locked drag selection integration', () {
    testWidgets('supports cross-paragraph long-press drag, expand, and text-locked paint', (tester) async {
      final stackKey = GlobalKey();
      final registry = SelectableRegionRegistry();
      ReaderSelectionEndpoint? anchor;
      ReaderTextSelection? selection;
      List<Rect> rects = const <Rect>[];
      var actionBarVisible = false;
      String? lastActionText;

      const p1 = 'Alpha morning sun rises slowly.';
      const p2 = 'Beta lantern glows brightly.';
      const allBlocks = [
        SelectableBlockRef(id: 'p1', order: 0, sourceText: p1, leadingIndentChars: 1),
        SelectableBlockRef(id: 'p2', order: 1, sourceText: p2),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onLongPressStart: (details) {
                    final hit = registry.hitEndpointAt(
                      details.globalPosition,
                      rules,
                      allowNearest: false,
                    );
                    if (hit == null) return;
                    final sel = applySelectionPunctuationRule(
                      ReaderTextSelection(anchor: hit, focus: hit),
                      allBlocks,
                    );
                    registry.setHighlight(sel);
                    setState(() {
                      anchor = hit;
                      selection = sel;
                      rects = registry.computeSelectionOverlayRects(
                        sel,
                        stackKey.currentContext,
                      );
                      actionBarVisible = false;
                    });
                  },
                  onLongPressMoveUpdate: (details) {
                    if (anchor == null) return;
                    final hit = registry.hitEndpointAt(
                      details.globalPosition,
                      rules,
                      allowNearest: true,
                    );
                    if (hit == null) return;
                    final sel = applySelectionPunctuationRule(
                      ReaderTextSelection(anchor: anchor!, focus: hit),
                      allBlocks,
                    );
                    registry.setHighlight(sel);
                    setState(() {
                      selection = sel;
                      rects = registry.computeSelectionOverlayRects(
                        sel,
                        stackKey.currentContext,
                      );
                    });
                  },
                  onLongPressEnd: (_) {
                    setState(() {
                      anchor = null;
                      actionBarVisible = selection != null && rects.isNotEmpty;
                    });
                  },
                  child: Stack(
                    key: stackKey,
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableTextRegion(
                              registry: registry,
                              blockRef: allBlocks[0],
                              child: const Text.rich(
                                TextSpan(
                                  children: [
                                    WidgetSpan(child: SizedBox(width: 24, height: 0)),
                                    TextSpan(text: p1),
                                  ],
                                ),
                                style: TextStyle(fontSize: 18),
                              ),
                            ),
                            const SizedBox(height: 16),
                            SelectableTextRegion(
                              registry: registry,
                              blockRef: allBlocks[1],
                              child: const Text(
                                p2,
                                style: TextStyle(fontSize: 18),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (actionBarVisible && selection != null && rects.isNotEmpty)
                        Positioned(
                          left: 20,
                          top: 150,
                          child: SelectionActionBar(
                            onCopy: () {
                              lastActionText = selection!.extractSelectedText(
                                allBlocks,
                              );
                            },
                            onExpand: canExpandSelection(selection!, allBlocks)
                                ? () {
                                    final expanded = expandSelection(
                                      selection!,
                                      allBlocks,
                                    )!;
                                    registry.setHighlight(expanded);
                                    setState(() {
                                      selection = expanded;
                                    });
                                  }
                                : null,
                            onLookup: () {},
                            onNote: () {},
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );

      final p1Rect = tester.getRect(find.byType(RichText).first);
      final p2Rect = tester.getRect(find.text(p2));

      final gesture = await tester.startGesture(
        Offset(p1Rect.left + 40, p1Rect.center.dy),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      expect(selection, isNotNull);
      expect(registry.highlightNotifier.value, selection);

      await gesture.moveTo(Offset(p2Rect.left + 90, p2Rect.center.dy));
      await tester.pump();
      expect(selection!.first.blockId, 'p1');
      expect(selection!.last.blockId, 'p2');
      expect(rects.length, greaterThanOrEqualTo(2));

      await gesture.up();
      await tester.pump();
      expect(actionBarVisible, isTrue);
      expect(find.text('扩选'), findsOneWidget);

      await tester.tap(find.text('扩选'));
      await tester.pump();
      expect(find.text('扩选'), findsNothing);

      await tester.tap(find.text('复制'));
      await tester.pump();
      expect(lastActionText, '$p1\n$p2');
    });
  });

  group('Lookup eligibility, handle resizing, and action bar hiding', () {
    test('isSelectionLookupEligible enforces doubled limits, non-English rejection, and single-paragraph rules', () {
      expect(isSelectionLookupEligible('ephemeral'), isTrue);
      expect(isSelectionLookupEligible('a stitch in time saves nine'), isTrue);
      // 13 words is now allowed under maxWords = 24.
      expect(
        isSelectionLookupEligible(
          'one two three four five six seven eight nine ten eleven twelve thirteen',
        ),
        isTrue,
      );
      expect(isSelectionLookupEligible('first line\nsecond line'), isFalse);
      // Non-English characters (e.g. Chinese) must hide 查词.
      expect(isSelectionLookupEligible('hello 世界'), isFalse);
      expect(isSelectionLookupEligible('中文测试'), isFalse);
      // 25 words exceeds maxWords = 24.
      expect(
        isSelectionLookupEligible(
          List.generate(25, (i) => 'w$i').join(' '),
        ),
        isFalse,
      );
      // > 160 chars exceeds maxChars = 160.
      expect(isSelectionLookupEligible('a ' * 85), isFalse);
    });

    test('snapUnitRangeAtOffset never selects standalone punctuation', () {
      const text = '"Hello," ... world!';
      // Tapping opening quote snaps to Hello, not the quote alone.
      final quoteHit = snapUnitRangeAtOffset(text, 0, rules);
      expect(quoteHit, isNotNull);
      expect(text.substring(quoteHit!.start, quoteHit.end), 'Hello');

      // Tapping ellipsis in mixed text snaps to adjacent word rather than punctuation;
      // pure punctuation text returns null.
      final ellipsisIdx = text.indexOf('...');
      final ellipsisHit = snapUnitRangeAtOffset(text, ellipsisIdx + 1, rules);
      expect(ellipsisHit, isNotNull);
      expect(text.substring(ellipsisHit!.start, ellipsisHit.end), 'Hello');
      expect(snapUnitRangeAtOffset('... — !', 2, rules), isNull);

      // Tapping trailing punctuation right after world snaps to world.
      final bangIdx = text.indexOf('!');
      final bangHit = snapUnitRangeAtOffset(text, bangIdx, rules);
      expect(bangHit, isNotNull);
      expect(text.substring(bangHit!.start, bangHit.end), 'world');
    });

    test('computeFloatingBarPosition avoids drag handles below selection when above lacks space', () {
      // Selection near top edge so aboveY would be < safePadding.top + 8.
      const containerSize = Size(440, 800);
      const barSize = Size(200, 44);
      final highlightRect = const Rect.fromLTWH(40, 20, 120, 24);
      final startHandle = SelectionDragHandle.positionForAnchor(
        anchorRect: highlightRect,
        isStart: true,
      );
      final endHandle = SelectionDragHandle.positionForAnchor(
        anchorRect: highlightRect,
        isStart: false,
      );
      final pos = computeFloatingBarPosition(
        highlightRects: [highlightRect],
        containerSize: containerSize,
        barSize: barSize,
        startHandleAnchorRect: highlightRect,
        endHandleAnchorRect: highlightRect,
      );
      // Should sit below at maxBottom + 8 = 52 and shift horizontally clear of handles.
      expect(pos.dy, 52.0);
      final barRect = Rect.fromLTWH(pos.dx, pos.dy, barSize.width, barSize.height);
      final startBox = Rect.fromLTWH(
        startHandle.dx,
        startHandle.dy,
        SelectionDragHandle.hitBoxSize.width,
        SelectionDragHandle.hitBoxSize.height,
      );
      final endBox = Rect.fromLTWH(
        endHandle.dx,
        endHandle.dy,
        SelectionDragHandle.hitBoxSize.width,
        SelectionDragHandle.hitBoxSize.height,
      );
      expect(barRect.overlaps(startBox), isFalse);
      expect(barRect.overlaps(endBox), isFalse);

      // When horizontal room at belowY is too narrow, falls back cleanly below the handles.
      final narrowPos = computeFloatingBarPosition(
        highlightRects: [highlightRect],
        containerSize: const Size(360, 800),
        barSize: barSize,
        startHandleAnchorRect: highlightRect,
        endHandleAnchorRect: highlightRect,
      );
      expect(narrowPos.dy, highlightRect.bottom + 44.0);
    });

    test('computePopupExternalBarPosition picks closer-to-center edge outside popup and left-aligns', () {
      const screenSize = Size(400, 800);
      const barSize = Size(160, 44);
      // Popup in upper half: bottom edge is closer to screen center (400) than top edge.
      final upperPopup = const Rect.fromLTWH(60, 80, 280, 220);
      final belowPos = computePopupExternalBarPosition(
        popupRect: upperPopup,
        screenSize: screenSize,
        barSize: barSize,
      );
      expect(belowPos.dx, 60.0);
      expect(belowPos.dy, upperPopup.bottom + 8);

      // Popup in lower half: top edge is closer to screen center (400) than bottom edge.
      final lowerPopup = const Rect.fromLTWH(60, 480, 280, 220);
      final abovePos = computePopupExternalBarPosition(
        popupRect: lowerPopup,
        screenSize: screenSize,
        barSize: barSize,
      );
      expect(abovePos.dx, 60.0);
      expect(abovePos.dy, lowerPopup.top - 8 - barSize.height);
    });

    test('extractEdgeUnitEndpoint strips punctuation and handle resize restores 扩选', () {
      const text = 'She whispered, "Hello, brave world!" softly.';
      const block = SelectableBlockRef(id: 'b0', order: 0, sourceText: text);
      final blocks = [block];

      // Multi-word selection starts with leading quote & ends with exclamation+quote.
      final hStart = text.indexOf('Hello');
      final wStart = text.indexOf('world');
      final phrase = applySelectionPunctuationRule(
        ReaderTextSelection(
          anchor: ReaderSelectionEndpoint(
            blockId: 'b0',
            order: 0,
            start: hStart,
            end: hStart + 'Hello'.length,
          ),
          focus: ReaderSelectionEndpoint(
            blockId: 'b0',
            order: 0,
            start: wStart,
            end: wStart + 'world'.length,
          ),
        ),
        blocks,
      );
      expect(phrase.extractSelectedText(blocks), '"Hello, brave world!"');

      // Dragging start handle to `world` leaves single-word `world` without trailing punctuation.
      final fixedEnd = extractEdgeUnitEndpoint(
        phrase,
        blocks,
        rules,
        fromStart: false,
      );
      final shrunk = applySelectionPunctuationRule(
        ReaderTextSelection(anchor: fixedEnd, focus: fixedEnd),
        blocks,
      );
      expect(shrunk.extractSelectedText(blocks), 'world');
      expect(canExpandSelection(shrunk, blocks), isTrue);

      // Expand word -> sentence -> full paragraph -> canExpandSelection becomes false; shrink handle restores true.
      final sent = expandSelection(shrunk, blocks)!;
      expect(sent.extractSelectedText(blocks), 'She whispered, "Hello, brave world!"');
      expect(canExpandSelection(sent, blocks), isTrue);

      final full = expandSelection(sent, blocks)!;
      expect(canExpandSelection(full, blocks), isFalse);
      final shrunkBack = ReaderTextSelection(
        anchor: extractEdgeUnitEndpoint(full, blocks, rules, fromStart: true),
        focus: shrunk.focus,
      );
      expect(canExpandSelection(shrunkBack, blocks), isTrue);
    });

    testWidgets('SelectionActionBar hides 查词 when onLookup is null and SelectionDragHandle fires drag callbacks', (tester) async {
      var dragUpdates = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                Center(
                  child: SelectionActionBar(
                    onCopy: () {},
                    onLookup: null,
                    onNote: () {},
                  ),
                ),
                Positioned(
                  left: 100,
                  top: 200,
                  child: SelectionDragHandle(
                    isStart: false,
                    color: Colors.blue,
                    onPanStart: (_) {},
                    onPanUpdate: (_) => dragUpdates++,
                    onPanEnd: (_) {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('复制'), findsOneWidget);
      expect(find.text('笔记'), findsOneWidget);
      expect(find.text('查词'), findsNothing);

      final barMaterial = tester.widget<Material>(
        find.descendant(
          of: find.byType(SelectionActionBar),
          matching: find.byType(Material),
        ),
      );
      expect(barMaterial.elevation, 0);
      final barShadowBox = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(SelectionActionBar),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final decoration = barShadowBox.decoration as BoxDecoration;
      expect(decoration.boxShadow, isNotNull);
      expect(decoration.boxShadow!.single.blurRadius, 6);
      expect(
        decoration.boxShadow!.single.color.a,
        closeTo(0.10, 0.005),
      );

      await tester.drag(
        find.byType(SelectionDragHandle),
        const Offset(40, 0),
      );
      await tester.pump();
      expect(dragUpdates, greaterThan(0));
    });

    testWidgets('computeSelectionHandleAnchorRects preserves unclipped bottom near clip edge and drops when outside', (tester) async {
      final registry = SelectableRegionRegistry();
      addTearDown(registry.dispose);
      final overlayKey = GlobalKey();
      const text = 'Alpha beta gamma delta';
      const ref = SelectableBlockRef(id: 'b0', order: 0, sourceText: text);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              key: overlayKey,
              children: [
                Positioned(
                  left: 20,
                  top: 100,
                  width: 300,
                  child: SelectableTextRegion(
                    registry: registry,
                    blockRef: ref,
                    child: const Text(
                      text,
                      style: TextStyle(fontSize: 18, height: 1.4),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      final selection = ReaderTextSelection(
        anchor: const ReaderSelectionEndpoint(
          blockId: 'b0',
          order: 0,
          start: 0,
          end: 5,
        ),
        focus: const ReaderSelectionEndpoint(
          blockId: 'b0',
          order: 0,
          start: 6,
          end: 10,
        ),
      );

      final unclipped = registry.computeSelectionHandleAnchorRects(
        selection,
        overlayKey.currentContext,
      );
      expect(unclipped.startRect, isNotNull);
      expect(unclipped.endRect, isNotNull);

      // Clip top cuts partway through the line height: anchor bottom must remain unclipped!
      final midY = (unclipped.startRect!.top + unclipped.startRect!.bottom) / 2;
      final partiallyClipped = registry.computeSelectionHandleAnchorRects(
        selection,
        overlayKey.currentContext,
        clipRect: Rect.fromLTRB(0, midY, 400, 500),
      );
      expect(partiallyClipped.startRect, isNotNull);
      expect(
        partiallyClipped.startRect!.bottom,
        closeTo(unclipped.startRect!.bottom, 0.5),
      );

      // Clip well above or below handle & text drops anchor to null.
      final completelyOutside = registry.computeSelectionHandleAnchorRects(
        selection,
        overlayKey.currentContext,
        clipRect: const Rect.fromLTRB(0, 300, 400, 600),
      );
      expect(completelyOutside.startRect, isNull);
      expect(completelyOutside.endRect, isNull);
    });
  });
}
