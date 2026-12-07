import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/widgets/app_segmented_button.dart';
import '../../core/widgets/app_toast.dart';
import '../../data/repositories/glossary_repository.dart';
import '../../domain/glossary/glossary_codec.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/glossary_view_filter.dart';
import '../../domain/glossary/term_type.dart';
import 'glossary_term_editor_dialog.dart';

class GlossaryPage extends ConsumerStatefulWidget {
  const GlossaryPage({
    super.key,
    required this.bookId,
    required this.bookTitle,
    this.collectionId,
    this.collectionName,
  });

  final String bookId;
  final String bookTitle;
  final String? collectionId;
  final String? collectionName;

  @override
  ConsumerState<GlossaryPage> createState() => _GlossaryPageState();
}

class _GlossaryPageState extends ConsumerState<GlossaryPage> {
  final TextEditingController _searchController = TextEditingController();
  GlossaryViewFilter _filter = const GlossaryViewFilter();
  bool _selecting = false;
  final Set<String> _selectedIds = <String>{};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _enterSelectionMode([String? initialId]) {
    setState(() {
      _selecting = true;
      if (initialId != null) {
        _selectedIds.add(initialId);
      }
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _selecting = false;
      _selectedIds.clear();
    });
  }

  void _toggleSelected(String id) {
    setState(() {
      if (!_selectedIds.remove(id)) {
        _selectedIds.add(id);
      }
    });
  }

