import 'dart:async';

import 'package:anchor_reader/app/providers.dart';
import 'package:anchor_reader/app/theme.dart';
import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/domain/library/shelf_sort.dart';
import 'package:anchor_reader/domain/reader/typography/reader_preferences.dart';
import 'package:anchor_reader/features/library/library_page.dart';
import 'package:anchor_reader/features/settings/settings_page.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('P3.5 #9 LibraryPage uses 2-row header with title search and 重置视图 keeps all data intact', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = BookRepository(db);
    try {
      final col = await repo.createCollection('Special Series');
      await db.insertBook(
        BooksCompanion.insert(
          id: 'b1',
          title: "StormClan's Folly",
          filePath: '/tmp/a.epub',
          fileSha256: 'sha-a',
          fileSize: 100,
          collectionId: Value(col.id),
          addedAt: DateTime(2026, 12, 1),
        ),
      );
      await db.insertBook(
        BooksCompanion.insert(
          id: 'b2',
          title: 'Beta Book',
          filePath: '/tmp/b.epub',
          fileSha256: 'sha-b',
          fileSize: 200,
          addedAt: DateTime(2026, 12, 2),
        ),
      );
      await repo.setShelfSort(
        const ShelfSortConfig(field: ShelfSortField.title, descending: false),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            bookRepositoryProvider.overrideWithValue(repo),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: const LibraryPage(seedSample: false),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Row 1: 书架 + (2) + 导入 EPUB + 书架管理
      expect(find.text('书架'), findsWidgets);
      expect(find.text('(2)'), findsOneWidget);
      expect(find.text('导入 EPUB'), findsOneWidget);
      expect(find.byTooltip('书架管理'), findsOneWidget);

      // Search by multi-token title -> shows (1/2) and hides Beta Book.
      await tester.enterText(find.byType(TextField), 'storm folly');
      await tester.pumpAndSettle();
      expect(find.text('(1/2)'), findsOneWidget);
      expect(find.text("StormClan's Folly"), findsOneWidget);
      expect(find.text('Special Series'), findsOneWidget);
      expect(find.text('Beta Book'), findsNothing);

      // Searching a title outside the collection hides the empty collection header.
      await tester.enterText(find.byType(TextField), 'beta');
      await tester.pumpAndSettle();
      expect(find.text('(1/2)'), findsOneWidget);
      expect(find.text('Special Series'), findsNothing);
      expect(find.text('Beta Book'), findsOneWidget);

      // No matches -> empty search state with 清空搜索 button.
      await tester.enterText(find.byType(TextField), 'nonexistent');
      await tester.pumpAndSettle();
      expect(find.text('(0/2)'), findsOneWidget);
      expect(find.text('未找到匹配书名的书籍'), findsOneWidget);
      await tester.tap(find.text('清空搜索'));
      await tester.pumpAndSettle();
      expect(find.text('(2)'), findsOneWidget);

      // Open 书架管理 menu -> only 新建合集 & 重置视图 (no 管理标签).
      await tester.enterText(find.byType(TextField), 'storm');
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('书架管理'));
      await tester.pumpAndSettle();
      expect(find.text('新建合集'), findsOneWidget);
      expect(find.text('管理标签'), findsNothing);
      expect(find.text('重置视图'), findsOneWidget);

      await tester.tap(find.text('重置视图'));
      await tester.pumpAndSettle();

      // Data preserved, sort reset to defaults, search cleared.
      expect(find.text('(2)'), findsOneWidget);
      expect(find.text("StormClan's Folly"), findsOneWidget);
      expect(find.text('Beta Book'), findsOneWidget);
      expect(await repo.getShelfSort(), ShelfSortConfig.defaults);

      // System back clears active search before showing exit hint.
      await tester.enterText(find.byType(TextField), 'beta');
      await tester.pumpAndSettle();
      expect(find.text('(1/2)'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('(2)'), findsOneWidget);
      expect(find.text('再按一次退出'), findsNothing);

      await tester.pump(const Duration(seconds: 4));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    }
  });

  testWidgets('P3.5 #10 SettingsPage exposes 4 tabs (阅读 / 排版 / 翻译 / 通用) with complete navigation', (tester) async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final repo = BookRepository(db);
    final prefsController = StreamController<ReaderPreferences>.broadcast();
    addTearDown(prefsController.close);
    try {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(db),
            bookRepositoryProvider.overrideWithValue(repo),
            readerPreferencesProvider.overrideWith((ref) async* {
              yield ReaderPreferences.defaults;
              yield* prefsController.stream;
            }),
          ],
          child: MaterialApp(
            theme: buildAnchorTheme(),
            home: const SettingsPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 4 top tabs visible.
      expect(find.text('阅读'), findsOneWidget);
      expect(find.text('排版'), findsOneWidget);
      expect(find.text('翻译'), findsOneWidget);
      expect(find.text('高级'), findsOneWidget);

      // Tab 0 (阅读): theme, UI font, default highlight color; lazy-skips unvisited tabs.
      expect(find.text('界面字体'), findsOneWidget);
      expect(find.text('默认高亮颜色'), findsOneWidget);
      expect(find.text('正文字体'), findsNothing);

      // Tab 1 (排版): body font, hyphenation, translation typography/italic.
      await tester.tap(find.text('排版'));
      await tester.pumpAndSettle();
      expect(find.text('正文字体'), findsAtLeastNWidgets(1));
      await tester.scrollUntilVisible(
        find.text('英文连字符'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('英文连字符'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('译文样式'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('译文样式'), findsOneWidget);

      // Tab 2 (翻译): sliding context, model runtime, local model, injection budget.
      await tester.tap(find.text('翻译'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('滑动上下文'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('滑动上下文'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('模型与温控'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('模型与温控'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('本地模型'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('本地模型'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('注入预算（硬限制）'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('注入预算（硬限制）'), findsOneWidget);

      // Tab 3 (高级): advanced mode switch on top, dictionary import, token rules, lookup menu, privacy, licenses.
      await tester.tap(find.text('高级'));
      await tester.pumpAndSettle();
      expect(find.text('高级模式'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('词典与查词规则'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('词典与查词规则'), findsOneWidget);
      expect(find.text('导入词典 (.db)'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('查词窗口设置'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('查词窗口设置'), findsOneWidget);
      expect(find.text('高级模式'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('离线与隐私'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('离线与隐私'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('许可证'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('许可证'), findsOneWidget);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(db.close);
    }
  });
}
