import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/core/widgets/app_section_tab_bar.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/domain/glossary/glossary_codec.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/glossary_view_filter.dart';
import 'package:anchor_reader/domain/glossary/glossary_xlsx_codec.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:anchor_reader/domain/reader/translation/translation_rich_text.dart';
import 'package:anchor_reader/domain/reader/translation/translation_typography.dart';
import 'package:anchor_reader/domain/translation/prompt_budget.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:anchor_reader/features/glossary/glossary_term_editor_dialog.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

GlossaryTerm _makeTerm({
  required String id,
  required String source,
  required String target,
  GlossaryTermMode mode = GlossaryTermMode.fixed,
  int priority = 0,
  List<String> variants = const <String>[],
}) {
  final now = DateTime(2026, 12, 17);
  return GlossaryTerm(
    id: id,
    bookId: 'book-w4',
    collectionId: null,
    source: source,
    target: target,
    typeKey: 'term',
    typeLabel: termTypeLabelFor('term'),
    mode: mode,
    note: '',
    priority: priority,
    active: true,
    caseSensitive: false,
    attributes: const <String, String>{},
    variants: variants,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('Wave 4: Drawer 2-line TabBar & non-overlapping tint highlight', () {
    testWidgets('AppSectionTabBar supports single-line default and 2-line subtitle tabs', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: Column(
              children: [
                AppSectionTabBar(
                  labels: const ['目录', '书签', '阅读笔记'],
                  subtitles: const ['12', '3', '7'],
                  selectedIndex: 0,
                  onChanged: (_) {},
                ),
                AppSectionTabBar(
                  labels: const ['阅读', '布局', '翻译'],
                  selectedIndex: 1,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.text('目录'), findsOneWidget);
      expect(find.text('12'), findsOneWidget);
      expect(find.text('书签'), findsOneWidget);
      expect(find.text('3'), findsOneWidget);
      expect(find.text('阅读笔记'), findsOneWidget);
      expect(find.text('7'), findsOneWidget);
      expect(find.text('目录 (12)'), findsNothing);
    });

    test('GlossaryHighlightStyle.tint omits TextStyle.backgroundColor to avoid line overlap', () {
      const base = TextStyle(fontSize: 16, height: 1.6);
      final tint = buildGlossaryHighlightTextStyle(
        highlightStyle: GlossaryHighlightStyle.tint,
        baseStyle: base,
        brandColor: const Color(0xFF4A6FA5),
        isDark: false,
      );
      expect(tint.backgroundColor, isNull);

      final underline = buildGlossaryHighlightTextStyle(
        highlightStyle: GlossaryHighlightStyle.underline,
        baseStyle: base,
        brandColor: const Color(0xFF4A6FA5),
        isDark: false,
      );
      expect(underline.decoration, TextDecoration.underline);
    });
  });

  group('Wave 4: Soft translation guidance mode & storage/codec/UI', () {
    test('GlossaryRepository persists guidance mode, clears variants when switched, and filters by mode', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      expect(db.schemaVersion, 13);

      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-w4',
          title: 'Wave 4 Book',
          filePath: '/tmp/w4.epub',
          fileSha256: 'sha-w4',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 17),
        ),
      );
      final notes = NoteRepository(db);
      final repo = GlossaryRepository(db, notes);

      final savedFixed = await repo.upsert(
        bookId: 'book-w4',
        draft: const GlossaryTermDraft(
          source: 'padded',
          target: '轻步走过',
          typeKey: 'term',
          typeLabel: '术语',
          mode: GlossaryTermMode.fixed,
          scope: GlossaryScope.book,
          variants: ['垫步'],
          attributes: {'note_attr': 'test'},
        ),
      );
      expect(savedFixed.mode, GlossaryTermMode.fixed);
      expect(savedFixed.variants, ['垫步']);

      // Converting fixed -> guidance clears variants & attributes safely.
      final switched = await repo.upsert(
        id: savedFixed.id,
        bookId: 'book-w4',
        draft: const GlossaryTermDraft(
          source: 'padded',
          target: '多指猫轻步走过，结合语境译作踱步或溜进',
          typeKey: 'term',
          typeLabel: '术语',
          mode: GlossaryTermMode.guidance,
          scope: GlossaryScope.book,
          variants: ['不应该写入'],
          attributes: {'note_attr': 'ignore'},
        ),
      );
      expect(switched.mode, GlossaryTermMode.guidance);
      expect(switched.isGuidance, isTrue);
      expect(switched.variants, isEmpty);
      expect(switched.attributes, isEmpty);

      final fixedOther = await repo.upsert(
        bookId: 'book-w4',
        draft: const GlossaryTermDraft(
          source: 'ThunderClan',
          target: '雷族',
          typeKey: 'organization',
          typeLabel: '组织',
          mode: GlossaryTermMode.fixed,
          scope: GlossaryScope.book,
        ),
      );

      final onlyGuidance = filterAndSortGlossaryTerms(
        [switched, fixedOther],
        const GlossaryViewFilter(mode: GlossaryTermMode.guidance),
      );
      expect(onlyGuidance.map((t) => t.id), [switched.id]);
    });

    test('CSV and XLSX codecs round-trip GlossaryTermMode.guidance', () {
      expect(glossaryFixedHeaders, contains('mode'));
      final terms = [
        _makeTerm(id: '1', source: 'ThunderClan', target: '雷族'),
        _makeTerm(
          id: '2',
          source: 'hissed',
          target: '表示猫警惕地发出嘶声或冷声喝止',
          mode: GlossaryTermMode.guidance,
        ),
      ];

      final csv = encodeGlossaryCsv(terms);
      final csvParsed = parseGlossaryImport(
        csv,
        defaultScope: GlossaryScope.book,
      );
      expect(csvParsed.entries, hasLength(2));
      expect(csvParsed.entries[0].draft.mode, GlossaryTermMode.fixed);
      expect(csvParsed.entries[1].draft.mode, GlossaryTermMode.guidance);

      final xlsxBytes = encodeGlossaryXlsx(terms);
      final xlsxParsed = parseGlossaryXlsx(
        xlsxBytes,
        defaultScope: GlossaryScope.book,
      );
      expect(xlsxParsed.entries, hasLength(2));
      expect(xlsxParsed.entries[0].draft.mode, GlossaryTermMode.fixed);
      expect(xlsxParsed.entries[1].draft.mode, GlossaryTermMode.guidance);
    });

    test('PromptBuilder, TranslationPostprocessor & rich text treat guidance as soft hints only', () {
      final fixedTerm = _makeTerm(id: 'f1', source: 'Frostpaw', target: '霜爪');
      final guidanceTerm = _makeTerm(
        id: 'g1',
        source: 'padded',
        target: '偏向译作轻步走过或悄然踱步',
        mode: GlossaryTermMode.guidance,
        variants: ['走过'],
      );
      const source = 'Frostpaw padded inside.';
      final matches = TermMatcher().match(source, [fixedTerm, guidanceTerm]);

      final built = PromptBuilder().build(
        sourceText: source,
        matches: matches,
      );
      expect(built.user, contains('参考下面的翻译：\nFrostpaw 翻译成 霜爪'));
      expect(
        built.user,
        contains('${PromptBuilder.guidanceHeader}\npadded：偏向译作轻步走过或悄然踱步'),
      );
      expect(built.report.termCount, 1);
      expect(built.report.guidanceCount, 1);

      // Postprocessor does not replace variants or emit missing-term warnings for guidance.
      final post = TranslationPostprocessor().apply(
        translated: '霜爪悄悄溜进了屋子。',
        matchedTerms: [fixedTerm, guidanceTerm],
        variantsByTerm: {
          guidanceTerm.id: ['溜进'],
        },
      );
      expect(post.text, '霜爪悄悄溜进了屋子。');
      expect(post.repairs, isEmpty);
      expect(post.warnings, isEmpty);

      // Translation rich text highlights fixed terms, never guidance terms.
      final richMatches = findTranslationTermMatches(
        translationText: '霜爪偏向译作轻步走过或悄然踱步。',
        sourceText: source,
        activeTerms: [fixedTerm, guidanceTerm],
      );
      expect(richMatches.map((m) => m.term.id), ['f1']);
    });

    testWidgets('showGlossaryTermEditorDialog switches to single-field 译法建议 UI and saves guidance mode', (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = GlossaryRepository(db, NoteRepository(db));
      GlossaryTermEditorResult? dialogResult;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    dialogResult = await showGlossaryTermEditorDialog(
                      context,
                      initialSource: 'padded',
                      bookId: 'b-dialog',
                      repository: repo,
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('目标译名'), findsOneWidget);
      expect(find.text('类型'), findsOneWidget);

      await tester.tap(find.text('译法建议').first);
      await tester.pumpAndSettle();

      expect(find.text('目标译名'), findsNothing);
      expect(find.text('类型'), findsNothing);
      expect(find.text('备注（可选）'), findsNothing);

      final guidanceField = find.widgetWithText(TextField, '译法建议');
      expect(guidanceField, findsOneWidget);
      await tester.enterText(guidanceField, '可按语境译为轻步走过或踱步');

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(dialogResult?.draft, isNotNull);
      expect(dialogResult!.draft!.mode, GlossaryTermMode.guidance);
      expect(dialogResult!.draft!.source, 'padded');
      expect(dialogResult!.draft!.target, '可按语境译为轻步走过或踱步');
      expect(dialogResult!.draft!.variants, isEmpty);
    });
  });

  group('Wave 4: Calibrated PromptBudget & priority pruning', () {
    test('PromptBuilder caps preferences and prunes worldbook/context/prefs/guidance before source & fixed terms under tight contextSize', () {
      final fixedTerms = [
        _makeTerm(id: 'f1', source: 'Frostpaw', target: '霜爪', priority: 10),
        _makeTerm(id: 'f2', source: 'ThunderClan', target: '雷族', priority: 9),
      ];
      final guidanceTerms = [
        for (var i = 0; i < 8; i++)
          _makeTerm(
            id: 'g$i',
            source: 'word$i',
            target: '建议释义$i：根据上下文氛围自然表达',
            mode: GlossaryTermMode.guidance,
          ),
      ];
      final source =
          'Frostpaw of ThunderClan watched ${List.generate(8, (i) => 'word$i').join(' ')} carefully.';
      final matches = TermMatcher().match(
        source,
        [...fixedTerms, ...guidanceTerms],
      );

      final tight = PromptBuilder().build(
        sourceText: source,
        matches: matches,
        worldbookText: '背景设定条目：' * 80,
        worldbookMaxChars: 900,
        contextEntries: [
          ContextSentenceEntry(
            source: 'Previous sentence one about snow and frost.',
            target: '上一句关于冰雪的描写。' * 5,
          ),
          ContextSentenceEntry(
            source: 'Previous sentence two about patrol.',
            target: '第二句关于巡逻的描写。' * 5,
          ),
        ],
        contextMaxChars: 400,
        preferences: [
          for (var i = 0; i < 8; i++) '翻译偏好指令$i：保持叙事简洁流畅不拖沓。',
        ],
        contextSize: 1024,
      );

      final budgetLimit = PromptBudget.maxPromptTokensFor(1024, source);
      expect(tight.report.estimatedTokens, lessThanOrEqualTo(budgetLimit));
      expect(tight.report.truncated, isTrue);
      expect(tight.report.trimmedSections, contains('worldbook'));
      // Source and top fixed terms survive pruning.
      expect(tight.user, contains(source));
      expect(tight.user, contains('Frostpaw 翻译成 霜爪'));
      expect(tight.user, contains('ThunderClan 翻译成 雷族'));

      // Under ctx=4096, same realistic payload keeps worldbook, context, and <=6 prefs/guidance intact.
      final generous = PromptBuilder().build(
        sourceText: source,
        matches: matches,
        worldbookText: '背景设定条目：' * 80,
        worldbookMaxChars: 900,
        contextEntries: [
          const ContextSentenceEntry(
            source: 'Previous sentence one.',
            target: '前一句译文。',
          ),
        ],
        preferences: [
          for (var i = 0; i < 8; i++) '翻译偏好指令$i：保持简洁。',
        ],
        contextSize: 4096,
      );
      expect(generous.report.worldbookChars, greaterThan(0));
      expect(generous.report.contextChars, greaterThan(0));
      expect(generous.report.guidanceCount, PromptBudget.maxGuidanceTerms);
      expect(generous.report.trimmedSections, contains('preferences'));
      expect(generous.report.trimmedSections, contains('guidance'));
      expect(generous.report.trimmedSections, isNot(contains('worldbook')));
    });
  });
}
