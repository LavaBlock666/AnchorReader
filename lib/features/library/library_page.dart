import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/palette.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/fixed_viewport.dart';
import '../../core/db/app_database.dart';
import '../../data/models/shelf_book.dart';
import '../../data/services/epub/book_import_service.dart';
import '../../domain/library/shelf_sort.dart';
import 'book_cover_picker_sheet.dart';
import '../reader/canvas_reader_page.dart';
import '../favorites/word_favorites_page.dart';
import '../settings/settings_page.dart';

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key, this.seedSample = true});

  /// Widget tests pass false so they do not touch path_provider or assets.
  final bool seedSample;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage>
    with SingleTickerProviderStateMixin {
  final _importService = BookImportService();
  bool _importing = false;
  int _tab = 0;
  final Set<int> _visitedTabs = <int>{0};
  late final AnimationController _tabAnimController = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1.0,
  );
  late final Animation<double> _tabFadeAnim = CurvedAnimation(
    parent: _tabAnimController,
    curve: Curves.easeOutCubic,
  );
  late final Animation<Offset> _tabSlideAnim = Tween<Offset>(
    begin: const Offset(0.025, 0),
    end: Offset.zero,
  ).animate(_tabFadeAnim);
  DateTime? _lastBackPressAt;
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  String _searchQuery = '';

  void _selectHomeTab(int index) {
    if (index == _tab) return;
    setState(() {
      _tab = index;
      _visitedTabs.add(index);
    });
    _tabAnimController.forward(from: 0.0);
  }

  @override
  void initState() {
    super.initState();
    if (widget.seedSample) {
      Future<void>.microtask(_seedSample);
    }
  }

  @override
  void dispose() {
    _tabAnimController.dispose();
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  void _clearSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    if (_searchQuery.isNotEmpty) {
      setState(() => _searchQuery = '');
    }
  }

  Future<void> _seedSample() async {
    try {
      final books = ref.read(bookRepositoryProvider);
      await books.ensureSampleBook();
      final sample = await books.findSampleBook();
      if (sample != null) {
        await ref.read(glossaryRepositoryProvider).ensureSampleTerms(sample.id);
      }
      unawaited(books.backfillMissingMetadata());
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '内置样书准备失败：$error');
    }
  }

  Future<void> _importEpub() async {
    setState(() => _importing = true);
    try {
      final picked = await _importService.pickAndCopy();
      if (picked == null) return;
      final book = await ref.read(bookRepositoryProvider).importPicked(picked);
      if (!mounted) return;
      showAppToast(context, '已导入：${book.title}');
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '导入失败：$error');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  Future<void> _openSample() async {
    final repository = ref.read(bookRepositoryProvider);
    await repository.ensureSampleBook();
    final sample = await repository.findSampleBook();
    if (sample == null) {
      if (!mounted) return;
      showAppToast(context, '内置样书不可用。');
      return;
    }
    await ref.read(glossaryRepositoryProvider).ensureSampleTerms(sample.id);
    await _openBook(sample);
  }

  Future<void> _openBook(ShelfBook book) async {
    final repository = ref.read(bookRepositoryProvider);
    unawaited(repository.markOpened(book.id));
    final prefs = await repository.getReaderPreferences();
    if (!mounted) return;
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (context, animation, secondaryAnimation) =>
            FixedViewport(
          child: CanvasReaderPage(
            book: book,
            repository: repository,
            translationService: ref.read(translationServiceProvider),
            dictionaryService: ref.read(dictionaryServiceProvider),
            favoritesRepository: ref.read(wordFavoritesRepositoryProvider),
            glossaryRepository: ref.read(glossaryRepositoryProvider),
            postReplaceRepository: ref.read(postReplaceRepositoryProvider),
            annotationRepository: ref.read(readerAnnotationRepositoryProvider),
            tokenRulesStore: ref.read(lookupTokenRulesStoreProvider),
            customFontService: ref.read(customFontServiceProvider),
            initialFontSize: prefs.fontSize,
            initialVerticalScroll: prefs.verticalScroll,
          ),
        ),
      ),
    );
  }

  Future<String?> _askText(
    String title,
    String hint, {
    String initialValue = '',
  }) async {
    final controller = TextEditingController(text: initialValue);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: initialValue.isNotEmpty,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (value) {
            FocusScope.of(context).unfocus();
            Navigator.of(context).pop(value);
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              FocusScope.of(context).unfocus();
              Navigator.of(context).pop(controller.text);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 400), controller.dispose);
    return result;
  }

  Future<void> _changeBookCover(ShelfBook book) async {
    await showBookCoverPickerSheet(
      context,
      book: book,
      repository: ref.read(bookRepositoryProvider),
    );
  }

  Future<void> _renameBook(ShelfBook book) async {
    final name = await _askText(
      '重命名书籍',
      book.title,
      initialValue: book.title,
    );
    if (name == null || name.trim().isEmpty || name.trim() == book.title) {
      return;
    }
    await ref.read(bookRepositoryProvider).renameBook(book.id, name);
    if (!mounted) return;
    showAppToast(context, '已重命名为《${name.trim()}》');
  }

  Future<CollectionRow?> _createCollection() async {
    final name = await _askText('新建合集', '例如：冰与火之歌');
    if (name == null || name.trim().isEmpty) return null;
    try {
      return await ref.read(bookRepositoryProvider).createCollection(name);
    } catch (error) {
      if (!mounted) return null;
      showAppToast(context, '创建合集失败：$error');
      return null;
    }
  }

  Future<void> _renameCollection(CollectionRow collection) async {
    final name = await _askText('重命名合集', collection.name);
    if (name == null || name.trim().isEmpty) return;
    await ref.read(bookRepositoryProvider).renameCollection(
      collection.id,
      name,
    );
  }

  Future<void> _deleteCollection(CollectionRow collection) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除合集'),
        content: Text(
          '“${collection.name}”内的书会移到未分类；'
          '本合集的术语会一并删除，书籍本身不会被删除。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除合集'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(bookRepositoryProvider).deleteCollection(collection.id);
  }

  Future<void> _moveBook(ShelfBook book) async {
    final repository = ref.read(bookRepositoryProvider);
    final collections = await repository.collections();
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('移动《${book.title}》'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('__none__'),
            child: const ListTile(
              leading: Icon(Icons.folder_off_outlined),
              title: Text('未分类'),
            ),
          ),
          for (final collection in collections)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(collection.id),
              child: ListTile(
                leading: const Icon(Icons.folder_outlined),
                title: Text(collection.name),
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop('__new__'),
            child: const ListTile(
              leading: Icon(Icons.create_new_folder_outlined),
              title: Text('＋ 新建合集'),
            ),
          ),
        ],
      ),
    );
    if (choice == null) return;
    String? target;
    if (choice == '__none__') {
      target = null;
    } else if (choice == '__new__') {
      final collection = await _createCollection();
      if (collection == null) return;
      target = collection.id;
    } else {
      target = choice;
    }
    await repository.moveBook(book.id, target);
  }

  Future<void> _deleteBook(ShelfBook book) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('从书架删除'),
        content: Text(
          '确定删除《${book.title}》？\n'
          '应用内的副本、阅读进度和本书术语会删除；原始 EPUB 不受影响。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(bookRepositoryProvider).deleteBook(book.id);
    if (!mounted) return;
    showAppToast(context, '已从书架删除《${book.title}》');
  }

  Future<void> _selectSortField(
    ShelfSortField field,
    ShelfSortConfig current,
  ) async {
    final next = current.field == field
        ? current.copyWith(descending: !current.descending)
        : ShelfSortConfig(
            field: field,
            descending: field.defaultDescending,
          );
    await ref.read(bookRepositoryProvider).setShelfSort(next);
  }

  @override
  Widget build(BuildContext context) {
    final shelf = ref.watch(shelfProvider);
    final collections =
        ref.watch(collectionsProvider).asData?.value ?? const <CollectionRow>[];
    final sortConfig =
        ref.watch(shelfSortProvider).asData?.value ?? ShelfSortConfig.defaults;
    final colors = AnchorColors.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final now = DateTime.now();
        if (_tab != 0) {
          _selectHomeTab(0);
          _lastBackPressAt = now;
          showAppToast(context, '再按一次退出');
          return;
        }
        if (_searchQuery.trim().isNotEmpty) {
          _clearSearch();
          return;
        }
        final last = _lastBackPressAt;
        if (last != null &&
            now.difference(last) <= const Duration(seconds: 2)) {
          SystemNavigator.pop();
          return;
        }
        _lastBackPressAt = now;
        showAppToast(context, '再按一次退出');
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: systemOverlayStyleForSurface(colors.topBar, colors.paper),
        child: Scaffold(
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(
          62 + MediaQuery.paddingOf(context).top,
        ),
        child: Container(
          color: colors.topBar,
          child: SafeArea(
            bottom: false,
            child: SizedBox(
              height: 62,
              child: Row(
                children: [
                  const SizedBox(width: 18),
                  Expanded(
                    child: Text(
                      'AnchorReader',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.onTopBar,
                        fontSize: 24,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -0.4,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  for (var i = 0; i < 3; i++)
                    _HomeTab(
                      icon: [
                        Icons.library_books_outlined,
                        Icons.bookmark_outline,
                        Icons.settings_outlined,
                      ][i],
                      title: ['书架', '学习笔记', '设置'][i],
                      selected: _tab == i,
                      color: Theme.of(context).scaffoldBackgroundColor,
                      onTap: () => _selectHomeTab(i),
                    ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.only(top: 14),
        child: FadeTransition(
          opacity: _tabFadeAnim,
          child: SlideTransition(
            position: _tabSlideAnim,
            child: IndexedStack(
              index: _tab,
              children: [
                shelf.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('书架读取失败：$error'),
          ),
        ),
        data: (books) {
          final isSearching = _searchQuery.trim().isNotEmpty;
          final filteredBooks = filterShelfBooksByTitle(books, _searchQuery);
          final sortedBooks = sortShelfBooks(filteredBooks, sortConfig);

          final grouped = <String, List<ShelfBook>>{
            for (final collection in collections) collection.id: <ShelfBook>[],
          };
          final uncategorized = <ShelfBook>[];
          for (final book in sortedBooks) {
            final group = book.collectionId == null
                ? null
                : grouped[book.collectionId];
            if (group == null) {
              uncategorized.add(book);
            } else {
              group.add(book);
            }
          }
          final visibleCollections = isSearching
              ? collections
                  .where(
                    (c) => (grouped[c.id] ?? const <ShelfBook>[]).isNotEmpty,
                  )
                  .toList(growable: false)
              : collections;

          return RefreshIndicator(
            onRefresh: _seedSample,
            child: ListView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Row(
                  children: [
                    Text('书架', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(width: 8),
                    Text(
                      isSearching
                          ? '(${filteredBooks.length}/${books.length})'
                          : '(${books.length})',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                      onPressed: _importing ? null : _importEpub,
                      icon: _importing
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.add, size: 17),
                      label: Text(_importing ? '导入中…' : '导入 EPUB'),
                    ),
                    PopupMenuButton<String>(
                      tooltip: '书架管理',
                      icon: const Icon(Icons.more_vert_rounded),
                      onSelected: (action) {
                        if (action == 'new_collection') {
                          unawaited(_createCollection());
                        } else if (action == 'reset_view') {
                          _clearSearch();
                          unawaited(
                            ref
                                .read(bookRepositoryProvider)
                                .setShelfSort(ShelfSortConfig.defaults),
                          );
                          showAppToast(context, '已重置书架排序与搜索');
                        }
                      },
                      itemBuilder: (_) => const [
                        PopupMenuItem<String>(
                          value: 'new_collection',
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.create_new_folder_outlined, size: 20),
                            title: Text('新建合集'),
                          ),
                        ),
                        PopupMenuItem<String>(
                          value: 'reset_view',
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.restart_alt_rounded, size: 20),
                            title: Text('重置视图'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                if (books.isNotEmpty || _searchQuery.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      PopupMenuButton<ShelfSortField>(
                        tooltip: '书架排序',
                        onSelected: (field) =>
                            unawaited(_selectSortField(field, sortConfig)),
                        itemBuilder: (_) => [
                          for (final field in ShelfSortField.values)
                            PopupMenuItem<ShelfSortField>(
                              value: field,
                              child: Row(
                                children: [
                                  SizedBox(
                                    width: 22,
                                    child: sortConfig.field == field
                                        ? const Icon(Icons.check, size: 16)
                                        : null,
                                  ),
                                  Expanded(child: Text(field.label)),
                                  if (sortConfig.field == field)
                                    Text(
                                      sortConfig.descending ? '降序 ↓' : '升序 ↑',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall,
                                    ),
                                ],
                              ),
                            ),
                        ],
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.sort_rounded, size: 16),
                              const SizedBox(width: 5),
                              Text(
                                sortConfig.shortLabel,
                                style: Theme.of(context).textTheme.labelMedium,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SizedBox(
                          height: 36,
                          child: TextField(
                            controller: _searchController,
                            focusNode: _searchFocusNode,
                            textInputAction: TextInputAction.search,
                            onChanged: (value) =>
                                setState(() => _searchQuery = value),
                            style: Theme.of(context).textTheme.bodySmall,
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: '搜索书名…',
                              hintStyle: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .onSurfaceVariant,
                                  ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              prefixIcon: const Icon(
                                Icons.search_rounded,
                                size: 17,
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 32,
                                minHeight: 32,
                              ),
                              suffixIcon: _searchQuery.isNotEmpty
                                  ? IconButton(
                                      tooltip: '清空搜索',
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 30,
                                        minHeight: 30,
                                      ),
                                      icon: const Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                      ),
                                      onPressed: _clearSearch,
                                    )
                                  : null,
                              suffixIconConstraints: const BoxConstraints(
                                minWidth: 30,
                                minHeight: 30,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(999),
                                borderSide: BorderSide(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .outlineVariant,
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(999),
                                borderSide: BorderSide(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .outlineVariant,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(999),
                                borderSide: BorderSide(
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                if (books.isEmpty)
                  _EmptyShelf(onOpenSample: _openSample)
                else if (filteredBooks.isEmpty)
                  _EmptyFilteredShelf(onClear: _clearSearch)
                else ...[
                  for (final collection in visibleCollections)
                    _CollectionSection(
                      collection: collection,
                      books: grouped[collection.id] ?? const <ShelfBook>[],
                      onOpenBook: _openBook,
                      onRenameBook: _renameBook,
                      onChangeCoverBook: _changeBookCover,
                      onMoveBook: _moveBook,
                      onDeleteBook: _deleteBook,
                      onRename: () => _renameCollection(collection),
                      onDelete: () => _deleteCollection(collection),
                    ),
                  if (uncategorized.isNotEmpty) ...[
                    _ShelfSectionHeader(
                      title: '未分类',
                      count: uncategorized.length,
                    ),
                    for (final book in uncategorized)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _BookTile(
                          book: book,
                          onTap: () => _openBook(book),
                          onRename: () => _renameBook(book),
                          onChangeCover: () => _changeBookCover(book),
                          onMove: () => _moveBook(book),
                          onDelete: () => _deleteBook(book),
                        ),
                      ),
                  ],
                ],
              ],
            ),
          );
        },
      ),
                _visitedTabs.contains(1)
                    ? WordFavoritesPage(
                        repository: ref.read(wordFavoritesRepositoryProvider),
                        dictionaryService: ref.read(dictionaryServiceProvider),
                        glossaryRepository: ref.read(glossaryRepositoryProvider),
                        noteRepository: ref.read(noteRepositoryProvider),
                        embedded: true,
                      )
                    : const SizedBox.shrink(),
                _visitedTabs.contains(2)
                    ? const SettingsPage(embedded: true)
                    : const SizedBox.shrink(),
              ],
            ),
          ),
        ),
      ),
      ),
      ),
    );
  }
}

class _HomeTab extends StatelessWidget {
  const _HomeTab({
    required this.icon,
    required this.title,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AnchorColors.of(context);
    return InkWell(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        height: 54,
        margin: const EdgeInsets.only(top: 8, right: 2),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? color : Colors.transparent,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
        ),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: Alignment.centerLeft,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 28,
                color: selected
                    ? theme.colorScheme.onSurface
                    : colors.onTopBar.withValues(alpha: 0.78),
              ),
              if (selected) ...[
                const SizedBox(width: 6),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: theme.colorScheme.onSurface,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _BookTile extends StatelessWidget {
  const _BookTile({
    required this.book,
    required this.onTap,
    this.onRename,
    this.onChangeCover,
    this.onMove,
    this.onDelete,
  });

  final ShelfBook book;
  final VoidCallback onTap;
  final VoidCallback? onRename;
  final VoidCallback? onChangeCover;
  final VoidCallback? onMove;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AnchorColors.of(context);
    final coverBg = colors.brand;
    final coverFg = colors.onBrand;
    final initial = book.title.trim().isEmpty
        ? '?'
        : book.title.substring(0, 1).toUpperCase();
    final textCover = Container(
      width: 72,
      height: 100,
      decoration: BoxDecoration(
        color: coverBg,
        borderRadius: BorderRadius.circular(8),
      ),
      alignment: Alignment.center,
      child: Text(
        initial,
        style: TextStyle(
          color: coverFg,
          fontSize: 30,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
    final coverPath = book.coverPath;
    final hasCoverFile =
        coverPath != null && coverPath.isNotEmpty && File(coverPath).existsSync();
    final coverWidget = hasCoverFile
        ? ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(
              File(coverPath),
              width: 72,
              height: 100,
              fit: BoxFit.cover,
              cacheWidth: 260,
              errorBuilder: (context, error, stack) => textCover,
            ),
          )
        : textCover;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              coverWidget,
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      book.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      book.authorLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${book.sizeLabel} · ${book.shortHash}',
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: book.progress.clamp(0, 1),
                        minHeight: 4,
                        backgroundColor: theme.colorScheme.surfaceContainerHighest,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      book.progress > 0
                          ? '阅读进度 ${book.progressLabel}'
                          : '尚未开始',
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '书籍操作',
                onSelected: (value) {
                  if (value == 'rename') onRename?.call();
                  if (value == 'cover') onChangeCover?.call();
                  if (value == 'move') onMove?.call();
                  if (value == 'delete') onDelete?.call();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('重命名书籍')),
                  PopupMenuItem(value: 'cover', child: Text('设置封面')),
                  PopupMenuItem(value: 'move', child: Text('移动到合集')),
                  PopupMenuItem(value: 'delete', child: Text('从书架删除')),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CollectionSection extends StatelessWidget {
  const _CollectionSection({
    required this.collection,
    required this.books,
    required this.onOpenBook,
    required this.onRenameBook,
    required this.onChangeCoverBook,
    required this.onMoveBook,
    required this.onDeleteBook,
    required this.onRename,
    required this.onDelete,
  });

  final CollectionRow collection;
  final List<ShelfBook> books;
  final void Function(ShelfBook) onOpenBook;
  final void Function(ShelfBook) onRenameBook;
  final void Function(ShelfBook) onChangeCoverBook;
  final void Function(ShelfBook) onMoveBook;
  final void Function(ShelfBook) onDeleteBook;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _ShelfSectionHeader(
          title: collection.name,
          count: books.length,
          onRename: onRename,
          onDelete: onDelete,
        ),
        if (books.isEmpty)
          const _EmptyCollection()
        else
          for (final book in books)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _BookTile(
                book: book,
                onTap: () => onOpenBook(book),
                onRename: () => onRenameBook(book),
                onChangeCover: () => onChangeCoverBook(book),
                onMove: () => onMoveBook(book),
                onDelete: () => onDeleteBook(book),
              ),
            ),
      ],
    );
  }
}

class _ShelfSectionHeader extends StatelessWidget {
  const _ShelfSectionHeader({
    required this.title,
    required this.count,
    this.onRename,
    this.onDelete,
  });

  final String title;
  final int count;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 12, bottom: 8),
      child: Row(
        children: [
          Icon(
            onRename == null ? Icons.inbox_outlined : Icons.folder_outlined,
            size: 19,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleSmall,
            ),
          ),
          const SizedBox(width: 6),
          Text('· $count', style: theme.textTheme.bodySmall),
          const Spacer(),
          if (onRename != null || onDelete != null)
            PopupMenuButton<String>(
              tooltip: '合集操作',
              onSelected: (value) {
                if (value == 'rename') onRename?.call();
                if (value == 'delete') onDelete?.call();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'rename', child: Text('重命名合集')),
                PopupMenuItem(value: 'delete', child: Text('删除合集')),
              ],
            ),
        ],
      ),
    );
  }
}

class _EmptyCollection extends StatelessWidget {
  const _EmptyCollection();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 26, bottom: 10),
      child: Text(
        '空合集。用书籍右侧菜单把书移进来。',
        style: Theme.of(context).textTheme.bodySmall,
      ),
    );
  }
}

class _EmptyShelf extends StatelessWidget {
  const _EmptyShelf({required this.onOpenSample});

  final VoidCallback onOpenSample;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        children: [
          const Icon(Icons.library_books_outlined, size: 32),
          const SizedBox(height: 10),
          const Text('书架还没有书'),
          const SizedBox(height: 6),
          Text(
            '点右上角 + 导入 EPUB，或先打开内置样书。',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onOpenSample,
            icon: const Icon(Icons.menu_book_rounded, size: 18),
            label: const Text('打开样书'),
          ),
        ],
      ),
    );
  }
}

class _EmptyFilteredShelf extends StatelessWidget {
  const _EmptyFilteredShelf({required this.onClear});

  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
      ),
      child: Column(
        children: [
          const Icon(Icons.search_off_rounded, size: 30),
          const SizedBox(height: 10),
          const Text('未找到匹配书名的书籍'),
          const SizedBox(height: 6),
          Text(
            '支持不区分大小写与空格多词匹配书名。',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onClear,
            icon: const Icon(Icons.close_rounded, size: 18),
            label: const Text('清空搜索'),
          ),
        ],
      ),
    );
  }
}

