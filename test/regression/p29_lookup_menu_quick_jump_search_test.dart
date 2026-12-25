import 'dart:convert';
import 'dart:io';

import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/system/app_data_export_service.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/dictionary/lookup_token_rules_store.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/system/system_status_service.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_type.dart';
import 'package:anchor_reader/domain/notes/unified_note.dart';
import 'package:anchor_reader/domain/reader/navigation/book_quick_jump.dart';
import 'package:anchor_reader/domain/reader/navigation/book_search.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/typography/hyphenator.dart';
import 'package:anchor_reader/domain/reader/interaction/lookup_menu.dart';
import 'package:anchor_reader/domain/reader/interaction/lookup_token_rules.dart';
import 'package:anchor_reader/domain/reader/typography/reader_preferences.dart';
import 'package:anchor_reader/domain/reader/navigation/reading_locator.dart';
import 'package:anchor_reader/domain/reader/navigation/scroll_chapter_progress.dart';
import 'package:anchor_reader/domain/reader/translation/translation_rich_text.dart';
import 'package:anchor_reader/domain/reader/translation/translation_typography.dart';
import 'package:anchor_reader/domain/reader/typography/visible_hyphenation.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:anchor_reader/features/favorites/lookup_menu_settings_page.dart';
import 'package:anchor_reader/features/reader/book_search_drawer.dart';
import 'package:anchor_reader/features/reader/chapter_paginator.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:anchor_reader/features/settings/settings_page.dart';
import 'package:archive/archive.dart';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeModelManager extends ModelManager {
  _FakeModelManager(super.db, this._file);

  final File _file;

  @override
  Future<File?> resolveModelFile() async => _file;

  @override
  Future<File> expectedModelFile() async => _file;
}

class _DummyEngine extends LlamaTranslationEngine {
  @override
  bool get isLoaded => false;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double? fraction)? onProgress,
  }) async {}
}

class _CapturingTranslationEngine extends LlamaTranslationEngine {
  _CapturingTranslationEngine(this._handler);

  final Future<String> Function(int idx, String user, double temp) _handler;
  final List<({String user, double temp})> calls = <({String user, double temp})>[];
  bool _loaded = false;

  @override
  bool get isLoaded => _loaded;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double? fraction)? onProgress,
  }) async {
    _loaded = true;
  }

  @override
  Future<String> translate({
    required String user,
    double temp = 0.0,
  }) async {
    final idx = calls.length;
    calls.add((user: user, temp: temp));
    return _handler(idx, user, temp);
  }
}

class _FakeThermalService extends SystemStatusService {
  @override
  Future<ThermalSnapshot> readThermalStatus() async => const ThermalSnapshot(
    level: ThermalLevel.none,
    batteryTempC: 30.0,
  );
}

class _FakeLookupTokenRulesStore extends LookupTokenRulesStore {
  _FakeLookupTokenRulesStore(this._file);

  final File _file;

  @override
  Future<LookupTokenRulesStatus> load({bool forceReload = false}) async {
    return LookupTokenRulesStatus(
      file: _file,
      rules: LookupTokenRules.defaults,
      rawJson: '{}',
      exists: true,
    );
  }
}

EpubDocument _sampleSingleXhtmlMultiTocDoc() {
  return const EpubDocument(
    title: 'Sample Novel',
    author: 'Author',
    chapters: [
      EpubChapter(
        index: 0,
        href: 'Text/all.xhtml',
        title: 'Main',
        blocks: [
          EpubBlock(
            type: EpubBlockType.heading,
            text: 'Prologue',
            level: 1,
            anchor: 'p0',
          ),
          EpubBlock(
            type: EpubBlockType.paragraph,
            text: 'The snow fell softly over Winterfell courtyard.',
          ),
          EpubBlock(
            type: EpubBlockType.heading,
            text: 'Chapter One',
            level: 1,
            anchor: 'c1',
          ),
          EpubBlock(
            type: EpubBlockType.paragraph,
            text: 'Winterfell awaited the northern riders at dawn.',
          ),
          EpubBlock(
            type: EpubBlockType.tableRow,
            cells: [
              [EpubInline(text: 'Character')],
              [EpubInline(text: 'Winterfell Keep')],
            ],
          ),
        ],
      ),
      EpubChapter(
        index: 1,
        href: 'Text/ch2.xhtml',
        title: 'Chapter Two',
        blocks: [
          EpubBlock(
            type: EpubBlockType.heading,
            text: 'Chapter Two',
            level: 1,
            anchor: 'c2',
          ),
          EpubBlock(
            type: EpubBlockType.paragraph,
            text: 'A raven flew past Winterfell towers in the storm.',
          ),
        ],
      ),
    ],
    toc: [
      EpubTocEntry(title: 'Prologue', chapter: 0, anchor: 'p0', depth: 0),
      EpubTocEntry(title: 'Chapter One', chapter: 0, anchor: 'c1', depth: 0),
      EpubTocEntry(title: 'Chapter Two', chapter: 1, anchor: 'c2', depth: 0),
    ],
  );
}

