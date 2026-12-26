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
import '../../data/repositories/post_replace_repository.dart';
import '../../data/repositories/translation_preferences_repository.dart';
import '../../data/repositories/worldbook_repository.dart';
import '../../domain/glossary/glossary_codec.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/glossary_view_filter.dart';
import '../../domain/glossary/glossary_xlsx_codec.dart';
import '../../domain/glossary/term_type.dart';
import '../../domain/translation/post_replace_rules.dart';
import '../../domain/translation/translation_preference.dart';
import '../../domain/translation/worldbook_config.dart';
import 'glossary_settings_page.dart';
import 'glossary_term_editor_dialog.dart';
import 'post_replace_tab_panel.dart';
import 'worldbook_tab_panel.dart';

class GlossaryPage extends ConsumerStatefulWidget {
  const GlossaryPage({
    super.key,
    required this.bookId,
    required this.bookTitle,
    this.collectionId,
    this.collectionName,
    this.initialTab = 0,
  });

  final String bookId;
  final String bookTitle;
  final String? collectionId;
  final String? collectionName;
  final int initialTab;

  @override
  ConsumerState<GlossaryPage> createState() => _GlossaryPageState();
}

class _GlossaryPageState extends ConsumerState<GlossaryPage>
    with SingleTickerProviderStateMixin {
  final TextEditingController _searchController = TextEditingController();
  late final TabController _tabController;
  GlossaryViewFilter _filter = const GlossaryViewFilter();
  bool _groupByView = false;
  final Set<String> _collapsedGroups = <String>{};
  bool _selecting = false;
  final Set<String> _selectedIds = <String>{};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 3,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 2),
    );
    _tabController.addListener(_onTabChanged);
  }

  void _onTabChanged() {
    if (_tabController.index != 0 && _selecting) {
      _selecting = false;
      _selectedIds.clear();
    }
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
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

  ({String? id, String? name}) _effectiveCollection() {
    final info =
        ref.read(glossaryBookCollectionProvider(widget.bookId)).asData?.value;
    if (info != null) {
      return (id: info.collectionId, name: info.collectionName);
    }
    return (id: widget.collectionId, name: widget.collectionName);
  }

  Future<void> _openSettings() async {
    final repository = ref.read(glossaryRepositoryProvider);
    final col = _effectiveCollection();
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => GlossarySettingsPage(
          bookId: widget.bookId,
          collectionId: col.id,
          repository: repository,
        ),
      ),
    );
  }

  Future<void> _edit([GlossaryTerm? term]) async {
    final repository = ref.read(glossaryRepositoryProvider);
    final initialNote = term?.note ?? '';
    final col = _effectiveCollection();
    final result = await showGlossaryTermEditorDialog(
      context,
      term: term,
      bookId: widget.bookId,
      collectionId: col.id,
      collectionName: col.name,
      repository: repository,
      initialNote: initialNote,
    );
    if (result == null || result.draft == null) return;
    try {
      await repository.upsert(
        id: term?.id,
        bookId: widget.bookId,
        collectionId: col.id,
        draft: result.draft!,
      );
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
    final count = await ref.read(glossaryRepositoryProvider).deleteMany(ids);
    if (!mounted) return;
    _exitSelectionMode();
    showAppToast(context, '已删除 $count 条术语');
  }

  Future<void> _batchSetActive(
    List<GlossaryTerm> selectedTerms,
    bool targetActive,
  ) async {
    if (selectedTerms.isEmpty) return;
    final count = await ref.read(glossaryRepositoryProvider).setActiveMany(
      selectedTerms.map((term) => term.id),
      targetActive,
    );
    if (!mounted) return;
    _exitSelectionMode();
    showAppToast(
      context,
      targetActive ? '已启用 $count 条术语' : '已禁用 $count 条术语',
    );
  }

  Future<void> _batchChangeType(List<GlossaryTerm> selectedTerms) async {
    if (selectedTerms.isEmpty) return;
    final repository = ref.read(glossaryRepositoryProvider);
    var types = await repository.types(bookId: widget.bookId);
    if (!mounted) return;

    while (mounted) {
      final picked = await showDialog<({TermTypeDef? type, bool openSettings})>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('修改分类（已选 ${selectedTerms.length} 项）'),
          children: [
            for (final type in types)
              SimpleDialogOption(
                onPressed: () =>
                    Navigator.of(context).pop((type: type, openSettings: false)),
                child: ListTile(title: Text(type.label)),
              ),
            const Divider(height: 1),
            SimpleDialogOption(
              onPressed: () =>
                  Navigator.of(context).pop((type: null, openSettings: true)),
              child: ListTile(
                leading: const Icon(Icons.tune_rounded),
                title: const Text('前往类型与选项设置管理类型'),
                subtitle: Text(
                  '新增或删除自定义类型后返回',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ),
          ],
        ),
      );
      if (picked == null) return;
      if (picked.openSettings) {
        if (!mounted) return;
        await _openSettings();
        types = await repository.types(bookId: widget.bookId);
        continue;
      }
      final chosen = picked.type;
      if (chosen == null) return;
      final count = await repository.updateTypeMany(
        selectedTerms.map((term) => term.id),
        typeKey: chosen.key,
      );
      if (!mounted) return;
      _exitSelectionMode();
      showAppToast(context, '已将 $count 条术语改为「${chosen.label}」');
      return;
    }
  }

  Future<void> _batchChangeGroup(
    List<GlossaryTerm> selectedTerms,
    List<GlossaryTerm> allTerms,
  ) async {
    if (selectedTerms.isEmpty) return;
    final existingGroups = allTerms
        .map((t) => t.groupName.trim())
        .where((g) => g.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final initial = selectedTerms
        .map((t) => t.groupName.trim())
        .where((g) => g.isNotEmpty)
        .toSet();
    final controller = TextEditingController(
      text: initial.length == 1 ? initial.first : '',
    );
    final picked = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('修改分组（已选 ${selectedTerms.length} 项）'),
        content: SizedBox(
          width: 400,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller,
                decoration: const InputDecoration(
                  labelText: '分组名称',
                  hintText: '留空或点清除分组可设为未分组',
                  border: OutlineInputBorder(),
                ),
              ),
              if (existingGroups.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final name in existingGroups)
                      ActionChip(
                        label: Text(name),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => controller.text = name,
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(''),
            child: const Text('设为未分组'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(controller.text.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 300), controller.dispose);
    if (picked == null) return;
    final count = await ref.read(glossaryRepositoryProvider).updateGroupMany(
      selectedTerms.map((term) => term.id),
      groupName: picked,
    );
    if (!mounted) return;
    _exitSelectionMode();
    showAppToast(
      context,
      picked.isEmpty
          ? '已将 $count 条术语设为未分组'
          : '已将 $count 条术语移入分组「$picked」',
    );
  }

  Future<void> _openFilterSheet(
    List<GlossaryTerm> allTerms, {
    required bool hasCollection,
  }) async {
    final typeEntries = <String, String>{};
    final groups = <String>{};
    var hasUngrouped = false;
    var hasInactive = false;
    for (final term in allTerms) {
      typeEntries.putIfAbsent(term.typeKey, () => term.typeLabel);
      final cleanGroup = term.groupName.trim();
      if (cleanGroup.isEmpty) {
        hasUngrouped = true;
      } else {
        groups.add(cleanGroup);
      }
      if (!term.active) hasInactive = true;
    }
    final sortedGroups = groups.toList()..sort();

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final theme = Theme.of(sheetContext);
            void updateFilter(GlossaryViewFilter next) {
              setState(() => _filter = next);
              setSheetState(() {});
            }

            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.78,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 12, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '筛选术语',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _filter.isActive || _groupByView
                              ? () {
                                  _searchController.clear();
                                  setState(() {
                                    _groupByView = false;
                                    _filter = GlossaryViewFilter(
                                      sortOrder: _filter.sortOrder,
                                      ascending: _filter.ascending,
                                    );
                                  });
                                  setSheetState(() {});
                                }
                              : null,
                          child: const Text('重置'),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  Flexible(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('按分组折叠浏览'),
                            subtitle: const Text('仅调整术语列表查看方式，不影响翻译注入'),
                            value: _groupByView,
                            onChanged: (value) {
                              setState(() => _groupByView = value);
                              setSheetState(() {});
                            },
                          ),
                          if (hasCollection) ...[
                            const Divider(height: 20),
                            Text(
                              '适用范围',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ChoiceChip(
                                  label: const Text('全部'),
                                  selected: _filter.scope == null,
                                  onSelected: (_) => updateFilter(
                                    _filter.copyWith(clearScope: true),
                                  ),
                                ),
                                ChoiceChip(
                                  label: const Text('本合集'),
                                  selected:
                                      _filter.scope == GlossaryScope.collection,
                                  onSelected: (selected) => updateFilter(
                                    selected
                                        ? _filter.copyWith(
                                            scope: GlossaryScope.collection,
                                          )
                                        : _filter.copyWith(clearScope: true),
                                  ),
                                ),
                                ChoiceChip(
                                  label: const Text('本书'),
                                  selected: _filter.scope == GlossaryScope.book,
                                  onSelected: (selected) => updateFilter(
                                    selected
                                        ? _filter.copyWith(
                                            scope: GlossaryScope.book,
                                          )
                                        : _filter.copyWith(clearScope: true),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          if (sortedGroups.isNotEmpty || hasUngrouped) ...[
                            const Divider(height: 20),
                            Text(
                              '分组',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                ChoiceChip(
                                  label: const Text('全部'),
                                  selected: _filter.groupName == null,
                                  onSelected: (_) => updateFilter(
                                    _filter.copyWith(clearGroupName: true),
                                  ),
                                ),
                                for (final group in sortedGroups)
                                  ChoiceChip(
                                    label: Text(group),
                                    selected: _filter.groupName == group,
                                    onSelected: (selected) => updateFilter(
                                      selected
                                          ? _filter.copyWith(groupName: group)
                                          : _filter.copyWith(
                                              clearGroupName: true,
                                            ),
                                    ),
                                  ),
                                if (hasUngrouped)
                                  ChoiceChip(
                                    label: const Text('未分组'),
                                    selected: _filter.groupName ==
                                        glossaryUngroupedFilter,
                                    onSelected: (selected) => updateFilter(
                                      selected
                                          ? _filter.copyWith(
                                              groupName:
                                                  glossaryUngroupedFilter,
                                            )
                                          : _filter.copyWith(
                                              clearGroupName: true,
                                            ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                          const Divider(height: 20),
                          Text(
                            '条目模式',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ChoiceChip(
                                label: const Text('全部'),
                                selected: _filter.mode == null,
                                onSelected: (_) => updateFilter(
                                  _filter.copyWith(clearMode: true),
                                ),
                              ),
                              for (final mode in GlossaryTermMode.values)
                                ChoiceChip(
                                  label: Text(mode.label),
                                  selected: _filter.mode == mode,
                                  onSelected: (selected) => updateFilter(
                                    selected
                                        ? _filter.copyWith(mode: mode)
                                        : _filter.copyWith(clearMode: true),
                                  ),
                                ),
                            ],
                          ),
                          const Divider(height: 20),
                          Text(
                            '类型',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ChoiceChip(
                                label: const Text('全部'),
                                selected: _filter.typeKey == null,
                                onSelected: (_) => updateFilter(
                                  _filter.copyWith(clearTypeKey: true),
                                ),
                              ),
                              for (final entry in typeEntries.entries)
                                ChoiceChip(
                                  label: Text(entry.value),
                                  selected: _filter.typeKey == entry.key,
                                  onSelected: (selected) => updateFilter(
                                    selected
                                        ? _filter.copyWith(typeKey: entry.key)
                                        : _filter.copyWith(clearTypeKey: true),
                                  ),
                                ),
                            ],
                          ),
                          if (hasInactive ||
                              _filter.activeFilter !=
                                  GlossaryActiveFilter.all) ...[
                            const Divider(height: 20),
                            Text(
                              '启用状态',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                for (final state
                                    in GlossaryActiveFilter.values)
                                  ChoiceChip(
                                    label: Text(state.label),
                                    selected: _filter.activeFilter == state,
                                    onSelected: (_) => updateFilter(
                                      _filter.copyWith(activeFilter: state),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                      child: FilledButton(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        child: const Text('完成'),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildGroupedTermsList(
    ThemeData theme,
    List<GlossaryTerm> visibleTerms,
  ) {
    final grouped = <String, List<GlossaryTerm>>{};
    for (final term in visibleTerms) {
      final key = term.groupName.trim();
      (grouped[key] ??= <GlossaryTerm>[]).add(term);
    }
    final orderedKeys = grouped.keys.toList()
      ..sort((a, b) {
        if (a.isEmpty && b.isEmpty) return 0;
        if (a.isEmpty) return 1;
        if (b.isEmpty) return -1;
        return a.compareTo(b);
      });

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: orderedKeys.length,
      itemBuilder: (context, sectionIndex) {
        final key = orderedKeys[sectionIndex];
        final terms = grouped[key]!;
        final label = key.isEmpty ? '未分组' : key;
        final collapsed = _collapsedGroups.contains(key);
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                color: theme.colorScheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(10),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    setState(() {
                      if (!collapsed) {
                        _collapsedGroups.add(key);
                      } else {
                        _collapsedGroups.remove(key);
                      }
                    });
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          collapsed
                              ? Icons.chevron_right_rounded
                              : Icons.expand_more_rounded,
                          size: 20,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            label,
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          '${terms.length}',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!collapsed) ...[
                const SizedBox(height: 8),
                for (var i = 0; i < terms.length; i++) ...[
                  if (i > 0) const SizedBox(height: 8),
                  _TermCard(
                    term: terms[i],
                    selecting: _selecting,
                    selected: _selectedIds.contains(terms[i].id),
                    onTap: () {
                      if (_selecting) {
                        _toggleSelected(terms[i].id);
                      } else {
                        _edit(terms[i]);
                      }
                    },
                    onLongPress: _selecting
                        ? null
                        : () => _enterSelectionMode(terms[i].id),
                    onDelete: () => _delete(terms[i]),
                  ),
                ],
              ],
            ],
          ),
        );
      },
    );
  }

  Future<void> _batchChangeScope(List<GlossaryTerm> selectedTerms) async {
    final col = _effectiveCollection();
    if (selectedTerms.isEmpty || col.id == null) return;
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
      collectionId: col.id,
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
    final worldbookRepo = ref.read(worldbookRepositoryProvider);
    final prefsRepo = ref.read(translationPreferencesRepositoryProvider);
    final postReplaceRepo = ref.read(postReplaceRepositoryProvider);
    final defaults = await repository.getDefaults(bookId: widget.bookId);
    final col = _effectiveCollection();
    if (!mounted) return;
    final outcome = await showDialog<({
      GlossaryImportSummary? summary,
      bool settingsApplied,
      bool extrasApplied,
    })>(
      context: context,
      builder: (_) => _ImportGlossaryDialog(
        bookId: widget.bookId,
        collectionId: col.id,
        repository: repository,
        worldbookRepository: worldbookRepo,
        preferencesRepository: prefsRepo,
        postReplaceRepository: postReplaceRepo,
        defaults: defaults,
      ),
    );
    if (outcome == null || !mounted) return;
    final summary = outcome.summary;
    final extraNote = [
      if (outcome.settingsApplied) '类型与选项设置',
      if (outcome.extrasApplied) '世界书/译文替换',
    ].join('、');
    if (summary == null && extraNote.isNotEmpty) {
      showAppToast(context, '已导入$extraNote');
      return;
    }
    if (summary != null) {
      final suffix = extraNote.isEmpty ? '' : '（已同步导入$extraNote）';
      showAppToast(
        context,
        '导入完成：新增 ${summary.inserted} 条，覆盖 ${summary.overwritten} 条，跳过 ${summary.skipped} 条$suffix',
      );
    }
  }

  Future<void> _openExportDialog(
    List<GlossaryTerm> targets, {
    bool allowTemplateOnly = false,
  }) async {
    if (targets.isEmpty && !allowTemplateOnly) {
      showAppToast(context, '当前没有可导出的术语');
      return;
    }
    final repository = ref.read(glossaryRepositoryProvider);
    final worldbookRepo = ref.read(worldbookRepositoryProvider);
    final prefsRepo = ref.read(translationPreferencesRepositoryProvider);
    final postReplaceRepo = ref.read(postReplaceRepositoryProvider);
    final col = _effectiveCollection();
    await showDialog<void>(
      context: context,
      builder: (_) => _ExportGlossaryDialog(
        bookId: widget.bookId,
        bookTitle: widget.bookTitle,
        collectionId: col.id,
        terms: targets,
        repository: repository,
        worldbookRepository: worldbookRepo,
        preferencesRepository: prefsRepo,
        postReplaceRepository: postReplaceRepo,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colInfo =
        ref.watch(glossaryBookCollectionProvider(widget.bookId)).asData?.value;
    final collectionId =
        colInfo != null ? colInfo.collectionId : widget.collectionId;
    final collectionName =
        colInfo != null ? colInfo.collectionName : widget.collectionName;
    final termsAsync = ref.watch(glossaryManageTermsProvider(widget.bookId));
    final allTerms = termsAsync.asData?.value ?? const <GlossaryTerm>[];
    final visibleTerms = filterAndSortGlossaryTerms(allTerms, _filter);
    final selectedTerms = allTerms
        .where((term) => _selectedIds.contains(term.id))
        .toList(growable: false);
    final visibleIds = visibleTerms.map((term) => term.id).toSet();
    final allVisibleSelected =
        visibleIds.isNotEmpty && visibleIds.every(_selectedIds.contains);
    final theme = Theme.of(context);
    final activeTab = _tabController.index;

    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selecting) {
          _exitSelectionMode();
        }
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: _selecting && activeTab == 0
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
                    const Text('术语与译风'),
                    Text(
                      collectionName == null
                          ? widget.bookTitle
                          : '${widget.bookTitle} · $collectionName',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
                bottom: TabBar(
                  controller: _tabController,
                  tabs: const [
                    Tab(text: '术语库'),
                    Tab(text: '世界书'),
                    Tab(text: '译文替换'),
                  ],
                ),
                actions: [
                  if (activeTab == 0) ...[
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
                              allowTemplateOnly: true,
                            );
                          case 'settings':
                            _openSettings();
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
                          child: Text(
                            _filter.isActive ? '导出筛选结果 / 模板' : '批量导出 / 模板',
                          ),
                        ),
                        const PopupMenuDivider(),
                        const PopupMenuItem<String>(
                          value: 'settings',
                          child: Text('类型与选项设置'),
                        ),
                      ],
                    ),
                  ] else if (activeTab == 2) ...[
                    IconButton(
                      tooltip: '新增译文替换',
                      onPressed: () => showPostReplaceRuleEditorDialog(
                        context,
                        ref,
                        bookId: widget.bookId,
                        collectionId: collectionId,
                        collectionName: collectionName,
                      ),
                      icon: const Icon(Icons.add_rounded),
                    ),
                  ],
                ],
              ),
        body: TabBarView(
          controller: _tabController,
          children: [
            termsAsync.when(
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

                final hasCollection = collectionId != null ||
                    items.any((t) => t.scope == GlossaryScope.collection);
                return Column(
                  children: [
                    _FilterToolbar(
                      allTerms: items,
                      hasCollection: hasCollection,
                      searchController: _searchController,
                      filter: _filter,
                      groupByView: _groupByView,
                      onToggleGroupView: () =>
                          setState(() => _groupByView = !_groupByView),
                      onOpenFilterSheet: () => _openFilterSheet(
                        items,
                        hasCollection: hasCollection,
                      ),
                      onFilterChanged: (next) =>
                          setState(() => _filter = next),
                      onReset: () {
                        _searchController.clear();
                        setState(() {
                          _groupByView = false;
                          _filter = GlossaryViewFilter(
                            sortOrder: _filter.sortOrder,
                            ascending: _filter.ascending,
                          );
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
                          : _groupByView
                              ? _buildGroupedTermsList(theme, visibleTerms)
                              : ListView.separated(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 8, 16, 36),
                                  keyboardDismissBehavior:
                                      ScrollViewKeyboardDismissBehavior.onDrag,
                                  itemCount: visibleTerms.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(height: 8),
                                  itemBuilder: (context, index) {
                                    final term = visibleTerms[index];
                                    final selected =
                                        _selectedIds.contains(term.id);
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
                                          : () =>
                                              _enterSelectionMode(term.id),
                                      onDelete: () => _delete(term),
                                    );
                                  },
                                ),
                    ),
                  ],
                );
              },
            ),
            SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: WorldbookTabPanel(
                bookId: widget.bookId,
                bookTitle: widget.bookTitle,
                collectionId: collectionId,
                collectionName: collectionName,
                maxChars: fixedWorldbookMaxChars,
              ),
            ),
            PostReplaceTabPanel(
              bookId: widget.bookId,
              bookTitle: widget.bookTitle,
              collectionId: collectionId,
              collectionName: collectionName,
            ),
          ],
        ),
        bottomNavigationBar: _selecting && activeTab == 0
            ? _BatchActionBar(
                enabled: selectedTerms.isNotEmpty,
                hasCollection: collectionId != null,
                onEnable: () => _batchSetActive(selectedTerms, true),
                onDisable: () => _batchSetActive(selectedTerms, false),
                onChangeType: () => _batchChangeType(selectedTerms),
                onChangeGroup: () =>
                    _batchChangeGroup(selectedTerms, allTerms),
                onChangeScope: () => _batchChangeScope(selectedTerms),
                onExport: () => _openExportDialog(selectedTerms),
                onDelete: _batchDelete,
              )
            : null,
      ),
    );
  }
}

class _FilterToolbar extends StatelessWidget {
  const _FilterToolbar({
    required this.allTerms,
    required this.hasCollection,
    required this.searchController,
    required this.filter,
    required this.groupByView,
    required this.onToggleGroupView,
    required this.onOpenFilterSheet,
    required this.onFilterChanged,
    required this.onReset,
  });

  final List<GlossaryTerm> allTerms;
  final bool hasCollection;
  final TextEditingController searchController;
  final GlossaryViewFilter filter;
  final bool groupByView;
  final VoidCallback onToggleGroupView;
  final VoidCallback onOpenFilterSheet;
  final ValueChanged<GlossaryViewFilter> onFilterChanged;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final typeEntries = <String, String>{};
    for (final term in allTerms) {
      typeEntries.putIfAbsent(term.typeKey, () => term.typeLabel);
    }
    final activeCount = filter.activeFilterCount;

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
                    hintText: '搜索原文、译名、分组或备注',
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
              const SizedBox(width: 2),
              PopupMenuButton<GlossarySortOrder>(
                tooltip: '排序字段：${filter.sortOrder.label}',
                icon: Icon(
                  Icons.sort_rounded,
                  color: filter.sortOrder != GlossarySortOrder.updatedDesc
                      ? theme.colorScheme.primary
                      : null,
                ),
                initialValue: filter.sortOrder,
                onSelected: (order) => onFilterChanged(
                  filter.copyWith(
                    sortOrder: order,
                    ascending: order.defaultAscending,
                  ),
                ),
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
              IconButton(
                tooltip: filter.ascending ? '当前：升序（点击切换降序）' : '当前：降序（点击切换升序）',
                visualDensity: VisualDensity.compact,
                onPressed: () => onFilterChanged(
                  filter.copyWith(ascending: !filter.ascending),
                ),
                icon: Icon(
                  filter.ascending
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded,
                  size: 20,
                  color: filter.ascending != filter.sortOrder.defaultAscending
                      ? theme.colorScheme.primary
                      : null,
                ),
              ),
              IconButton(
                tooltip: groupByView ? '切换为平铺列表' : '按分组折叠浏览',
                visualDensity: VisualDensity.compact,
                onPressed: onToggleGroupView,
                icon: Icon(
                  groupByView
                      ? Icons.view_agenda_rounded
                      : Icons.view_agenda_outlined,
                  size: 20,
                  color: groupByView ? theme.colorScheme.primary : null,
                ),
              ),
              IconButton(
                tooltip: '筛选条件',
                visualDensity: VisualDensity.compact,
                onPressed: onOpenFilterSheet,
                icon: activeCount > 0
                    ? Badge.count(
                        count: activeCount,
                        child: Icon(
                          Icons.tune_rounded,
                          size: 20,
                          color: theme.colorScheme.primary,
                        ),
                      )
                    : const Icon(Icons.tune_rounded, size: 20),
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
                  selected: filter.typeKey == null &&
                      filter.scope == null &&
                      filter.groupName == null &&
                      filter.mode == null &&
                      filter.activeFilter == GlossaryActiveFilter.all,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => onFilterChanged(
                    filter.copyWith(
                      clearTypeKey: true,
                      clearScope: true,
                      clearGroupName: true,
                      clearMode: true,
                      activeFilter: GlossaryActiveFilter.all,
                    ),
                  ),
                ),
                if (hasCollection) ...[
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
                ],
                if (filter.groupName != null) ...[
                  const SizedBox(width: 6),
                  InputChip(
                    label: Text(
                      '分组：${filter.groupName == glossaryUngroupedFilter ? '未分组' : filter.groupName!}',
                    ),
                    selected: true,
                    visualDensity: VisualDensity.compact,
                    onDeleted: () => onFilterChanged(
                      filter.copyWith(clearGroupName: true),
                    ),
                  ),
                ],
                if (filter.mode != null) ...[
                  const SizedBox(width: 6),
                  InputChip(
                    label: Text('模式：${filter.mode!.label}'),
                    selected: true,
                    visualDensity: VisualDensity.compact,
                    onDeleted: () => onFilterChanged(
                      filter.copyWith(clearMode: true),
                    ),
                  ),
                ],
                if (filter.typeKey != null) ...[
                  const SizedBox(width: 6),
                  InputChip(
                    label: Text(
                      '类型：${typeEntries[filter.typeKey] ?? filter.typeKey!}',
                    ),
                    selected: true,
                    visualDensity: VisualDensity.compact,
                    onDeleted: () => onFilterChanged(
                      filter.copyWith(clearTypeKey: true),
                    ),
                  ),
                ],
                if (filter.activeFilter != GlossaryActiveFilter.all) ...[
                  const SizedBox(width: 6),
                  InputChip(
                    label: Text(filter.activeFilter.label),
                    selected: true,
                    visualDensity: VisualDensity.compact,
                    onDeleted: () => onFilterChanged(
                      filter.copyWith(activeFilter: GlossaryActiveFilter.all),
                    ),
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
    final mutedAlpha = term.active ? 1.0 : 0.52;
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
                            label: Text(term.scopeLabel),
                          ),
                          if (term.isGuidance)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              backgroundColor:
                                  theme.colorScheme.secondaryContainer,
                              label: Text(
                                '译法建议',
                                style: TextStyle(
                                  color: theme.colorScheme.onSecondaryContainer,
                                ),
                              ),
                            )
                          else
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(term.typeLabel),
                            ),
                          if (term.groupName.trim().isNotEmpty)
                            Chip(
                              visualDensity: VisualDensity.compact,
                              label: Text(term.groupName.trim()),
                            ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      if (term.isGuidance) ...[
                        Text(
                          term.source,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          term.target,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ] else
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
                      if (term.sourceAliases.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          '译名变体：${term.sourceAliases.join(' / ')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                      if (!term.isGuidance && term.note.trim().isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          term.note,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                      if (!term.isGuidance &&
                          term.attributeSummary.isNotEmpty) ...[
                        const SizedBox(height: 3),
                        Text(
                          term.attributeSummary,
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                      if (!term.isGuidance && term.variants.isNotEmpty) ...[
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
    required this.onEnable,
    required this.onDisable,
    required this.onChangeType,
    required this.onChangeGroup,
    required this.onChangeScope,
    required this.onExport,
    required this.onDelete,
  });

  final bool enabled;
  final bool hasCollection;
  final VoidCallback onEnable;
  final VoidCallback onDisable;
  final VoidCallback onChangeType;
  final VoidCallback onChangeGroup;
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
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _BatchActionButton(
                icon: Icons.check_circle_outline_rounded,
                label: '启用',
                onPressed: enabled ? onEnable : null,
              ),
              _BatchActionButton(
                icon: Icons.pause_circle_outline_rounded,
                label: '禁用',
                onPressed: enabled ? onDisable : null,
              ),
              _BatchActionButton(
                icon: Icons.category_outlined,
                label: '分类',
                onPressed: enabled ? onChangeType : null,
              ),
              _BatchActionButton(
                icon: Icons.folder_outlined,
                label: '分组',
                onPressed: enabled ? onChangeGroup : null,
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
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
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
    required this.worldbookRepository,
    required this.preferencesRepository,
    required this.postReplaceRepository,
    required this.defaults,
  });

  final String bookId;
  final String? collectionId;
  final GlossaryRepository repository;
  final WorldbookRepository worldbookRepository;
  final TranslationPreferencesRepository preferencesRepository;
  final PostReplaceRepository postReplaceRepository;
  final GlossaryDefaults defaults;

  @override
  State<_ImportGlossaryDialog> createState() => _ImportGlossaryDialogState();
}

class _ImportGlossaryDialogState extends State<_ImportGlossaryDialog> {
  final TextEditingController _input = TextEditingController();
  late GlossaryScope _defaultScope =
      widget.collectionId != null &&
              widget.defaults.scope == GlossaryScope.collection
          ? GlossaryScope.collection
          : GlossaryScope.book;
  GlossaryImportConflictPolicy _policy = GlossaryImportConflictPolicy.skip;
  bool _applySettings = true;
  bool _applyExtras = true;
  String? _fileName;
  Uint8List? _xlsxBytes;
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
        allowedExtensions: const <String>['xlsx', 'csv', 'txt'],
      );
      if (picked == null) return;
      final bytes = picked.path != null
          ? await File(picked.path!).readAsBytes()
          : await picked.readAsBytes();
      final isXlsx = picked.name.toLowerCase().endsWith('.xlsx');
      if (!mounted) return;
      if (isXlsx) {
        setState(() {
          _fileName = picked.name;
          _xlsxBytes = bytes;
          _input.clear();
        });
      } else {
        final text = utf8.decode(bytes, allowMalformed: true);
        setState(() {
          _fileName = picked.name;
          _xlsxBytes = null;
          _input.text = text;
        });
      }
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
      _xlsxBytes = null;
      _input.text = text;
    });
  }

  Future<void> _applyImportedExtras(GlossaryExtrasSnapshot extras) async {
    final wb = extras.worldbook;
    if (wb != null) {
      await widget.worldbookRepository.setEnabledForBook(
        widget.bookId,
        wb.enabledForBook,
      );
      if (wb.bookText.trim().isNotEmpty) {
        await widget.worldbookRepository.saveBookText(
          widget.bookId,
          wb.bookText,
        );
      }
      if (wb.collectionText.trim().isNotEmpty) {
        if (widget.collectionId != null) {
          await widget.worldbookRepository.saveCollectionText(
            widget.collectionId!,
            wb.collectionText,
          );
        } else if (wb.bookText.trim().isEmpty) {
          await widget.worldbookRepository.saveBookText(
            widget.bookId,
            wb.collectionText,
          );
        }
      }
    }

    if (extras.preferences.isNotEmpty) {
      final current = await widget.preferencesRepository.loadForBook(
        widget.bookId,
        collectionId: widget.collectionId,
      );
      final existingByScope = <TranslationPreferenceScope, List<TranslationPreferenceItem>>{
        TranslationPreferenceScope.global: current.global,
        TranslationPreferenceScope.collection: current.collection,
        TranslationPreferenceScope.book: current.book,
      };
      for (final pref in extras.preferences) {
        final effectiveScope =
            (pref.scope == TranslationPreferenceScope.collection &&
                    widget.collectionId == null)
                ? TranslationPreferenceScope.book
                : pref.scope;
        final existingList =
            existingByScope[effectiveScope] ?? const <TranslationPreferenceItem>[];
        final existing = existingList
            .where((item) => item.text.trim() == pref.text.trim())
            .firstOrNull;
        if (existing != null) {
          if (existing.enabled != pref.enabled) {
            await widget.preferencesRepository.toggleItem(
              scope: effectiveScope,
              id: existing.id,
              enabled: pref.enabled,
              bookId: widget.bookId,
              collectionId: widget.collectionId,
            );
          }
        } else {
          final created = await widget.preferencesRepository.upsertItem(
            scope: effectiveScope,
            text: pref.text,
            enabled: pref.enabled,
            bookId: widget.bookId,
            collectionId: widget.collectionId,
          );
          if (created != null) {
            existingByScope[effectiveScope] = [
              ...existingList,
              created,
            ];
          }
        }
      }
    }

    if (extras.collectionExcludeSourceWords.isNotEmpty) {
      final scope = widget.collectionId != null
          ? PostReplaceScope.collection
          : PostReplaceScope.book;
      final current = await widget.postReplaceRepository.loadForBook(
        widget.bookId,
        collectionId: widget.collectionId,
      );
      final existing = scope == PostReplaceScope.collection
          ? current.collection.excludeSourceWords
          : current.book.excludeSourceWords;
      await widget.postReplaceRepository.setExcludeSourceWords(
        scope: scope,
        words: <String>[...existing, ...extras.collectionExcludeSourceWords],
        bookId: widget.bookId,
        collectionId: widget.collectionId,
      );
    }
    if (extras.bookExcludeSourceWords.isNotEmpty) {
      final current = await widget.postReplaceRepository.loadForBook(
        widget.bookId,
        collectionId: widget.collectionId,
      );
      await widget.postReplaceRepository.setExcludeSourceWords(
        scope: PostReplaceScope.book,
        words: <String>[
          ...current.book.excludeSourceWords,
          ...extras.bookExcludeSourceWords,
        ],
        bookId: widget.bookId,
        collectionId: widget.collectionId,
      );
    }
    if (extras.collectionSubjectPack != null &&
        extras.collectionSubjectPack!.isConfigured) {
      final scope = widget.collectionId != null
          ? PostReplaceScope.collection
          : PostReplaceScope.book;
      await widget.postReplaceRepository.saveSubjectPack(
        scope: scope,
        pack: extras.collectionSubjectPack,
        bookId: widget.bookId,
        collectionId: widget.collectionId,
      );
    }
    if (extras.bookSubjectPack != null &&
        extras.bookSubjectPack!.isConfigured) {
      await widget.postReplaceRepository.saveSubjectPack(
        scope: PostReplaceScope.book,
        pack: extras.bookSubjectPack,
        bookId: widget.bookId,
        collectionId: widget.collectionId,
      );
    }
    for (final rule in extras.postReplaceRules) {
      final effectiveScope =
          (rule.scope == PostReplaceScope.collection &&
                  widget.collectionId == null)
              ? PostReplaceScope.book
              : rule.scope;
      await widget.postReplaceRepository.upsertRule(
        scope: effectiveScope,
        from: rule.from,
        to: rule.to,
        enabled: rule.enabled,
        bookId: widget.bookId,
        collectionId: widget.collectionId,
      );
    }
  }

  Future<void> _submit(GlossaryParseResult parsed) async {
    final hasSettings = _applySettings && parsed.settings != null;
    final hasExtras =
        _applyExtras && (parsed.extras?.hasAnyContent ?? false);
    if ((parsed.entries.isEmpty && !hasSettings && !hasExtras) || _importing) {
      return;
    }
    setState(() => _importing = true);
    try {
      var settingsApplied = false;
      if (hasSettings) {
        await widget.repository.applyBookSettings(
          widget.bookId,
          parsed.settings!,
        );
        settingsApplied = true;
      }
      var extrasApplied = false;
      if (hasExtras) {
        await _applyImportedExtras(parsed.extras!);
        extrasApplied = true;
      }
      GlossaryImportSummary? summary;
      if (parsed.entries.isNotEmpty) {
        summary = await widget.repository.importDrafts(
          bookId: widget.bookId,
          collectionId: widget.collectionId,
          entries: parsed.entries,
          defaultScope: _defaultScope,
          conflictPolicy: _policy,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop((
        summary: summary,
        settingsApplied: settingsApplied,
        extrasApplied: extrasApplied,
      ));
    } catch (error) {
      if (!mounted) return;
      setState(() => _importing = false);
      showAppToast(context, '导入失败：$error');
    }
  }

  GlossaryParseResult _currentParsed() {
    if (_xlsxBytes != null) {
      return parseGlossaryXlsx(
        _xlsxBytes!,
        defaultScope: _defaultScope,
        defaultCaseSensitive: widget.defaults.caseSensitive,
      );
    }
    return parseGlossaryImport(
      _input.text,
      defaultScope: _defaultScope,
      defaultCaseSensitive: widget.defaults.caseSensitive,
    );
  }

  @override
  Widget build(BuildContext context) {
    final parsed = _currentParsed();
    final theme = Theme.of(context);
    final hasCollection = widget.collectionId != null;
    final hasExtras = parsed.extras?.hasAnyContent ?? false;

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
                    label: const Text('选择文件（XLSX / CSV）'),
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
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '已加载：$_fileName',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                    if (_xlsxBytes != null)
                      TextButton(
                        onPressed: () => setState(() {
                          _fileName = null;
                          _xlsxBytes = null;
                        }),
                        child: const Text('清除'),
                      ),
                  ],
                ),
              ],
              if (_xlsxBytes == null) ...[
                const SizedBox(height: 10),
                TextField(
                  controller: _input,
                  minLines: 4,
                  maxLines: 7,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText:
                        '支持 XLSX / CSV（中英文表头兼容），或每行一条（如 Arya -> 艾莉亚 / 原文\\t译名）',
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                (_xlsxBytes == null && _input.text.trim().isEmpty)
                    ? '支持选择 XLSX / CSV 文件或直接粘贴 CSV / 文本内容。'
                    : parsed.warnings.isNotEmpty
                        ? parsed.warnings.first
                        : '已识别 ${parsed.entries.length} 条术语'
                            '${parsed.settings != null ? '、含类型设置' : ''}'
                            '${hasExtras ? '、含世界书/偏好(${parsed.extras?.preferences.length ?? 0}条)' : ''}'
                            '（格式：${parsed.formatLabel}'
                            '${parsed.skippedLines > 0 ? '，跳过 ${parsed.skippedLines} 行' : ''}）',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: parsed.warnings.isNotEmpty
                      ? theme.colorScheme.error
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (parsed.settings != null) ...[
                const SizedBox(height: 6),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _applySettings,
                  onChanged: (value) =>
                      setState(() => _applySettings = value ?? true),
                  title: const Text('同时导入文件中的类型与选项设置'),
                  subtitle: Text(
                    '包含自定义类型、附加选项默认值与新建默认值',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
              if (hasExtras) ...[
                const SizedBox(height: 2),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _applyExtras,
                  onChanged: (value) =>
                      setState(() => _applyExtras = value ?? true),
                  title: const Text('同时导入世界书与译文替换'),
                  subtitle: Text(
                    '覆盖本书/本合集世界书并导入译文替换规则（兼容旧版偏好）',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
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
          onPressed: (_importing ||
                  (parsed.entries.isEmpty &&
                      !(_applySettings && parsed.settings != null) &&
                      !(_applyExtras && hasExtras)))
              ? null
              : () => _submit(parsed),
          child: Text(
            _importing
                ? '导入中…'
                : parsed.entries.isEmpty && (parsed.settings != null || hasExtras)
                    ? '导入配置/世界书'
                    : '导入 ${parsed.entries.length} 条',
          ),
        ),
      ],
    );
  }
}

class _ExportGlossaryDialog extends StatefulWidget {
  const _ExportGlossaryDialog({
    required this.bookId,
    required this.bookTitle,
    required this.collectionId,
    required this.terms,
    required this.repository,
    required this.worldbookRepository,
    required this.preferencesRepository,
    required this.postReplaceRepository,
  });

  final String bookId;
  final String bookTitle;
  final String? collectionId;
  final List<GlossaryTerm> terms;
  final GlossaryRepository repository;
  final WorldbookRepository worldbookRepository;
  final TranslationPreferencesRepository preferencesRepository;
  final PostReplaceRepository postReplaceRepository;

  @override
  State<_ExportGlossaryDialog> createState() => _ExportGlossaryDialogState();
}

class _ExportGlossaryDialogState extends State<_ExportGlossaryDialog> {
  String _format = 'xlsx';
  bool _includeExtras = true;
  bool _saving = false;

  Future<({GlossaryBookSettingsSnapshot settings, GlossaryExtrasSnapshot? extras})>
      _loadExportPayload() async {
    final settings = await widget.repository.exportBookSettings(widget.bookId);
    if (!_includeExtras) {
      return (settings: settings, extras: null);
    }
    final wb = await widget.worldbookRepository.loadForBook(
      widget.bookId,
      collectionId: widget.collectionId,
    );
    final prefsData = await widget.preferencesRepository.loadForBook(
      widget.bookId,
      collectionId: widget.collectionId,
    );
    final prefRecords = <GlossaryPreferenceRecord>[
      for (final item in prefsData.global)
        GlossaryPreferenceRecord(
          scope: TranslationPreferenceScope.global,
          enabled: item.enabled,
          text: item.text,
        ),
      for (final item in prefsData.collection)
        GlossaryPreferenceRecord(
          scope: TranslationPreferenceScope.collection,
          enabled: item.enabled,
          text: item.text,
        ),
      for (final item in prefsData.book)
        GlossaryPreferenceRecord(
          scope: TranslationPreferenceScope.book,
          enabled: item.enabled,
          text: item.text,
        ),
    ];
    final postReplace = await widget.postReplaceRepository.loadForBook(
      widget.bookId,
      collectionId: widget.collectionId,
    );
    final extras = GlossaryExtrasSnapshot(
      worldbook: wb,
      preferences: prefRecords,
      postReplaceRules: <PostReplaceRule>[
        ...postReplace.collection.rules,
        ...postReplace.book.rules,
      ],
      collectionExcludeSourceWords: postReplace.collection.excludeSourceWords,
      bookExcludeSourceWords: postReplace.book.excludeSourceWords,
      collectionSubjectPack: postReplace.collection.subjectPack,
      bookSubjectPack: postReplace.book.subjectPack,
    );
    return (
      settings: settings,
      extras: extras.hasAnyContent ? extras : null,
    );
  }

  Future<void> _copyCsvToClipboard() async {
    if (widget.terms.isEmpty || _saving) return;
    setState(() => _saving = true);
    try {
      final payload = await _loadExportPayload();
      final content = encodeGlossaryCsv(
        widget.terms,
        settings: payload.settings,
        extras: payload.extras,
      );
      await Clipboard.setData(ClipboardData(text: content));
      if (!mounted) return;
      Navigator.of(context).pop();
      showAppToast(context, '已复制 ${widget.terms.length} 条术语（CSV）');
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppToast(context, '复制失败：$error');
    }
  }

  Future<void> _saveToFile({required bool templateOnly}) async {
    if (_saving) return;
    if (!templateOnly && widget.terms.isEmpty) return;
    setState(() => _saving = true);
    try {
      final payload = await _loadExportPayload();
      final now = DateTime.now();
      final dateTag =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final safeTitle = widget.bookTitle
          .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final prefix = safeTitle.isEmpty ? 'glossary' : safeTitle;
      final ext = templateOnly ? 'xlsx' : _format;
      final fileName = templateOnly
          ? '${prefix}_glossary_template_$dateTag.xlsx'
          : '${prefix}_glossary_$dateTag.$ext';
      final bytes = templateOnly
          ? encodeGlossaryXlsxTemplate(
              settings: payload.settings,
              extras: payload.extras,
            )
          : (ext == 'xlsx'
              ? encodeGlossaryXlsx(
                  widget.terms,
                  settings: payload.settings,
                  extras: payload.extras,
                )
              : Uint8List.fromList(
                  utf8.encode(
                    encodeGlossaryCsv(
                      widget.terms,
                      settings: payload.settings,
                      extras: payload.extras,
                    ),
                  ),
                ));
      final mimeType = ext == 'xlsx'
          ? 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'
          : 'text/csv';
      final savedUri = await FilePicker.saveFile(
        dialogTitle: templateOnly ? '保存术语库模板' : '导出术语库',
        fileName: fileName,
        bytes: bytes,
        mimeType: mimeType,
      );
      if (!mounted) return;
      if (savedUri == null) {
        setState(() => _saving = false);
        return;
      }
      Navigator.of(context).pop();
      showAppToast(
        context,
        templateOnly ? '已保存中文双表导入模板' : '已导出 ${widget.terms.length} 条术语',
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppToast(context, '导出失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasTerms = widget.terms.isNotEmpty;
    return AlertDialog(
      title: const Text('批量导出术语与设定'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              hasTerms
                  ? '共 ${widget.terms.length} 条术语（XLSX 采用中文表头并附「世界书与译文替换」工作表）'
                  : '当前暂无术语，可先保存中文双表 XLSX 模板按格式填写后导入',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _includeExtras,
              onChanged: _saving
                  ? null
                  : (v) => setState(() => _includeExtras = v ?? true),
              title: const Text('同时导出世界书与译文替换'),
              subtitle: Text(
                '含本书/合集世界书、译文替换规则及排除词',
                style: theme.textTheme.bodySmall,
              ),
            ),
            const SizedBox(height: 8),
            AppSegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'xlsx', label: Text('XLSX（双表中文）')),
                ButtonSegment(value: 'csv', label: Text('CSV（兼容表格）')),
              ],
              selected: {_format},
              onSelectionChanged: (values) =>
                  setState(() => _format = values.first),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (_format == 'xlsx')
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _saving
                          ? null
                          : () => _saveToFile(templateOnly: true),
                      icon: const Icon(Icons.description_outlined, size: 18),
                      label: const Text('保存模板'),
                    ),
                  )
                else
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed:
                          (_saving || !hasTerms) ? null : _copyCsvToClipboard,
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: const Text('复制'),
                    ),
                  ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: (_saving || !hasTerms)
                        ? null
                        : () => _saveToFile(templateOnly: false),
                    icon: const Icon(Icons.save_alt_rounded, size: 18),
                    label: const Text('保存'),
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
