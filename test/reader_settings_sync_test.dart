import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/domain/reader/reader_display_config.dart';
import 'package:anchor_reader/domain/reader/reader_preferences.dart';
import 'package:anchor_reader/domain/reader/typography_settings.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
    'segmented bar shows 阅读/布局/翻译 with icons and section splits',
    (tester) async {
      var selected = 0;
      var verticalScroll = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => Column(
                children: [
                  ReaderSettingsSegmentedBar(
                    selected: selected,
                    onChanged: (next) => setState(() => selected = next),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      child: selected == 0
                          ? ReaderReadingSettingsSection(
                              themeId: 'paper',
                              onThemeChanged: (_) {},
                              typography: TypographySettings.defaults,
                              onTypographyChanged: (_) {},
                              fontSize: 18,
                              onFontSizeChanged: (_) {},
                              brightness: -1,
                              onBrightnessChanged: (_) {},
                              statusBarMode: StatusBarMode.native,
                              onStatusBarModeChanged: (_) {},
                              topInfoPlacement: TopInfoPlacement.pageTop,
                              onTopInfoPlacementChanged: (_) {},
                              bottomInfoLayout: BottomInfoLayout.centered,
                              onBottomInfoLayoutChanged: (_) {},
                              scrollInfoMode: ScrollInfoMode.hidden,
                              onScrollInfoModeChanged: (_) {},
                              verticalScroll: verticalScroll,
                              onVerticalScrollChanged: (next) =>
                                  setState(() => verticalScroll = next),
                              volumePaging: true,
                              onVolumePagingChanged: (_) {},
                              edgePaging: true,
                              onEdgePagingChanged: (_) {},
                              edgeLeftNext: false,
                              onEdgeLeftNextChanged: (_) {},
                              toolbarHideSeconds: 3,
                              onToolbarHideSecondsChanged: (_) {},
                            )
                          : ReaderTranslationSettingsSection(
                              translationMode: false,
                              onTranslationModeChanged: (_) {},
                              hideTranslations: false,
                              onHideTranslationsChanged: (_) {},
                              doubleTapAction: 'translate',
                              onDoubleTapActionChanged: (_) {},
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('阅读'), findsOneWidget);
      expect(find.text('布局'), findsOneWidget);
      expect(find.text('翻译'), findsOneWidget);
      expect(find.text('阅读设置'), findsNothing);
      expect(find.text('布局设置'), findsNothing);
      expect(find.text('翻译设置'), findsNothing);
      expect(find.byIcon(Icons.menu_book_outlined), findsOneWidget);
      expect(find.byIcon(Icons.format_align_left_rounded), findsOneWidget);
      expect(find.byIcon(Icons.translate_rounded), findsOneWidget);

      // 阅读 contains 显示 & 操作 sections, compact 字体 dropdown, 左右翻页, 书名与章节, 阅读进度信息, and excludes 翻译模式.
      expect(find.text('显示'), findsOneWidget);
      expect(find.text('操作'), findsOneWidget);
      expect(find.text('快捷查词'), findsOneWidget);
      expect(find.text('左右翻页'), findsOneWidget);
      expect(find.text('上下滚动'), findsNothing);
      expect(find.text('书名与章节'), findsOneWidget);
      expect(find.text('阅读进度信息'), findsOneWidget);
      expect(find.text('底部居中'), findsOneWidget);
      expect(find.text('底部两侧'), findsOneWidget);
      expect(find.text('按·居中'), findsNothing);
      expect(find.text('字体'), findsOneWidget);
      final fontDropdown = tester.widget<DropdownButton<ReaderFontFamily>>(
        find.byType(DropdownButton<ReaderFontFamily>),
      );
      expect(fontDropdown.isExpanded, isFalse);
      expect(find.text('翻译模式'), findsNothing);

      // Toggling 左右翻页 OFF hides 书名与章节 and switches 阅读进度信息 to scroll options.
      await tester.ensureVisible(find.text('左右翻页'));
      await tester.tap(find.text('左右翻页'));
      await tester.pumpAndSettle();
      expect(find.text('书名与章节'), findsNothing);
      expect(find.text('右下小窗'), findsOneWidget);
      expect(find.text('左下小窗'), findsOneWidget);
      expect(find.text('状态栏'), findsOneWidget);

      // Switch to 翻译 tab: 翻译模式, 同时排队翻译数, 隐藏译文, 双击翻译段落 all live here.
      await tester.tap(find.text('翻译'));
      await tester.pumpAndSettle();
      expect(find.text('翻译模式'), findsOneWidget);
      expect(find.text('同时排队翻译数：4 段'), findsOneWidget);
      expect(find.text('隐藏译文'), findsOneWidget);
      expect(find.text('双击翻译段落'), findsOneWidget);
    },
  );

  test('BookRepository.watchReaderPreferences stays synced across all reader & translation settings', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = BookRepository(db);
    addTearDown(db.close);

    final emissions = <ReaderPreferences>[];
    final sub = repo.watchReaderPreferences().listen(emissions.add);
    addTearDown(sub.cancel);

    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(emissions.last, ReaderPreferences.defaults);

    await repo.setThemeId('night');
    await repo.setFontSize(24);
    await repo.setTypography(
      TypographySettings.defaults.copyWith(
        fontFamily: ReaderFontFamily.serif,
        fontWeight: 600,
        alignMode: TypographyAlignMode.justify,
      ),
    );
    await repo.setVerticalScroll(true);
    await repo.setHideTranslations(true);
    await repo.setTranslationQueueSize(7);
    await repo.setKeepTranslationTogether(false);
    await repo.setQuickLookup(false);
    await repo.setTranslationMode('book-1', true);
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final latest = emissions.last;
    expect(latest.themeId, 'night');
    expect(latest.fontSize, 24);
    expect(latest.typography.fontFamily, ReaderFontFamily.serif);
    expect(latest.typography.fontWeight, 600);
    expect(latest.typography.alignMode, TypographyAlignMode.justify);
    expect(latest.verticalScroll, isTrue);
    expect(latest.hideTranslations, isTrue);
    expect(latest.translationQueueSize, 7);
    expect(latest.keepTranslationTogether, isFalse);
    expect(latest.quickLookup, isFalse);
    expect(latest.translationMode, isTrue);

    await repo.setGlobalTranslationMode(false);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(emissions.last.translationMode, isFalse);
    expect(await repo.getTranslationMode('book-1'), isFalse);
  });
}