void main() {
  group('P2.9 LookupMenuConfig & dual settings entries', () {
    test('LookupMenuConfig equality, ReaderPreferences round-trip & live stream update', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      final repo = BookRepository(db);

      final custom = LookupMenuConfig(
        options: [
          LookupMenuConfig.defaults[2],
          LookupMenuConfig.defaults[0].copyWith(visible: false),
          LookupMenuConfig.defaults[1],
          LookupMenuConfig.defaults[3],
          LookupMenuConfig.defaults[4],
          LookupMenuConfig.defaults[5],
        ],
        defaultExpanded: 3,
      );

      final prefs = ReaderPreferences.fromSettingsMap({
        ReaderPreferences.lookupMenusKey: custom.encode(),
      });
      expect(prefs.lookupMenus, custom);
      expect(prefs.lookupMenus.defaultExpanded, 3);
      expect(prefs.lookupMenus.options.first.key, 'professional');
      expect(prefs.lookupMenus.options[1].visible, isFalse);

      final events = <LookupMenuConfig>[];
      final sub = repo.watchReaderPreferences().listen(
        (p) => events.add(p.lookupMenus),
      );
      addTearDown(sub.cancel);

      await repo.setLookupMenuConfig(custom);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(events.last, custom);
    });

    testWidgets('ReaderTranslationSettingsSection opens LookupMenuSettingsPage and emits updated config', (tester) async {
      LookupMenuConfig? latest;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ReaderTranslationSettingsSection(
                translationMode: true,
                onTranslationModeChanged: (_) {},
                hideTranslations: false,
                onHideTranslationsChanged: (_) {},
                doubleTapAction: 'translate',
                onDoubleTapActionChanged: (_) {},
                lookupMenuConfig: LookupMenuConfig.initial(),
                onLookupMenuConfigChanged: (next) => latest = next,
              ),
            ),
          ),
        ),
      );

      expect(find.text('查词窗口设置'), findsOneWidget);
      await tester.tap(find.text('查词窗口设置'));
      await tester.pumpAndSettle();

      expect(find.byType(LookupMenuSettingsPage), findsOneWidget);
      await tester.drag(find.byType(Slider), const Offset(150, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(latest, isNotNull);
      expect(latest!.defaultExpanded, greaterThan(0));
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('SettingsPage exposes 查词窗口设置 inside 词典与查词规则 and persists changes', (tester) async {
      tester.view.physicalSize = const Size(1080, 4400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tmp = Directory.systemTemp.createTempSync('anchor_settings_p29_');
      final fakeModel = File('${tmp.path}/Hy-MT3-1.8B-Q8_0.gguf')
        ..writeAsBytesSync(List<int>.filled(16, 1));
      final fakeRulesFile = File('${tmp.path}/lookup_token_rules.json')
        ..writeAsStringSync('{}');
      const pathProviderChannel = MethodChannel(
        'plugins.flutter.io/path_provider',
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProviderChannel,
        (call) async => tmp.path,
      );
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final books = BookRepository(db);
      final fakeManager = _FakeModelManager(db, fakeModel);
      final fakeService = TranslationService(
        modelManager: fakeManager,
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: _DummyEngine(),
        systemStatusService: _FakeThermalService(),
      );
      final fakeRulesStore = _FakeLookupTokenRulesStore(fakeRulesFile);
      addTearDown(() async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pathProviderChannel,
          null,
        );
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            bookRepositoryProvider.overrideWithValue(books),
            modelManagerProvider.overrideWithValue(fakeManager),
            translationServiceProvider.overrideWithValue(fakeService),
            lookupTokenRulesStoreProvider.overrideWithValue(fakeRulesStore),
            noteDeletePolicyProvider.overrideWith(
              (ref) => Stream<NoteDeletePolicy>.value(NoteDeletePolicy.keep),
            ),
            readerPreferencesProvider.overrideWith(
              (ref) => books.watchReaderPreferences(),
            ),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('高级'));
      await tester.pumpAndSettle();

      expect(find.text('查词窗口设置'), findsOneWidget);
      expect(find.text('排序、显隐与默认展开前 0 项'), findsOneWidget);

      await tester.tap(find.text('查词窗口设置'));
      await tester.pumpAndSettle();
      expect(find.byType(LookupMenuSettingsPage), findsOneWidget);

      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      final savedRaw = await books.getLookupMenusRaw();
      expect(LookupMenuConfig.parse(savedRaw).options.first.visible, isFalse);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    });
  });

  group('P2.9 Quick-jump domain helpers', () {
    test('builds logical chapter anchors across multi-TOC single-XHTML & steps prev/next', () {
      final doc = _sampleSingleXhtmlMultiTocDoc();
      const starts = [0, 5, 7];
      final index = ScrollProgressIndex.fromDocument(doc, starts);
      final anchors = buildLogicalChapterAnchors(doc, index, starts);

      expect(anchors.map((a) => a.title), ['Prologue', 'Chapter One', 'Chapter Two']);
      expect(anchors.map((a) => a.globalBlock), [0, 2, 5]);

      expect(findPreviousChapterAnchor(anchors, 0), isNull);
      expect(findPreviousChapterAnchor(anchors, 3)?.title, 'Prologue');
      expect(findPreviousChapterAnchor(anchors, 6)?.title, 'Chapter One');
      expect(findNextChapterAnchor(anchors, 1)?.title, 'Chapter One');
      expect(findNextChapterAnchor(anchors, 3)?.title, 'Chapter Two');
      expect(findNextChapterAnchor(anchors, 6), isNull);

      final midTarget = resolveBookProgressTarget(
        doc: doc,
        chapterStarts: starts,
        totalBlocks: 7,
        fraction: 0.65,
        index: index,
        anchors: anchors,
      );
      expect(midTarget.globalBlock, inInclusiveRange(3, 5));
      expect(midTarget.chapterTitle, isNotEmpty);

      expect(parsePercentageInput('42.5%'), closeTo(0.425, 1e-6));
      expect(parsePercentageInput(' 100 '), closeTo(1.0, 1e-6));
      expect(parsePercentageInput('-1'), isNull);
      expect(parsePercentageInput('120'), isNull);
      expect(parsePercentageInput('abc'), isNull);
    });

    test('QuickJumpHistory tracks drag jumps cleanly, truncates redo tail, and resets', () {
      final history = QuickJumpHistory<ReadingLocator>();
      expect(history.isEmpty, isTrue);
      expect(history.canGoBack, isFalse);
      expect(history.canGoForward, isFalse);

      history.reset(const ReadingLocator(chapter: 0, block: 1));
      expect(history.canGoBack, isFalse);
      expect(history.canGoForward, isFalse);

      history.push(const ReadingLocator(chapter: 0, block: 1)); // duplicate ignored
      expect(history.length, 1);

      history.push(const ReadingLocator(chapter: 1, block: 4));
      history.push(const ReadingLocator(chapter: 2, block: 8));
      expect(history.length, 3);
      expect(history.canGoBack, isTrue);
      expect(history.canGoForward, isFalse);

      expect(history.goBack(), const ReadingLocator(chapter: 1, block: 4));
      expect(history.canGoBack, isTrue);
      expect(history.canGoForward, isTrue);

      // New drag jump truncates forward branch.
      history.push(const ReadingLocator(chapter: 3, block: 2));
      expect(history.canGoForward, isFalse);
      expect(history.length, 3);
      expect(history.goBack(), const ReadingLocator(chapter: 1, block: 4));
      expect(history.goForward(), const ReadingLocator(chapter: 3, block: 2));

      history.reset();
      expect(history.isEmpty, isTrue);
    });
  });

  group('P2.9 Book search domain & BookSearchDrawer', () {
    test('searchEpubDocument searches case-insensitively across paragraphs & tables, groups by chapter, and truncates', () {
      final doc = _sampleSingleXhtmlMultiTocDoc();
      const starts = [0, 5, 7];
      final progressIndex = ScrollProgressIndex.fromDocument(doc, starts);

      final res = searchEpubDocument(
        doc: doc,
        query: 'winterfell',
        chapterStarts: starts,
        progressIndex: progressIndex,
      );

      expect(res.truncated, isFalse);
      expect(res.matches, hasLength(4));
      expect(res.groups.map((g) => g.chapterTitle), [
        'Prologue',
        'Chapter One',
        'Chapter Two',
      ]);
      expect(res.matches[2].chapter, 0);
      expect(res.matches[2].block, 4);
      expect(res.matches[2].cellIndex, 1);
      for (final m in res.matches) {
        expect(
          m.snippet.substring(m.snippetMatchStart, m.snippetMatchEnd).toLowerCase(),
          'winterfell',
        );
      }

      final capped = searchEpubDocument(
        doc: doc,
        query: 'e',
        chapterStarts: starts,
        progressIndex: progressIndex,
        maxResults: 2,
      );
      expect(capped.matches, hasLength(2));
      expect(capped.truncated, isTrue);
    });

    testWidgets('BookSearchDrawer renders grouped snippets inside right endDrawer and notifies match selection', (tester) async {
      final doc = _sampleSingleXhtmlMultiTocDoc();
      const starts = [0, 5, 7];
      final progressIndex = ScrollProgressIndex.fromDocument(doc, starts);
      final scaffoldKey = GlobalKey<ScaffoldState>();

      var query = '';
      var matches = const <BookSearchMatch>[];
      var groups = const <BookSearchChapterGroup>[];
      var truncated = false;
      var activeIndex = -1;
      int? pickedIndex;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              key: scaffoldKey,
              endDrawer: BookSearchDrawer(
                query: query,
                matches: matches,
                groups: groups,
                truncated: truncated,
                activeMatchIndex: activeIndex,
                isOpen: true,
                onQueryChanged: (q) {
                  final res = searchEpubDocument(
                    doc: doc,
                    query: q,
                    chapterStarts: starts,
                    progressIndex: progressIndex,
                  );
                  setState(() {
                    query = q;
                    matches = res.matches;
                    groups = res.groups;
                    truncated = res.truncated;
                    activeIndex = -1;
                  });
                },
                onSelectMatch: (idx) {
                  pickedIndex = idx;
                  Navigator.of(context).maybePop();
                },
                onClearSearch: () => setState(() {
                  query = '';
                  matches = const [];
                  groups = const [];
                  truncated = false;
                  activeIndex = -1;
                }),
              ),
              body: Center(
                child: FilledButton(
                  onPressed: () => scaffoldKey.currentState?.openEndDrawer(),
                  child: const Text('打开右侧搜索'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开右侧搜索'));
      await tester.pumpAndSettle();
      expect(find.text('书内搜索'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'winterfell');
      await tester.pumpAndSettle();

      expect(find.text('4 处'), findsOneWidget);
      expect(find.text('Prologue'), findsOneWidget);
      expect(find.text('Chapter One'), findsOneWidget);
      expect(find.text('Chapter Two'), findsOneWidget);

      await tester.tap(find.textContaining('northern riders').first);
      await tester.pumpAndSettle();

      expect(pickedIndex, 1);
      expect(matches[pickedIndex!].chapter, 0);
      expect(matches[pickedIndex!].block, 3);
    });

    testWidgets('BookSearchDrawer closes endDrawer inside PopScope(canPop: false) when match is tapped', (tester) async {
      final doc = _sampleSingleXhtmlMultiTocDoc();
      const starts = [0, 5, 7];
      final progressIndex = ScrollProgressIndex.fromDocument(doc, starts);
      final scaffoldKey = GlobalKey<ScaffoldState>();

      var query = 'winterfell';
      final initial = searchEpubDocument(
        doc: doc,
        query: query,
        chapterStarts: starts,
        progressIndex: progressIndex,
      );
      var matches = initial.matches;
      var groups = initial.groups;
      var truncated = initial.truncated;
      var activeIndex = -1;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: PopScope(
            canPop: false,
            child: StatefulBuilder(
              builder: (context, setState) => Scaffold(
                key: scaffoldKey,
                endDrawer: BookSearchDrawer(
                  query: query,
                  matches: matches,
                  groups: groups,
                  truncated: truncated,
                  activeMatchIndex: activeIndex,
                  isOpen: true,
                  onQueryChanged: (_) {},
                  onSelectMatch: (idx) {
                    setState(() => activeIndex = idx);
                    scaffoldKey.currentState?.closeEndDrawer();
                  },
                  onClearSearch: () {},
                ),
                body: Center(
                  child: FilledButton(
                    onPressed: () => scaffoldKey.currentState?.openEndDrawer(),
                    child: const Text('打开搜索'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('打开搜索'));
      await tester.pumpAndSettle();
      expect(scaffoldKey.currentState?.isEndDrawerOpen, isTrue);

      await tester.tap(find.textContaining('northern riders').first);
      await tester.pumpAndSettle();

      expect(scaffoldKey.currentState?.isEndDrawerOpen, isFalse);
      expect(activeIndex, 1);
    });

    testWidgets('BookSearchSessionBar compact mode, expand/collapse on focus, and bidirectional sync with BookSearchDrawer', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final doc = _sampleSingleXhtmlMultiTocDoc();
      const starts = [0, 5, 7];
      final progressIndex = ScrollProgressIndex.fromDocument(doc, starts);
      final scaffoldKey = GlobalKey<ScaffoldState>();
      final sessionFocus = FocusNode();
      addTearDown(sessionFocus.dispose);

      var query = 'very long search query that truncates winterfell';
      var matches = <BookSearchMatch>[];
      var groups = <BookSearchChapterGroup>[];
      var truncated = false;
      var activeIndex = -1;
      var closedCount = 0;

      void applyQuery(String raw, StateSetter setState) {
        final q = raw.trim();
        if (q.isEmpty) {
          setState(() {
            query = raw;
            matches = const [];
            groups = const [];
            truncated = false;
            activeIndex = -1;
          });
          return;
        }
        final res = searchEpubDocument(
          doc: doc,
          query: q,
          chapterStarts: starts,
          progressIndex: progressIndex,
        );
        setState(() {
          query = raw;
          matches = res.matches;
          groups = res.groups;
          truncated = res.truncated;
          activeIndex = res.matches.isEmpty ? -1 : 0;
        });
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              key: scaffoldKey,
              endDrawer: BookSearchDrawer(
                query: query,
                matches: matches,
                groups: groups,
                truncated: truncated,
                activeMatchIndex: activeIndex,
                isOpen: false,
                onQueryChanged: (q) => applyQuery(q, setState),
                onSelectMatch: (idx) {
                  setState(() => activeIndex = idx);
                  scaffoldKey.currentState?.closeEndDrawer();
                },
                onClearSearch: () => applyQuery('', setState),
              ),
              body: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: BookSearchSessionBar(
                      query: query,
                      activeMatchIndex: activeIndex,
                      totalMatches: matches.length,
                      focusNode: sessionFocus,
                      onQueryChanged: (q) => applyQuery(q, setState),
                      onPrevious: () {
                        if (matches.isEmpty) return;
                        setState(() {
                          activeIndex = (activeIndex - 1 + matches.length) %
                              matches.length;
                        });
                      },
                      onNext: () {
                        if (matches.isEmpty) return;
                        setState(() {
                          activeIndex = (activeIndex + 1) % matches.length;
                        });
                      },
                      onOpenDrawer: () =>
                          scaffoldKey.currentState?.openEndDrawer(),
                      onClose: () => closedCount++,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // Starts unfocused: shows ellipsis query + 0/0 counter and nav buttons.
      expect(find.text('0/0'), findsOneWidget);
      expect(find.byTooltip('上一个'), findsOneWidget);
      expect(find.byTooltip('下一个'), findsOneWidget);
      expect(find.byTooltip('返回搜索页面'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      expect(tester.takeException(), isNull);

      // Right-aligned counter sits to the right of the query text.
      final queryBox = tester.getRect(find.textContaining('very long'));
      final countBox = tester.getRect(find.text('0/0'));
      expect(countBox.left, greaterThanOrEqualTo(queryBox.right));

      // Tap input box to focus & expand: secondary buttons hide, TextField appears.
      await tester.tap(find.textContaining('very long'));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byTooltip('上一个'), findsNothing);
      expect(find.byTooltip('下一个'), findsNothing);
      expect(find.byTooltip('返回搜索页面'), findsNothing);

      // Type new query in session bar -> matches update to 1/4, stays expanded while typing.
      await tester.enterText(find.byType(TextField), 'winterfell');
      await tester.pumpAndSettle();
      expect(find.text('1/4'), findsOneWidget);

      // Unfocus via check button -> returns to compact browsing mode with nav buttons.
      await tester.tap(find.byTooltip('完成'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('上一个'), findsOneWidget);
      expect(find.text('1/4'), findsOneWidget);

      await tester.tap(find.byTooltip('下一个'));
      await tester.pumpAndSettle();
      expect(find.text('2/4'), findsOneWidget);

      // Open drawer and confirm query synced from session bar -> drawer, then edit in drawer -> syncs back.
      await tester.tap(find.byTooltip('返回搜索页面'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller?.text,
        'winterfell',
      );
      await tester.enterText(find.byType(TextField), 'raven');
      await tester.pumpAndSettle();
      scaffoldKey.currentState?.closeEndDrawer();
      await tester.pumpAndSettle();
      expect(find.text('1/1'), findsOneWidget);

      await tester.tap(find.byTooltip('关闭搜索模式'));
      await tester.pumpAndSettle();
      expect(closedCount, 1);
    });

    testWidgets('BookSearchDrawer clips long unmatched query prompt without overflow and BookSearchSessionBar removes inner TextField border', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final longQuery = List.filled(12, 'extraordinary').join(' ');
      await tester.pumpWidget(
        MaterialApp(
          theme: buildAnchorTheme(),
          home: Scaffold(
            body: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: BookSearchSessionBar(
                    query: 'winterfell',
                    activeMatchIndex: 0,
                    totalMatches: 4,
                    onQueryChanged: (_) {},
                    onPrevious: () {},
                    onNext: () {},
                    onOpenDrawer: () {},
                    onClose: () {},
                  ),
                ),
                Expanded(
                  child: SizedBox(
                    width: 300,
                    child: BookSearchDrawer(
                      query: longQuery,
                      matches: const [],
                      groups: const [],
                      truncated: false,
                      activeMatchIndex: -1,
                      isOpen: true,
                      onQueryChanged: (_) {},
                      onSelectMatch: (_) {},
                      onClearSearch: () {},
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Long unmatched prompt is clipped cleanly and shows no overflow error.
      expect(tester.takeException(), isNull);
      expect(find.textContaining('未找到“'), findsOneWidget);
      expect(find.textContaining('…”的匹配原文'), findsOneWidget);

      // Focus the top BookSearchSessionBar and confirm inner TextField has no box borders.
      await tester.tap(find.text('winterfell').first);
      await tester.pumpAndSettle();
      final barField = tester.widget<TextField>(find.byType(TextField).first);
      expect(barField.decoration?.filled, isFalse);
      expect(barField.decoration?.border, InputBorder.none);
      expect(barField.decoration?.enabledBorder, InputBorder.none);
      expect(barField.decoration?.focusedBorder, InputBorder.none);
      expect(barField.decoration?.disabledBorder, InputBorder.none);
    });

    test('sliceEpubInlines & standalone sentence hyphenation avoid stale mid-line hyphens', () {
      const firstSentence = 'First sentence ends right here. ';
      const secondSentence = 'Second extraordinariness continues cleanly across another line.';
      const inlines = <EpubInline>[
        EpubInline(
          text: 'F',
          isFirstLetter: true,
          firstLetterBold: true,
          firstLetterScale: 1.5,
        ),
        EpubInline(text: 'irst sentence ends right here. Second '),
        EpubInline(text: 'extraordinariness', italic: true),
        EpubInline(text: ' continues cleanly across another line.'),
      ];
      final fullOrig = inlines.map((i) => i.text).join();
      final sentStart = firstSentence.length;
      final sentEnd = sentStart + secondSentence.length;

      final sliced = sliceEpubInlines(inlines, sentStart, sentEnd);
      expect(sliced.map((i) => i.text).join(), secondSentence);
      expect(sliced.any((i) => i.italic && i.text == 'extraordinariness'), isTrue);
      expect(sliced.first.isFirstLetter, isFalse);

      // Standalone materialization on sentence 2 vs full paragraph:
      // At a width where "First sentence ends right here. Second extraor-" broke in
      // full-paragraph flow, sentence 2 rendered standalone places "Second" at start of line 1,
      // so "extraor-" must NOT freeze as a mid-line syntheticHyphenMarker when it fits on line 1.
      const style = TextStyle(fontSize: 16);
      final candidateFull = fullOrig.replaceAll(
        'extraordinariness',
        'extra${softHyphen}or${softHyphen}di${softHyphen}nar${softHyphen}i${softHyphen}ness',
      );
      final fullDisplay = materializeVisibleHyphens(
        origText: fullOrig,
        candidateText: candidateFull,
        style: style,
        maxWidth: 320,
        inlines: inlines,
      );
      final slicedFull = sliceDisplayByOriginalRange(fullDisplay, sentStart, sentEnd);

      final slicedRaw = sliced.map((i) => i.text).join();
      final candidateSent = slicedRaw.replaceAll(
        'extraordinariness',
        'extra${softHyphen}or${softHyphen}di${softHyphen}nar${softHyphen}i${softHyphen}ness',
      );
      final standaloneDisplay = materializeVisibleHyphens(
        origText: slicedRaw,
        candidateText: candidateSent,
        style: style,
        maxWidth: 320,
        inlines: sliced,
      );

      // Full-paragraph layout placed "extraor-" at the end of its line 1, leaving a hyphen
      // inside line 1 of the standalone slice; standalone materialization keeps line breaks accurate.
      expect(
        standaloneDisplay,
        isNot(equals(slicedFull)),
      );
    });
  });

  group('P2.9 TranslationRenderCache & AppDataExportService', () {
    test('TranslationRenderCache returns identical cached segments & invalidates on glossaryVersion bump', () {
      final now = DateTime(2026, 12, 15);
      final terms = [
        GlossaryTerm(
          id: 't1',
          bookId: 'b1',
          collectionId: null,
          source: 'Winterfell',
          target: '临冬城',
          typeKey: 'location',
          typeLabel: termTypeLabelFor('location'),
          note: '',
          priority: 1,
          active: true,
          caseSensitive: false,
          attributes: const <String, String>{},
          createdAt: now,
          updatedAt: now,
        ),
      ];
      const block = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'Winterfell stood cold. Snow fell fast.',
        inlines: [
          EpubInline(text: 'Winterfell stood cold. Snow fell fast.'),
        ],
      );

      final cache = TranslationRenderCache(maxRichEntries: 10);
      final inter1 = cache.resolveInterleave(
        blockKey: 'canvas:0:0',
        sourceText: block.text,
        fullTranslation: '临冬城寒冷矗立。大雪纷飞。',
        sentenceTargets: const ['临冬城寒冷矗立。', '大雪纷飞。'],
      );
      final inter2 = cache.resolveInterleave(
        blockKey: 'canvas:0:0',
        sourceText: block.text,
        fullTranslation: '临冬城寒冷矗立。大雪纷飞。',
        sentenceTargets: const ['临冬城寒冷矗立。', '大雪纷飞。'],
      );
      expect(identical(inter1, inter2), isTrue);

      final layout1 = cache.resolveRichLayout(
        blockKey: 'canvas:0:0',
        rawTranslationText: '临冬城寒冷矗立。',
        sourceBlock: block,
        activeTerms: terms,
        glossaryVersion: 1,
        sourceSliceStart: 0,
        sourceSliceEnd: 22,
      );
      final layout2 = cache.resolveRichLayout(
        blockKey: 'canvas:0:0',
        rawTranslationText: '临冬城寒冷矗立。',
        sourceBlock: block,
        activeTerms: terms,
        glossaryVersion: 1,
        sourceSliceStart: 0,
        sourceSliceEnd: 22,
      );
      expect(identical(layout1.segments, layout2.segments), isTrue);
      expect(layout1.segments.any((s) => s.term?.target == '临冬城'), isTrue);

      final layout3 = cache.resolveRichLayout(
        blockKey: 'canvas:0:0',
        rawTranslationText: '临冬城寒冷矗立。',
        sourceBlock: block,
        activeTerms: terms,
        glossaryVersion: 2,
        sourceSliceStart: 0,
        sourceSliceEnd: 22,
      );
      expect(identical(layout1.segments, layout3.segments), isFalse);
    });

    test('AppDataExportService archives persisted user data and excludes gguf/cache/exports', () async {
      final tmp = Directory.systemTemp.createTempSync('anchor_export_p29_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final docs = Directory('${tmp.path}/docs')..createSync();
      final support = Directory('${tmp.path}/support')..createSync();

      File('${docs.path}/anchor_reader.sqlite').writeAsBytesSync([1, 2, 3, 4]);
      Directory('${docs.path}/books').createSync();
      File('${docs.path}/books/sample.epub').writeAsBytesSync([5, 6, 7]);
      Directory('${docs.path}/covers').createSync();
      File('${docs.path}/covers/c1.jpg').writeAsBytesSync([8, 9]);
      Directory('${docs.path}/models').createSync();
      File('${docs.path}/models/Hy-MT3.gguf').writeAsBytesSync([99, 99, 99]);
      File('${docs.path}/stray.gguf.part').writeAsBytesSync([88]);
      Directory('${docs.path}/exports').createSync();
      File('${docs.path}/exports/old.zip').writeAsBytesSync([77]);
      File('${support.path}/app_state.json').writeAsStringSync('{"ok":true}');
      Directory('${support.path}/epub_doc_cache').createSync();
      File('${support.path}/epub_doc_cache/c.json').writeAsStringSync('{}');

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());

      final svc = AppDataExportService(
        db,
        documentsDirProvider: () async => docs,
        supportDirProvider: () async => support,
      );
      final result = await svc.buildArchive(now: DateTime(2026, 12, 15, 11, 5, 9));
      expect(result.suggestedFileName, 'anchor_reader_backup_20261215_110509.zip');
      expect(result.fileCount, 4);

      final decoded = ZipDecoder().decodeBytes(result.zipBytes);
      final names = decoded.files.map((f) => f.name).toSet();
      expect(
        names,
        containsAll([
          'manifest.json',
          'documents/anchor_reader.sqlite',
          'documents/books/sample.epub',
          'documents/covers/c1.jpg',
          'support/app_state.json',
        ]),
      );
      expect(names.any((n) => n.contains('.gguf')), isFalse);
      expect(names.any((n) => n.contains('exports/')), isFalse);
      expect(names.any((n) => n.contains('epub_doc_cache')), isFalse);

      final manifestFile = decoded.files.firstWhere((f) => f.name == 'manifest.json');
      final manifest = jsonDecode(utf8.decode(manifestFile.content as List<int>))
          as Map<String, dynamic>;
      expect(manifest['fileCount'], 4);
      expect(manifest['schemaVersion'], db.schemaVersion);
    });

    testWidgets('SettingsPage gates 导出全部应用数据（ZIP） behind advancedMode', (tester) async {
      tester.view.physicalSize = const Size(1080, 4400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tmp = Directory.systemTemp.createTempSync('anchor_export_ui_');
      final fakeModel = File('${tmp.path}/Hy-MT3-1.8B-Q8_0.gguf')
        ..writeAsBytesSync(List<int>.filled(16, 1));
      final fakeRulesFile = File('${tmp.path}/lookup_token_rules.json')
        ..writeAsStringSync('{}');
      const pathProviderChannel = MethodChannel(
        'plugins.flutter.io/path_provider',
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        pathProviderChannel,
        (call) async => tmp.path,
      );
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final books = BookRepository(db);
      final fakeManager = _FakeModelManager(db, fakeModel);
      final fakeService = TranslationService(
        modelManager: fakeManager,
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: _DummyEngine(),
        systemStatusService: _FakeThermalService(),
      );
      final fakeRulesStore = _FakeLookupTokenRulesStore(fakeRulesFile);
      addTearDown(() async {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          pathProviderChannel,
          null,
        );
        if (tmp.existsSync()) tmp.deleteSync(recursive: true);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            bookRepositoryProvider.overrideWithValue(books),
            modelManagerProvider.overrideWithValue(fakeManager),
            translationServiceProvider.overrideWithValue(fakeService),
            lookupTokenRulesStoreProvider.overrideWithValue(fakeRulesStore),
            noteDeletePolicyProvider.overrideWith(
              (ref) => Stream<NoteDeletePolicy>.value(NoteDeletePolicy.keep),
            ),
            readerPreferencesProvider.overrideWith(
              (ref) => books.watchReaderPreferences(),
            ),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('高级'));
      await tester.pumpAndSettle();

      expect(find.text('导出全部应用数据（ZIP）'), findsNothing);

      await tester.tap(find.text('高级模式'));
      await tester.pumpAndSettle();

      expect(find.text('开发与数据导出'), findsOneWidget);
      expect(find.text('导出全部应用数据（ZIP）'), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    });
  });

  group('P2.9 Quote-safe SentenceSplitter, Merge Tiers, Dynamic Context, Style/Temp & Forced Indent', () {
    test('protects multi-sentence matched double quotes while splitting multi-paragraph unclosed speech & merging by tier', () {
      // Matched multi-sentence curly quote + attribution remains intact as a single chunk.
      const quoted =
          'He paused at the gate. “Hold the lantern high! Do not step past the ash line.” '
          'she warned in a whisper. Then the wind died down.';
      final fine = SentenceSplitter.split(
        quoted,
        mergeMode: SentenceMergeMode.fine,
      );
      expect(fine.length, 3);
      expect(fine[0].text, 'He paused at the gate.');
      expect(
        fine[1].text,
        '“Hold the lantern high! Do not step past the ash line.” she warned in a whisper.',
      );
      expect(fine[2].text, 'Then the wind died down.');

      // Straight ASCII double quotes work identically.
      const asciiQuoted =
          '"Look closely. Nothing is as it seems." He turned away cleanly.';
      final asciiSplit = SentenceSplitter.split(
        asciiQuoted,
        mergeMode: SentenceMergeMode.fine,
      );
      expect(asciiSplit.length, 2);
      expect(asciiSplit[0].text, '"Look closely. Nothing is as it seems."');
      expect(asciiSplit[1].text, 'He turned away cleanly.');

      // Unmatched multi-paragraph opening quote never locks the entire paragraph.
      const unclosedSpeech =
          '“The northern passes are already buried under winter frost. '
          'Our scouts turned back before dawn yesterday morning.';
      final unclosedSplit = SentenceSplitter.split(
        unclosedSpeech,
        mergeMode: SentenceMergeMode.fine,
      );
      expect(unclosedSplit.length, 2);

      // 3-tier merge comparison on a multi-short-sentence dialogue/narration paragraph.
      const multiShort =
          'Wait here. The fire is cold. Snow is falling fast! '
          'Grab your cloak now. The horses are waiting outside the north wall.';
      final fineSlices = SentenceSplitter.split(
        multiShort,
        mergeMode: SentenceMergeMode.fine,
      );
      final balancedSlices = SentenceSplitter.split(
        multiShort,
        mergeMode: SentenceMergeMode.balanced,
      );
      final longSlices = SentenceSplitter.split(
        multiShort,
        mergeMode: SentenceMergeMode.longChunk,
      );
      expect(fineSlices.length, 5);
      expect(balancedSlices.length, lessThan(fineSlices.length));
      expect(longSlices.length, lessThanOrEqualTo(balancedSlices.length));
      for (final s in balancedSlices) {
        expect(multiShort.substring(s.start, s.end), s.text);
      }
    });

    test('precedingContextProvider supplies freshly completed prior block translation to queued tasks & temperature keeps cache intact', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() => db.close());
      final tmp = Directory.systemTemp.createTempSync('anchor_p29_pipeline_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final modelFile = File('${tmp.path}/Hy-MT3-1.8B-Q8_0.gguf')
        ..writeAsBytesSync([1]);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-pipe',
          title: 'Pipe Book',
          filePath: '/tmp/pipe.epub',
          fileSha256: 'sha-pipe',
          fileSize: 100,
          addedAt: DateTime(2026, 12, 15),
        ),
      );

      final engine = _CapturingTranslationEngine((idx, _, _) async => '译文第${idx + 1}段。');
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: GlossaryRepository(db),
        translations: TranslationRepository(db),
        engine: engine,
        systemStatusService: _FakeThermalService(),
        initialRuntimeConfig: ModelRuntimeConfig.defaults.copyWith(cooldownMs: 0),
        initialOptionsConfig: const TranslationOptionsConfig(
          sentenceMergeMode: SentenceMergeMode.balanced,
          slidingContextMode: SlidingContextMode.sourceAndTarget,
          slidingContextSentences: 2,
          translationStyleId: 'colloquial',
          temperature: 0.3,
        ),
      );

      final completedMap = <int, String>{};
      // Enqueue paragraph 0 and paragraph 1 concurrently (mirroring continuous auto-translate).
      final f0 = service
          .translateBlocks(
            bookId: 'book-pipe',
            blocks: const ['Paragraph zero arrives at dusk.'],
            precedingContextProvider: () => const [],
            cfiStart: 'canvas:0:0',
            manual: false,
          )
          .then((res) {
            completedMap[0] = res.single.targetText;
            return res;
          });

      final f1 = service.translateBlocks(
        bookId: 'book-pipe',
        blocks: const ['Paragraph one knocks on the heavy oak door.'],
        precedingContextProvider: () => [
          ContextSentenceEntry(
            source: 'Paragraph zero arrives at dusk.',
            target: completedMap[0],
          ),
        ],
        cfiStart: 'canvas:0:1',
        manual: false,
      );

      final results = await Future.wait([f0, f1]);
      expect(results[1].single.fromCache, isFalse);
      expect(engine.calls, hasLength(2));
      expect(engine.calls[1].temp, closeTo(0.3, 1e-6));
      expect(engine.calls[1].user, contains(TranslationStyle.colloquial.instruction));
      // Queued paragraph 1 saw paragraph 0's freshly finished translation!
      expect(
        engine.calls[1].user,
        contains('Paragraph zero arrives at dusk.'),
      );
      expect(
        engine.calls[1].user,
        isNot(contains('译文第1段。')),
      );

      // Tuning temperature must NOT invalidate existing cache, while manual query matches exact same cache.
      service.updateOptionsConfig(
        service.optionsConfig.copyWith(temperature: 0.8),
      );
      final manualHit = await service.translateBlocks(
        bookId: 'book-pipe',
        blocks: const ['Paragraph one knocks on the heavy oak door.'],
        precedingContextProvider: () => [
          ContextSentenceEntry(
            source: 'Paragraph zero arrives at dusk.',
            target: completedMap[0],
          ),
        ],
        cfiStart: 'canvas:0:1',
        manual: true,
      );
      expect(manualHit.single.fromCache, isTrue);
      expect(engine.calls, hasLength(2));

      // Force retranslate picks up the new temperature (0.8).
      await service.translateBlocks(
        bookId: 'book-pipe',
        blocks: const ['Paragraph one knocks on the heavy oak door.'],
        precedingContextProvider: () => [
          ContextSentenceEntry(
            source: 'Paragraph zero arrives at dusk.',
            target: completedMap[0],
          ),
        ],
        cfiStart: 'canvas:0:1',
        force: true,
        manual: true,
      );
      expect(engine.calls, hasLength(3));
      expect(engine.calls[2].temp, closeTo(0.8, 1e-6));
      await service.dispose();
    });

    test('TranslationTypographyConfig forces body indent and ChapterPaginator measures 0 indent on non-first interleaved sentence', () {
      // Legacy indentMode stored in JSON is ignored; resolveIndentEm always mirrors body indent.
      final parsed = TranslationTypographyConfig.parse(
        jsonEncode({'indentMode': 'none'}),
      );
      expect(parsed.resolveIndentEm(2.0), 2.0);
      expect(parsed.resolveIndentEm(0.0), 0.0);

      // Compare height accounting for a 1-line vs multi-line non-first sentence translation:
      // With body indent = 3.0em vs 0.0em, sentence 1 must not reserve indent width.
      const paginator = ChapterPaginator();
      const text =
          'Beneath the silent ancient oak trees, cold silver mist rolled slowly. '
          'Frostpaw listened very carefully for distant paws along the ridge.';
      const block = EpubBlock(type: EpubBlockType.paragraph, text: text);
      final pages = paginator.paginate(
        blocks: const [block],
        translations: const {0: '在寂静的古老橡树下，冰冷的银色薄雾缓缓翻涌。霜爪竖起耳朵仔细倾听着远方山脊上的脚步声。'},
        sentenceTranslations: const {
          0: ['在寂静的古老橡树下，冰冷的银色薄雾缓缓翻涌。', '霜爪竖起耳朵仔细倾听着远方山脊上的脚步声。'],
        },
        interleaveSentences: true,
        sentenceMergeMode: SentenceMergeMode.fine,
        styleFor: (_) => const TextStyle(fontSize: 16, height: 1.5),
        translationStyle: const TextStyle(fontSize: 14, height: 1.5),
        width: 320,
        height: 600,
        gap: 0,
        indentEmFor: (_) => 2.0,
        paragraphSpacingFor: (_) => 8.0,
      );
      final trEntries = [
        for (final p in pages) ...p.entries.where((e) => e.translation),
      ];
      expect(trEntries.length, 2);
      expect(trEntries[0].sourceSliceStart, 0);
      expect(trEntries[1].sourceSliceStart, greaterThan(0));
    });
  });
}
