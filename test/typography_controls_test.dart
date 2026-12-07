import 'package:anchor_reader/domain/reader/typography_settings.dart';
import 'package:anchor_reader/features/settings/typography_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'slider drag previews label immediately and commits only on release',
    (tester) async {
      final committed = <TypographySettings>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TypographyControls(
                settings: TypographySettings.defaults,
                onChanged: committed.add,
              ),
            ),
          ),
        ),
      );

      expect(find.text('行距：1.70'), findsOneWidget);
      final firstSlider = find.byType(Slider).first;
      final sliderCenter = tester.getCenter(firstSlider);

      final gesture = await tester.startGesture(sliderCenter);
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();

      // Label reflects draft preview while dragging, without committing yet.
      expect(find.text('行距：1.70'), findsNothing);
      expect(committed, isEmpty);

      await gesture.up();
      await tester.pumpAndSettle();

      expect(committed.length, 1);
      expect(committed.single.lineHeight, greaterThan(1.7));
    },
  );

  testWidgets(
    'preset chips preserve non-density settings and reset restores defaults',
    (tester) async {
      final committed = <TypographySettings>[];
      const customBase = TypographySettings(
        fontFamily: ReaderFontFamily.serif,
        alignMode: TypographyAlignMode.justify,
        hyphenation: true,
        firstLineIndentMode: FirstLineIndentMode.custom,
        firstLineIndentEm: 2.0,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TypographyControls(
                settings: customBase,
                onChanged: committed.add,
              ),
            ),
          ),
        ),
      );

      ChoiceChip chip(String label) => tester.widget<ChoiceChip>(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(ChoiceChip),
            ),
          );

      expect(chip('标准').selected, isTrue);
      expect(chip('紧凑').selected, isFalse);

      await tester.tap(find.text('紧凑'));
      await tester.pump();

      expect(committed.length, 1);
      final compact = committed.last;
      expect(compact.lineHeight, TypographySettings.compact.lineHeight);
      expect(compact.marginLeft, TypographySettings.compact.marginLeft);
      expect(compact.fontFamily, ReaderFontFamily.serif);
      expect(compact.alignMode, TypographyAlignMode.justify);
      expect(compact.hyphenation, isTrue);
      expect(compact.firstLineIndentMode, FirstLineIndentMode.custom);
      expect(compact.firstLineIndentEm, 2.0);
      expect(chip('紧凑').selected, isTrue);

      await tester.ensureVisible(find.text('恢复默认'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复默认'));
      await tester.pump();
      expect(committed.last, TypographySettings.defaults);
    },
  );
}
