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
import '../../data/services/book_import_service.dart';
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

class _LibraryPageState extends ConsumerState<LibraryPage> {
  final _importService = BookImportService();
  bool _importing = false;
  int _tab = 0;
  DateTime? _lastBackPressAt;
  final Set<String> _selectedTagIds = <String>{};

  @override
  void initState() {
    super.initState();
    if (widget.seedSample) {
      Future<void>.microtask(_seedSample);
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

  Future<void> _editBookTags(ShelfBook book) async {
    final repository = ref.read(bookRepositoryProvider);
    final initialTags = await repository.tags();
    if (!mounted) return;
    final tagsList = List<BookTagRow>.from(initialTags);
    final selected = <String>{for (final tag in book.tags) tag.id};
    final newTagController = TextEditingController();

    final saved = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> addInlineTag() async {
            final raw = newTagController.text.trim();
            if (raw.isEmpty) return;
            try {
              final created = await repository.createTag(raw);
              if (!dialogContext.mounted) return;
              newTagController.clear();
              setDialogState(() {
                tagsList.add(created);
                selected.add(created.id);
              });
            } catch (error) {
              if (dialogContext.mounted) {
                showAppToast(dialogContext, _formatUserError(error));
              }
            }
          }

          return AlertDialog(
            title: Text(
              '编辑标签',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            content: SizedBox(
              width: 340,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '《${book.title}》',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: newTagController,
                            decoration: const InputDecoration(
                              hintText: '输入新标签名',
                              isDense: true,
                            ),
                            onSubmitted: (_) => unawaited(addInlineTag()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () => unawaited(addInlineTag()),
                          child: const Text('新建'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    if (tagsList.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          '还没有标签，可在上方输入新建。',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      )
                    else
                      for (final tag in tagsList)
                        CheckboxListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          controlAffinity: ListTileControlAffinity.leading,
                          value: selected.contains(tag.id),
                          title: Text(tag.name),
                          onChanged: (checked) {
                            setDialogState(() {
                              if (checked == true) {
                                selected.add(tag.id);
                              } else {
                                selected.remove(tag.id);
                              }
                            });
                          },
                        ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('保存'),
              ),
            ],
          );
        },
      ),
    );
    Future<void>.delayed(
      const Duration(milliseconds: 400),
      newTagController.dispose,
    );
    if (saved != true) return;
    await repository.setBookTags(book.id, selected);
    if (!mounted) return;
    showAppToast(context, '已更新《${book.title}》的标签');
  }

  String _formatUserError(Object error) =>
      error is ArgumentError ? '${error.message}' : '$error';

  Future<void> _manageTags(List<ShelfBook> allBooks) async {
    final repository = ref.read(bookRepositoryProvider);
    final initialTags = await repository.tags();
    if (!mounted) return;
    final tagsList = List<BookTagRow>.from(initialTags);
    final newTagController = TextEditingController();

    int countBooksWithTag(String tagId) {
      var count = 0;
      for (final book in allBooks) {
        if (book.tags.any((t) => t.id == tagId)) count++;
      }
      return count;
    }

    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> addTag() async {
            final raw = newTagController.text.trim();
            if (raw.isEmpty) return;
            try {
              final created = await repository.createTag(raw);
              if (!dialogContext.mounted) return;
              newTagController.clear();
              setDialogState(() => tagsList.add(created));
            } catch (error) {
              if (dialogContext.mounted) {
                showAppToast(dialogContext, _formatUserError(error));
              }
            }
          }

          Future<void> renameTag(BookTagRow tag) async {
            final renamed = await _askText(
              '重命名标签',
              tag.name,
              initialValue: tag.name,
            );
            if (renamed == null ||
                renamed.trim().isEmpty ||
                renamed.trim() == tag.name) {
              return;
            }
            try {
              await repository.renameTag(tag.id, renamed);
              final refreshed = await repository.tags();
              if (!dialogContext.mounted) return;
              setDialogState(() {
                tagsList
                  ..clear()
                  ..addAll(refreshed);
              });
            } catch (error) {
              if (dialogContext.mounted) {
                showAppToast(dialogContext, _formatUserError(error));
              }
            }
          }

          Future<void> confirmDeleteTag(BookTagRow tag) async {
            final confirmed = await showDialog<bool>(
              context: dialogContext,
              builder: (confirmContext) => AlertDialog(
                title: const Text('删除标签'),
                content: Text(
                  '确定删除标签“${tag.name}”？\n'
                  '已绑定该标签的书籍将移除此标签，书籍本身不会被删除。',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(confirmContext).pop(false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(confirmContext).pop(true),
                    child: const Text('删除'),
                  ),
                ],
              ),
            );
            if (confirmed != true) return;
            await repository.deleteTag(tag.id);
            if (mounted) {
              setState(() => _selectedTagIds.remove(tag.id));
            }
            if (!dialogContext.mounted) return;
            setDialogState(() {
              tagsList.removeWhere((item) => item.id == tag.id);
            });
          }

          return AlertDialog(
            title: const Text('管理标签'),
            content: SizedBox(
              width: 340,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: newTagController,
                            decoration: const InputDecoration(
                              hintText: '输入新标签名，如：奇幻',
                              isDense: true,
                            ),
                            onSubmitted: (_) => unawaited(addTag()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () => unawaited(addTag()),
                          child: const Text('添加'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (tagsList.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          '还没有标签，可在上方新建后为书籍分类筛选。',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      )
                    else
                      for (final tag in tagsList)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(
                            Icons.local_offer_outlined,
                            size: 18,
                          ),
                          title: Text(
                            tag.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text('${countBooksWithTag(tag.id)} 本'),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: '重命名标签',
                                icon: const Icon(Icons.edit_outlined, size: 18),
                                onPressed: () => unawaited(renameTag(tag)),
                              ),
                              IconButton(
                                tooltip: '删除标签',
                                icon: const Icon(
                                  Icons.delete_outline,
                                  size: 18,
                                ),
                                onPressed: () =>
                                    unawaited(confirmDeleteTag(tag)),
                              ),
                            ],
                          ),
                        ),
                  ],
                ),
              ),
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('完成'),
              ),
            ],
          );
        },
      ),
    );
    Future<void>.delayed(
      const Duration(milliseconds: 400),
      newTagController.dispose,
    );
  }

  @override
  Widget build(BuildContext context) {
    final shelf = ref.watch(shelfProvider);
    final collections =
        ref.watch(collectionsProvider).asData?.value ?? const <CollectionRow>[];
    final allTags =
        ref.watch(bookTagsProvider).asData?.value ?? const <BookTagRow>[];
    final sortConfig =
        ref.watch(shelfSortProvider).asData?.value ?? ShelfSortConfig.defaults;
    final colors = AnchorColors.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final now = DateTime.now();
        if (_tab != 0) {
          setState(() => _tab = 0);
          _lastBackPressAt = now;
          showAppToast(context, '再按一次退出');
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
                      onTap: () => setState(() => _tab = i),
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
        child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 220),
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0.02, 0),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: KeyedSubtree(
          key: ValueKey(_tab),
          child: _tab == 0
              ? shelf.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, stack) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('书架读取失败：$error'),
          ),
        ),
        data: (books) {
          final validTagIds = {for (final tag in allTags) tag.id};
          final activeTagIds = _selectedTagIds
              .where(validTagIds.contains)
              .toSet();
          final isFiltering = activeTagIds.isNotEmpty;
          final filteredBooks = filterShelfBooksByTags(books, activeTagIds);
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
          final visibleCollections = isFiltering
              ? collections
                  .where(
                    (c) => (grouped[c.id] ?? const <ShelfBook>[]).isNotEmpty,
                  )
                  .toList(growable: false)
              : collections;

          return RefreshIndicator(
            onRefresh: _seedSample,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Row(
                  children: [
                    Text('书架', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(width: 8),
                    Text(
                      isFiltering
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
                        } else if (action == 'manage_tags') {
                          unawaited(_manageTags(books));
                        } else if (action == 'reset_view') {
                          setState(() => _selectedTagIds.clear());
                          unawaited(
                            ref
                                .read(bookRepositoryProvider)
                                .setShelfSort(ShelfSortConfig.defaults),
                          );
                          showAppToast(context, '已重置书架排序与筛选');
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
                          value: 'manage_tags',
                          child: ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(Icons.local_offer_outlined, size: 20),
                            title: Text('管理标签'),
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
                if (books.isNotEmpty || allTags.isNotEmpty) ...[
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
                      if (allTags.isNotEmpty) ...[
                        const SizedBox(width: 8),
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: FilterChip(
                                    visualDensity: VisualDensity.compact,
                                    label: const Text('全部'),
                                    selected: activeTagIds.isEmpty,
                                    onSelected: (_) {
                                      if (_selectedTagIds.isNotEmpty) {
                                        setState(() => _selectedTagIds.clear());
                                      }
                                    },
                                  ),
                                ),
                                for (final tag in allTags)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: FilterChip(
                                      visualDensity: VisualDensity.compact,
                                      label: Text(tag.name),
                                      selected: activeTagIds.contains(tag.id),
                                      onSelected: (selected) {
                                        setState(() {
                                          if (selected) {
                                            _selectedTagIds.add(tag.id);
                                          } else {
                                            _selectedTagIds.remove(tag.id);
                                          }
                                        });
                                      },
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
                const SizedBox(height: 6),
                if (books.isEmpty)
                  _EmptyShelf(onOpenSample: _openSample)
                else if (filteredBooks.isEmpty)
                  _EmptyFilteredShelf(
                    onClear: () => setState(() => _selectedTagIds.clear()),
                  )
                else ...[
                  for (final collection in visibleCollections)
                    _CollectionSection(
                      collection: collection,
                      books: grouped[collection.id] ?? const <ShelfBook>[],
                      onOpenBook: _openBook,
                      onRenameBook: _renameBook,
                      onChangeCoverBook: _changeBookCover,
                      onMoveBook: _moveBook,
                      onEditTagsBook: _editBookTags,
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
                          onEditTags: () => _editBookTags(book),
                          onDelete: () => _deleteBook(book),
                        ),
                      ),
                  ],
                ],
              ],
            ),
          );
        },
      )
              : _tab == 1
                  ? WordFavoritesPage(
                      repository: ref.read(wordFavoritesRepositoryProvider),
                      dictionaryService: ref.read(dictionaryServiceProvider),
                      glossaryRepository: ref.read(glossaryRepositoryProvider),
                      noteRepository: ref.read(noteRepositoryProvider),
                      embedded: true,
                    )
                  : const SettingsPage(embedded: true),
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
    this.onEditTags,
    this.onDelete,
  });

  final ShelfBook book;
  final VoidCallback onTap;
  final VoidCallback? onRename;
  final VoidCallback? onChangeCover;
  final VoidCallback? onMove;
  final VoidCallback? onEditTags;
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
                    if (book.tags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          for (final tag in book.tags)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: theme
                                    .colorScheme
                                    .surfaceContainerHighest
                                    .withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: theme.colorScheme.outlineVariant
                                      .withValues(alpha: 0.7),
                                ),
                              ),
                              child: Text(
                                tag.name,
                                style: theme.textTheme.labelSmall,
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              PopupMenuButton<String>(
                tooltip: '书籍操作',
                onSelected: (value) {
                  if (value == 'rename') onRename?.call();
                  if (value == 'cover') onChangeCover?.call();
                  if (value == 'move') onMove?.call();
                  if (value == 'tags') onEditTags?.call();
                  if (value == 'delete') onDelete?.call();
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('重命名书籍')),
                  PopupMenuItem(value: 'cover', child: Text('设置封面')),
                  PopupMenuItem(value: 'move', child: Text('移动到合集')),
                  PopupMenuItem(value: 'tags', child: Text('编辑标签')),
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
    required this.onEditTagsBook,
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
  final void Function(ShelfBook) onEditTagsBook;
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
                onEditTags: () => onEditTagsBook(book),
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
          const Icon(Icons.filter_alt_off_outlined, size: 30),
          const SizedBox(height: 10),
          const Text('没有符合所选标签的书籍'),
          const SizedBox(height: 6),
          Text(
            '多选标签时会筛选同时包含全部已选标签的书籍。',
            style: Theme.of(context).textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: onClear,
            icon: const Icon(Icons.clear_all, size: 18),
            label: const Text('清除标签筛选'),
          ),
        ],
      ),
    );
  }
}

