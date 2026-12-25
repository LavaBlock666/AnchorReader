import 'package:anchor_reader/core/widgets/compact_option_row.dart';
import 'package:anchor_reader/domain/reader/typography/typography_settings.dart';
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

      expect(find.text('行间距：1.70'), findsOneWidget);
      final firstSlider = find.byType(Slider).first;
      final sliderCenter = tester.getCenter(firstSlider);

      final gesture = await tester.startGesture(sliderCenter);
      await gesture.moveBy(const Offset(60, 0));
      await tester.pump();

      expect(find.text('行间距：1.70'), findsNothing);
      expect(committed, isEmpty);

      await gesture.up();
      await tester.pumpAndSettle();

      expect(committed.length, 1);
      expect(committed.single.lineHeight, greaterThan(1.7));
    },
  );

  testWidgets(
    'preset chips preserve non-density settings and reset restores layout while preserving font',
    (tester) async {
      final committed = <TypographySettings>[];
      final keepTogetherCommits = <bool>[];
      const customBase = TypographySettings(
        fontFamily: ReaderFontFamily.serif,
        fontWeight: 600,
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
                keepTranslationTogether: false,
                onKeepTranslationTogetherChanged: keepTogetherCommits.add,
                onChanged: committed.add,
              ),
            ),
          ),
        ),
      );

      CompactOptionTile chip(String label) => tester.widget<CompactOptionTile>(
            find.ancestor(
              of: find.text(label),
              matching: find.byType(CompactOptionTile),
            ),
          );

      expect(find.text('段落'), findsOneWidget);
      expect(find.text('页面'), findsOneWidget);
      expect(find.text('对齐方式'), findsOneWidget);
      expect(chip('标准').selected, isTrue);
      expect(chip('紧凑').selected, isFalse);

      await tester.tap(find.text('紧凑'));
      await tester.pump();

      expect(committed.length, 1);
      final compact = committed.last;
      expect(compact.lineHeight, TypographySettings.compact.lineHeight);
      expect(compact.marginLeft, TypographySettings.compact.marginLeft);
      expect(compact.fontFamily, ReaderFontFamily.serif);
      expect(compact.fontWeight, 600);
      expect(compact.alignMode, TypographyAlignMode.justify);
      expect(compact.hyphenation, isTrue);
      expect(compact.firstLineIndentMode, FirstLineIndentMode.custom);
      expect(compact.firstLineIndentEm, 2.0);
      expect(chip('紧凑').selected, isTrue);

      await tester.ensureVisible(find.text('恢复默认'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('恢复默认'));
      await tester.pump();

      expect(
        committed.last,
        TypographySettings.defaults.copyWith(
          fontFamily: ReaderFontFamily.serif,
          fontWeight: 600,
        ),
      );
      expect(keepTogetherCommits, [true]);
    },
  );

  testWidgets(
    'follow-EPUB indent switch, margin sync, font/weight moved out, and scroll hiding',
    (tester) async {
      final committed = <TypographySettings>[];
      Widget buildControls({
        required TypographySettings settings,
        bool verticalScroll = false,
      }) {
        return MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: TypographyControls(
                settings: settings,
                verticalScroll: verticalScroll,
                keepTranslationTogether: true,
                onKeepTranslationTogetherChanged: (_) {},
                onChanged: committed.add,
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(buildControls(settings: TypographySettings.defaults));

      // 字体 & 字重 moved to 阅读设置; must not appear inside TypographyControls.
      expect(find.textContaining('字重'), findsNothing);
      expect(find.byType(DropdownButton<ReaderFontFamily>), findsNothing);
      final alignDropdown = tester.widget<DropdownButton<TypographyAlignMode>>(
        find.byType(DropdownButton<TypographyAlignMode>),
      );
      expect(alignDropdown.isExpanded, isFalse);

      expect(find.text('首行缩进：跟随EPUB'), findsOneWidget);
      final indentSliderFinder = find.byType(Slider).at(4);
      expect(tester.widget<Slider>(indentSliderFinder).value, 0);

      // Turning off follow-EPUB restores custom indent (1.50 em fallback).
      final followSwitch = find.widgetWithText(SwitchListTile, '首行缩进跟随 EPUB');
      await tester.ensureVisible(followSwitch);
      await tester.pumpAndSettle();
      await tester.tap(followSwitch);
      await tester.pump();
      expect(committed.last.firstLineIndentMode, FirstLineIndentMode.custom);
      expect(committed.last.firstLineIndentEm, 1.5);

      // Dragging left margin with sync ON moves right margin together.
      final leftSliderFinder = find.byType(Slider).at(7);
      expect(tester.widget<Slider>(leftSliderFinder).min, 20);
      await tester.ensureVisible(leftSliderFinder);
      await tester.pumpAndSettle();
      await tester.drag(leftSliderFinder, const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(committed.last.marginLeft, greaterThan(20));
      expect(committed.last.marginRight, committed.last.marginLeft);

      // Turning off sync lets left/right vary independently.
      final syncSwitch = find.widgetWithText(SwitchListTile, '左右边距同步');
      await tester.ensureVisible(syncSwitch);
      await tester.pumpAndSettle();
      await tester.tap(syncSwitch);
      await tester.pump();
      expect(committed.last.syncHorizontalMargins, isFalse);

      expect(find.text('译文与段落同页'), findsOneWidget);

      // Vertical scroll hides top/bottom margin sliders and keep-together switch.
      await tester.pumpWidget(
        buildControls(
          settings: TypographySettings.defaults,
          verticalScroll: true,
        ),
      );
      expect(find.textContaining('上边距：'), findsNothing);
      expect(find.textContaining('下边距：'), findsNothing);
      expect(find.text('译文与段落同页'), findsNothing);
      expect(find.textContaining('左边距：'), findsOneWidget);
      expect(find.textContaining('右边距：'), findsOneWidget);
    },
  );
}