  void _toggleSelectAll(List<GlossaryTerm> visibleTerms) {
    final visibleIds = visibleTerms.map((term) => term.id).toSet();
    final allSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedIds.contains);
    setState(() {
      if (allSelected) {
        _selectedIds.removeAll(visibleIds);
      } else {
        _selectedIds.addAll(visibleIds);
      }
    });
  }

  Future<void> _edit([GlossaryTerm? term]) async {
    final repository = ref.read(glossaryRepositoryProvider);
    final favorites = ref.read(wordFavoritesRepositoryProvider);
    final favoriteNote = term == null
        ? ''
        : await favorites.getNote(term.source, bookId: widget.bookId);
    final initialNote = term != null ? term.note : favoriteNote;
    if (!mounted) return;
    final result = await showGlossaryTermEditorDialog(
      context,
      term: term,
      bookId: widget.bookId,
      collectionId: widget.collectionId,
      collectionName: widget.collectionName,
      repository: repository,
      initialNote: initialNote,
    );
    if (result == null || result.draft == null) return;
    try {
      final saved = await repository.upsert(
        id: term?.id,
        bookId: widget.bookId,
        collectionId: widget.collectionId,
        draft: result.draft!,
      );
      await favorites.updateTranslation(saved.source, saved.target);
      if (!mounted) return;
      showAppToast(context, '术语已保存，后续翻译立即生效。');
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '保存失败：$error');
    }
  }

  Future<void> _delete(GlossaryTerm term) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除术语'),
        content: Text('${term.source} → ${term.target}'),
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
    await ref.read(glossaryRepositoryProvider).delete(term.id);
    final favorites = ref.read(wordFavoritesRepositoryProvider);
    await favorites.removeWord(term.source);
    await favorites.removeNote(term.source);
    if (!mounted) return;
    showAppToast(context, '已删除术语：${term.source}');
  }

  Future<void> _batchDelete() async {
    final ids = _selectedIds.toList(growable: false);
    if (ids.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('批量删除术语'),
        content: Text('确定删除已选中的 ${ids.length} 条术语吗？此操作不可撤销。'),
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
    final favorites = ref.read(wordFavoritesRepositoryProvider);
    final termsToDelete = _selectedTermsSnapshot();
    final count = await ref.read(glossaryRepositoryProvider).deleteMany(ids);
    for (final term in termsToDelete) {
      await favorites.removeWord(term.source);
      await favorites.removeNote(term.source);
    }
    if (!mounted) return;
    _exitSelectionMode();
    showAppToast(context, '已删除 $count 条术语');
  }

  Future<void> _batchSetActive(List<GlossaryTerm> selectedTerms) async {
    if (selectedTerms.isEmpty) return;
    final hasInactive = selectedTerms.any((term) => !term.active);
    final targetActive = await showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('批量启停（已选 ${selectedTerms.length} 项）'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(true),
            child: ListTile(
              leading: const Icon(Icons.check_circle_outline_rounded),
              title: const Text('全部启用'),
              subtitle: hasInactive ? const Text('重新参与翻译注入与查词') : null,
            ),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(false),
            child: const ListTile(
              leading: Icon(Icons.pause_circle_outline_rounded),
              title: Text('全部停用'),
              subtitle: Text('保留条目但暂不参与翻译与查词'),
            ),
          ),
        ],
      ),
    );
    if (targetActive == null) return;
    final count = await ref.read(glossaryRepositoryProvider).setActiveMany(
      selectedTerms.map((term) => term.id),
      targetActive,
    );
    if (!mounted) return;
    _exitSelectionMode();
    showAppToast(
      context,
      targetActive ? '已启用 $count 条术语' : '已停用 $count 条术语',
    );
  }

  Future<void> _batchChangeType(List<GlossaryTerm> selectedTerms) async {
    if (selectedTerms.isEmpty) return;
    final repository = ref.read(glossaryRepositoryProvider);
    final types = await repository.types();
    if (!mounted) return;
    final picked = await showDialog<TermTypeDef>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('修改分类（已选 ${selectedTerms.length} 项）'),
        children: [
          for (final type in types)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(type),
              child: ListTile(title: Text(type.label)),
            ),
        ],
      ),
    );
    if (picked == null) return;
    final count = await repository.updateTypeMany(
      selectedTerms.map((term) => term.id),
      typeKey: picked.key,
    );
    if (!mounted) return;
    _exitSelectionMode();
    showAppToast(context, '已将 $count 条术语改为「${picked.label}」');
  }

  Future<void> _batchChangeScope(List<GlossaryTerm> selectedTerms) async {
    if (selectedTerms.isEmpty || widget.collectionId == null) return;
    final picked = await showDialog<GlossaryScope>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('修改范围（已选 ${selectedTerms.length} 项）'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.of(context).pop(GlossaryScope.book),
            child: const ListTile(
              leading: Icon(Icons.menu_book_outlined),
              title: Text('仅本书生效'),
            ),
          ),
          SimpleDialogOption(
            onPressed: () =>
                Navigator.of(context).pop(GlossaryScope.collection),
            child: const ListTile(
              leading: Icon(Icons.collections_bookmark_outlined),
              title: Text('本合集共用'),
            ),
          ),
        ],
      ),
    );
    if (picked == null) return;
    final count = await ref.read(glossaryRepositoryProvider).updateScopeMany(
      selectedTerms.map((term) => term.id),
      scope: picked,
      bookId: widget.bookId,
      collectionId: widget.collectionId,
    );
    if (!mounted) return;
    _exitSelectionMode();
    showAppToast(
      context,
      picked == GlossaryScope.book
          ? '已将 $count 条术语设为仅本书生效'
          : '已将 $count 条术语设为本合集共用',
    );
  }

  Future<void> _openImportDialog() async {
    final repository = ref.read(glossaryRepositoryProvider);
    final summary = await showDialog<GlossaryImportSummary>(
      context: context,
      builder: (_) => _ImportGlossaryDialog(
        bookId: widget.bookId,
        collectionId: widget.collectionId,
        repository: repository,
      ),
    );
    if (summary == null || !mounted) return;
    showAppToast(
      context,
      '导入完成：新增 ${summary.inserted} 条，覆盖 ${summary.overwritten} 条，跳过 ${summary.skipped} 条',
    );
  }

  Future<void> _openExportDialog(List<GlossaryTerm> targets) async {
    if (targets.isEmpty) {
      showAppToast(context, '当前没有可导出的术语');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (_) => _ExportGlossaryDialog(
        bookTitle: widget.bookTitle,
        terms: targets,
      ),
    );
  }

  List<GlossaryTerm> _selectedTermsSnapshot() {
    final terms = ref.read(glossaryTermsProvider(widget.bookId)).asData?.value ??
        const <GlossaryTerm>[];
    return terms
        .where((term) => _selectedIds.contains(term.id))
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final termsAsync = ref.watch(glossaryTermsProvider(widget.bookId));
    final allTerms = termsAsync.asData?.value ?? const <GlossaryTerm>[];
    final visibleTerms = filterAndSortGlossaryTerms(allTerms, _filter);
    final selectedTerms = allTerms
        .where((term) => _selectedIds.contains(term.id))
        .toList(growable: false);
    final visibleIds = visibleTerms.map((term) => term.id).toSet();
    final allVisibleSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedIds.contains);
    final theme = Theme.of(context);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: _selecting
          ? AppBar(
              leading: IconButton(
                tooltip: '退出批量管理',
                onPressed: _exitSelectionMode,
                icon: const Icon(Icons.close_rounded),
              ),
              title: Text('已选 ${selectedTerms.length} 项'),
              actions: [
                TextButton(
                  onPressed: visibleTerms.isEmpty
                      ? null
                      : () => _toggleSelectAll(visibleTerms),
                  child: Text(allVisibleSelected ? '取消全选' : '全选'),
                ),
              ],
            )
          : AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('术语库'),
                  Text(
                    widget.collectionName == null
                        ? widget.bookTitle
                        : '${widget.bookTitle} · ${widget.collectionName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
              actions: [
                IconButton(
                  tooltip: '添加术语',
                  onPressed: () => _edit(),
                  icon: const Icon(Icons.add_rounded),
                ),
                PopupMenuButton<String>(
                  tooltip: '更多操作',
                  onSelected: (action) {
                    switch (action) {
                      case 'manage':
                        _enterSelectionMode();
                      case 'import':
                        _openImportDialog();
                      case 'export':
                        _openExportDialog(
                          _filter.isActive ? visibleTerms : allTerms,
                        );
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem<String>(
                      value: 'manage',
                      enabled: allTerms.isNotEmpty,
                      child: const Text('批量管理'),
                    ),
                    const PopupMenuItem<String>(
                      value: 'import',
                      child: Text('批量导入'),
                    ),
                    PopupMenuItem<String>(
                      value: 'export',
                      enabled: allTerms.isNotEmpty,
                      child: Text(
                        _filter.isActive ? '导出筛选结果' : '批量导出',
                      ),
                    ),
                  ],
                ),
              ],
            ),
      body: termsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('读取术语失败：$error')),
        data: (items) {
          if (items.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  '暂无术语，点击右上角 + 添加',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            );
          }

          return Column(
            children: [
              _FilterToolbar(
                allTerms: items,
                hasCollection: widget.collectionId != null,
                searchController: _searchController,
                filter: _filter,
                onFilterChanged: (next) => setState(() => _filter = next),
                onReset: () {
                  _searchController.clear();
                  setState(() {
                    _filter = GlossaryViewFilter(sortOrder: _filter.sortOrder);
                  });
                },
              ),
              Expanded(
                child: visibleTerms.isEmpty
                    ? Center(
                        child: Text(
                          '没有匹配的术语',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        itemCount: visibleTerms.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (context, index) {
                          final term = visibleTerms[index];
                          final selected = _selectedIds.contains(term.id);
                          return _TermCard(
                            term: term,
                            selecting: _selecting,
                            selected: selected,
                            onTap: () {
                              if (_selecting) {
                                _toggleSelected(term.id);
                              } else {
                                _edit(term);
                              }
                            },
                            onLongPress: _selecting
                                ? null
                                : () => _enterSelectionMode(term.id),
                            onDelete: () => _delete(term),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
      bottomNavigationBar: _selecting
          ? _BatchActionBar(
              enabled: selectedTerms.isNotEmpty,
              hasCollection: widget.collectionId != null,
              onToggleActive: () => _batchSetActive(selectedTerms),
              onChangeType: () => _batchChangeType(selectedTerms),
              onChangeScope: () => _batchChangeScope(selectedTerms),
              onExport: () => _openExportDialog(selectedTerms),
              onDelete: _batchDelete,
            )
          : null,
    );
  }
}

class _FilterToolbar extends StatelessWidget {
  const _FilterToolbar({
    required this.allTerms,
    required this.hasCollection,
    required this.searchController,
    required this.filter,
    required this.onFilterChanged,
    required this.onReset,
  });

  final List<GlossaryTerm> allTerms;
  final bool hasCollection;
  final TextEditingController searchController;
  final GlossaryViewFilter filter;
  final ValueChanged<GlossaryViewFilter> onFilterChanged;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final typeEntries = <String, String>{};
    for (final term in allTerms) {
      typeEntries.putIfAbsent(term.typeKey, () => term.typeLabel);
    }
    final hasInactive = allTerms.any((term) => !term.active);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: searchController,
                  onChanged: (value) =>
                      onFilterChanged(filter.copyWith(query: value)),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    hintText: '搜索原文、译名或备注',
                    border: const OutlineInputBorder(),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    suffixIcon: filter.query.isNotEmpty
                        ? IconButton(
                            tooltip: '清空搜索',
                            onPressed: () {
                              searchController.clear();
                              onFilterChanged(filter.copyWith(query: ''));
                            },
                            icon: const Icon(Icons.clear_rounded, size: 18),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              PopupMenuButton<GlossarySortOrder>(
                tooltip: '排序：${filter.sortOrder.label}',
                icon: Icon(
                  Icons.sort_rounded,
                  color: filter.sortOrder != GlossarySortOrder.updatedDesc
                      ? theme.colorScheme.primary
                      : null,
                ),
                initialValue: filter.sortOrder,
                onSelected: (order) =>
                    onFilterChanged(filter.copyWith(sortOrder: order)),
                itemBuilder: (_) => [
                  for (final order in GlossarySortOrder.values)
                    PopupMenuItem<GlossarySortOrder>(
                      value: order,
                      child: Row(
                        children: [
                          if (filter.sortOrder == order)
                            Icon(
                              Icons.check_rounded,
                              size: 18,
                              color: theme.colorScheme.primary,
                            )
                          else
                            const SizedBox(width: 18),
                          const SizedBox(width: 8),
                          Text(order.label),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 6),
          SizedBox(
            height: 38,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                ChoiceChip(
                  label: const Text('全部'),
                  selected: filter.typeKey == null,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      onFilterChanged(filter.copyWith(clearTypeKey: true)),
                ),
                for (final entry in typeEntries.entries) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(entry.value),
                    selected: filter.typeKey == entry.key,
                    visualDensity: VisualDensity.compact,
                    onSelected: (selected) => onFilterChanged(
                      selected
                          ? filter.copyWith(typeKey: entry.key)
                          : filter.copyWith(clearTypeKey: true),
                    ),
                  ),
                ],
                if (hasCollection) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('本书'),
                    selected: filter.scope == GlossaryScope.book,
                    visualDensity: VisualDensity.compact,
                    onSelected: (selected) => onFilterChanged(
                      selected
                          ? filter.copyWith(scope: GlossaryScope.book)
                          : filter.copyWith(clearScope: true),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: const Text('本合集'),
                    selected: filter.scope == GlossaryScope.collection,
                    visualDensity: VisualDensity.compact,
                    onSelected: (selected) => onFilterChanged(
                      selected
                          ? filter.copyWith(scope: GlossaryScope.collection)
                          : filter.copyWith(clearScope: true),
                    ),
                  ),
                ],
                if (hasInactive ||
                    filter.activeFilter != GlossaryActiveFilter.all) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(
                      filter.activeFilter == GlossaryActiveFilter.inactiveOnly
                          ? '仅已停用'
                          : '仅已启用',
                    ),
                    selected: filter.activeFilter != GlossaryActiveFilter.all,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      final next = switch (filter.activeFilter) {
                        GlossaryActiveFilter.all =>
                          GlossaryActiveFilter.activeOnly,
                        GlossaryActiveFilter.activeOnly =>
                          GlossaryActiveFilter.inactiveOnly,
                        GlossaryActiveFilter.inactiveOnly =>
                          GlossaryActiveFilter.all,
                      };
                      onFilterChanged(filter.copyWith(activeFilter: next));
                    },
                  ),
                ],
                if (filter.isActive) ...[
                  const SizedBox(width: 6),
                  ActionChip(
                    label: const Text('重置'),
                    visualDensity: VisualDensity.compact,
                    onPressed: onReset,
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TermCard extends StatelessWidget {
  const _TermCard({
    required this.term,
    required this.selecting,
    required this.selected,
    required this.onTap,
    required this.onLongPress,
    required this.onDelete,
  });

  final GlossaryTerm term;
  final bool selecting;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mutedAlpha = term.active ? 1.0 : 0.55;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Opacity(
                  opacity: mutedAlpha,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(term.typeLabel),
                          ),
                          Chip(
                            visualDensity: VisualDensity.compact,
                            label: Text(term.scopeLabel),
                          ),
                          if (!term.active)
                            const Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text('停用'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(
                              text: term.source,
                              style: const TextStyle(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const TextSpan(text: '  →  '),
                            TextSpan(
                              text: term.target,
                              style: TextStyle(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (term.note.trim().isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          term.note,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      if (term.attributeSummary.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          term.attributeSummary,
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                      if (term.variants.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          '错误变体：${term.variants.map((variant) {
                            final hits = term.variantHits[variant] ?? 0;
                            return hits > 0 ? '$variant（已修复 $hits 次）' : variant;
                          }).join(' / ')}',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (selecting)
                Checkbox(
                  value: selected,
                  onChanged: (_) => onTap(),
                )
              else
                IconButton(
                  tooltip: '删除',
                  onPressed: onDelete,
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BatchActionBar extends StatelessWidget {
  const _BatchActionBar({
    required this.enabled,
    required this.hasCollection,
    required this.onToggleActive,
    required this.onChangeType,
    required this.onChangeScope,
    required this.onExport,
    required this.onDelete,
  });

  final bool enabled;
  final bool hasCollection;
  final VoidCallback onToggleActive;
  final VoidCallback onChangeType;
  final VoidCallback onChangeScope;
  final VoidCallback onExport;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      elevation: 4,
      color: theme.colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _BatchActionButton(
                icon: Icons.toggle_on_outlined,
                label: '启停',
                onPressed: enabled ? onToggleActive : null,
              ),
              _BatchActionButton(
                icon: Icons.category_outlined,
                label: '分类',
                onPressed: enabled ? onChangeType : null,
              ),
              if (hasCollection)
                _BatchActionButton(
                  icon: Icons.collections_bookmark_outlined,
                  label: '范围',
                  onPressed: enabled ? onChangeScope : null,
                ),
              _BatchActionButton(
                icon: Icons.file_upload_outlined,
                label: '导出',
                onPressed: enabled ? onExport : null,
              ),
              _BatchActionButton(
                icon: Icons.delete_outline_rounded,
                label: '删除',
                destructive: true,
                onPressed: enabled ? onDelete : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BatchActionButton extends StatelessWidget {
  const _BatchActionButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = onPressed == null
        ? theme.disabledColor
        : destructive
            ? theme.colorScheme.error
            : theme.colorScheme.onSurface;
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              style: theme.textTheme.labelSmall?.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportGlossaryDialog extends StatefulWidget {
  const _ImportGlossaryDialog({
    required this.bookId,
    required this.collectionId,
    required this.repository,
  });

  final String bookId;
  final String? collectionId;
  final GlossaryRepository repository;

  @override
  State<_ImportGlossaryDialog> createState() => _ImportGlossaryDialogState();
}

class _ImportGlossaryDialogState extends State<_ImportGlossaryDialog> {
  final TextEditingController _input = TextEditingController();
  GlossaryScope _defaultScope = GlossaryScope.book;
  GlossaryImportConflictPolicy _policy = GlossaryImportConflictPolicy.skip;
  String? _fileName;
  bool _importing = false;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    try {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const <String>['json', 'csv', 'txt'],
      );
      if (picked == null) return;
      final bytes = picked.path != null
          ? await File(picked.path!).readAsBytes()
          : await picked.readAsBytes();
      final text = utf8.decode(bytes, allowMalformed: true);
      if (!mounted) return;
      setState(() {
        _fileName = picked.name;
        _input.text = text;
      });
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '读取文件失败：$error');
    }
  }

  Future<void> _pasteClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text ?? '';
    if (!mounted) return;
    if (text.trim().isEmpty) {
      showAppToast(context, '剪贴板为空');
      return;
    }
    setState(() {
      _fileName = null;
      _input.text = text;
    });
  }

  Future<void> _submit(GlossaryParseResult parsed) async {
    if (parsed.entries.isEmpty || _importing) return;
    setState(() => _importing = true);
    try {
      final summary = await widget.repository.importDrafts(
        bookId: widget.bookId,
        collectionId: widget.collectionId,
        entries: parsed.entries,
        defaultScope: _defaultScope,
        conflictPolicy: _policy,
      );
      if (!mounted) return;
      Navigator.of(context).pop(summary);
    } catch (error) {
      if (!mounted) return;
      setState(() => _importing = false);
      showAppToast(context, '导入失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final parsed = parseGlossaryImport(
      _input.text,
      defaultScope: _defaultScope,
    );
    final theme = Theme.of(context);
    final hasCollection = widget.collectionId != null;

    return AlertDialog(
      title: const Text('批量导入术语'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _importing ? null : _pickFile,
                    icon: const Icon(Icons.folder_open_rounded, size: 18),
                    label: const Text('选择文件'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _importing ? null : _pasteClipboard,
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    label: const Text('粘贴剪贴板'),
                  ),
                ],
              ),
              if (_fileName != null) ...[
                const SizedBox(height: 6),
                Text(
                  '已加载：$_fileName',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.primary,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                controller: _input,
                minLines: 4,
                maxLines: 7,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText:
                      '支持 JSON、CSV，或每行一条（如 Arya -> 艾莉亚 / 原文\\t译名）',
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _input.text.trim().isEmpty
                    ? '支持从文件读取或直接粘贴内容，自动识别格式。'
                    : parsed.warnings.isNotEmpty
                        ? parsed.warnings.first
                        : '已识别 ${parsed.entries.length} 条术语（格式：${parsed.formatLabel}'
                            '${parsed.skippedLines > 0 ? '，跳过 ${parsed.skippedLines} 行' : ''}）',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: parsed.warnings.isNotEmpty
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (hasCollection) ...[
                const SizedBox(height: 12),
                Text('默认范围', style: theme.textTheme.labelMedium),
                const SizedBox(height: 6),
                AppSegmentedButton<GlossaryScope>(
                  segments: const [
                    ButtonSegment(
                      value: GlossaryScope.book,
                      label: Text('本书'),
                    ),
                    ButtonSegment(
                      value: GlossaryScope.collection,
                      label: Text('本合集'),
                    ),
                  ],
                  selected: {_defaultScope},
                  onSelectionChanged: (values) =>
                      setState(() => _defaultScope = values.first),
                ),
              ],
              const SizedBox(height: 12),
              Text('同名冲突处理', style: theme.textTheme.labelMedium),
              const SizedBox(height: 6),
              AppSegmentedButton<GlossaryImportConflictPolicy>(
                segments: const [
                  ButtonSegment(
                    value: GlossaryImportConflictPolicy.skip,
                    label: Text('跳过已有'),
                  ),
                  ButtonSegment(
                    value: GlossaryImportConflictPolicy.overwrite,
                    label: Text('覆盖已有'),
                  ),
                ],
                selected: {_policy},
                onSelectionChanged: (values) =>
                    setState(() => _policy = values.first),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _importing ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: (_importing || parsed.entries.isEmpty)
              ? null
              : () => _submit(parsed),
          child: Text(
            _importing ? '导入中…' : '导入 ${parsed.entries.length} 条',
          ),
        ),
      ],
    );
  }
}

class _ExportGlossaryDialog extends StatefulWidget {
  const _ExportGlossaryDialog({
    required this.bookTitle,
    required this.terms,
  });

  final String bookTitle;
  final List<GlossaryTerm> terms;

  @override
  State<_ExportGlossaryDialog> createState() => _ExportGlossaryDialogState();
}

class _ExportGlossaryDialogState extends State<_ExportGlossaryDialog> {
  String _format = 'json';
  bool _saving = false;

  String _encodedContent() => _format == 'json'
      ? encodeGlossaryJson(widget.terms)
      : encodeGlossaryCsv(widget.terms);

  Future<void> _copyToClipboard() async {
    final content = _encodedContent();
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    Navigator.of(context).pop();
    showAppToast(
      context,
      '已复制 ${widget.terms.length} 条术语（${_format.toUpperCase()}）',
    );
  }

  Future<void> _saveToFile() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final dateTag =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final safeTitle = widget.bookTitle
          .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final prefix = safeTitle.isEmpty ? 'glossary' : safeTitle;
      final fileName = '${prefix}_glossary_$dateTag.$_format';
      final bytes = Uint8List.fromList(utf8.encode(_encodedContent()));
      final savedUri = await FilePicker.saveFile(
        dialogTitle: '导出术语库',
        fileName: fileName,
        bytes: bytes,
        mimeType: _format == 'json' ? 'application/json' : 'text/csv',
      );
      if (!mounted) return;
      if (savedUri == null) {
        setState(() => _saving = false);
        return;
      }
      Navigator.of(context).pop();
      showAppToast(context, '已导出 ${widget.terms.length} 条术语');
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppToast(context, '导出失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('批量导出术语'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '共 ${widget.terms.length} 条术语（含译名、类型、范围、笔记与错误变体）',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            AppSegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'json', label: Text('JSON（完整）')),
                ButtonSegment(value: 'csv', label: Text('CSV（表格）')),
              ],
              selected: {_format},
              onSelectionChanged: (values) =>
                  setState(() => _format = values.first),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : _copyToClipboard,
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('复制文本'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _saving ? null : _saveToFile,
                    icon: const Icon(Icons.save_alt_rounded, size: 18),
                    label: const Text('保存文件'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
