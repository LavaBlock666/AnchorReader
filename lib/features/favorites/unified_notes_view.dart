import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/widgets/app_toast.dart';
import '../../data/repositories/note_repository.dart';
import '../../domain/notes/unified_note.dart';
import 'word_note_page.dart';

class UnifiedNotesView extends ConsumerStatefulWidget {
  const UnifiedNotesView({
    super.key,
    this.noteRepository,
    this.bookId,
  });

  final NoteRepository? noteRepository;
  final String? bookId;

  @override
  ConsumerState<UnifiedNotesView> createState() => _UnifiedNotesViewState();
}

enum _StudyNoteSortField { time, title }

class _UnifiedNotesViewState extends ConsumerState<UnifiedNotesView> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  NoteKind? _kindFilter;
  _StudyNoteSortField _sortField = _StudyNoteSortField.time;
  bool _sortDescending = true;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  NoteRepository _repo() =>
      widget.noteRepository ?? ref.read(noteRepositoryProvider);

  Future<void> _editNote(UnifiedNote note) async {
    final result = await Navigator.of(context).push<WordNoteEditResult>(
      MaterialPageRoute<WordNoteEditResult>(
        builder: (_) => WordNotePage(
          word: note.targetText,
          initialNote: note.content,
          initialTimestamp: note.updatedAt,
          returnDetailedResult: true,
        ),
      ),
    );
    if (result == null || !mounted) return;
    await _repo().saveById(
      note.id,
      result.text,
      updatedAt: result.timestamp,
    );
    if (!mounted) return;
    showAppToast(context, result.text.trim().isEmpty ? '已清空笔记' : '笔记已保存');
  }

  Future<void> _deleteNote(UnifiedNote note) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除笔记'),
        content: Text('确定删除「${note.targetText}」的笔记吗？'),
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
    await _repo().deleteById(note.id);
    if (!mounted) return;
    showAppToast(context, '已删除笔记');
  }

  String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  void _selectSort(_StudyNoteSortField field) {
    setState(() {
      if (_sortField == field) {
        _sortDescending = !_sortDescending;
      } else {
        _sortField = field;
        _sortDescending = field == _StudyNoteSortField.time;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final notesAsync = ref.watch(unifiedNotesProvider);
    final policy =
        ref.watch(noteDeletePolicyProvider).asData?.value ??
        NoteDeletePolicy.keep;
    final theme = Theme.of(context);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    hintText: '搜索词条或笔记内容',
                    border: const OutlineInputBorder(),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            tooltip: '清空搜索',
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: const Icon(Icons.clear_rounded, size: 18),
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              PopupMenuButton<NoteDeletePolicy>(
                tooltip: '删除术语/收藏时的笔记策略',
                icon: const Icon(Icons.tune_rounded),
                initialValue: policy,
                onSelected: (next) async {
                  await _repo().setDeletePolicy(next);
                  if (!context.mounted) return;
                  showAppToast(context, '已切换：${next.label}');
                },
                itemBuilder: (_) => [
                  for (final option in NoteDeletePolicy.values)
                    PopupMenuItem<NoteDeletePolicy>(
                      value: option,
                      child: Row(
                        children: [
                          if (policy == option)
                            Icon(
                              Icons.check_rounded,
                              size: 18,
                              color: theme.colorScheme.primary,
                            )
                          else
                            const SizedBox(width: 18),
                          const SizedBox(width: 8),
                          Text('删除条目时：${option.label}'),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        SizedBox(
          height: 38,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            children: [
              ChoiceChip(
                label: const Text('全部'),
                selected: _kindFilter == null,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => setState(() => _kindFilter = null),
              ),
              for (final kind in NoteKind.values) ...[
                const SizedBox(width: 6),
                ChoiceChip(
                  label: Text(kind.label),
                  selected: _kindFilter == kind,
                  visualDensity: VisualDensity.compact,
                  onSelected: (selected) =>
                      setState(() => _kindFilter = selected ? kind : null),
                ),
              ],
              const SizedBox(width: 10),
              ChoiceChip(
                label: Text(
                  _sortField == _StudyNoteSortField.time
                      ? '时间${_sortDescending ? '↓' : '↑'}'
                      : '时间',
                ),
                selected: _sortField == _StudyNoteSortField.time,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => _selectSort(_StudyNoteSortField.time),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                label: Text(
                  _sortField == _StudyNoteSortField.title
                      ? '词条${_sortDescending ? '↓' : '↑'}'
                      : '词条',
                ),
                selected: _sortField == _StudyNoteSortField.title,
                visualDensity: VisualDensity.compact,
                onSelected: (_) => _selectSort(_StudyNoteSortField.title),
              ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Expanded(
          child: notesAsync.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (error, _) => Center(child: Text('读取笔记失败：$error')),
            data: (allNotes) {
              final filtered = allNotes.where((note) {
                if (widget.bookId != null &&
                    note.bookId != null &&
                    note.bookId != widget.bookId) {
                  return false;
                }
                if (_kindFilter != null && note.kind != _kindFilter) {
                  return false;
                }
                if (_query.isNotEmpty) {
                  final matchText =
                      note.targetText.toLowerCase().contains(_query);
                  final matchBody = note.content.toLowerCase().contains(_query);
                  if (!matchText && !matchBody) return false;
                }
                return true;
              }).toList();

              filtered.sort((a, b) {
                int cmp;
                switch (_sortField) {
                  case _StudyNoteSortField.time:
                    cmp = a.updatedAt.compareTo(b.updatedAt);
                    if (cmp == 0) {
                      cmp = a.targetText
                          .toLowerCase()
                          .compareTo(b.targetText.toLowerCase());
                    }
                  case _StudyNoteSortField.title:
                    cmp = a.targetText
                        .toLowerCase()
                        .compareTo(b.targetText.toLowerCase());
                    if (cmp == 0) {
                      cmp = a.updatedAt.compareTo(b.updatedAt);
                    }
                }
                return _sortDescending ? -cmp : cmp;
              });

              if (filtered.isEmpty) {
                return Center(
                  child: Text(
                    allNotes.isEmpty ? '暂无笔记' : '没有匹配的笔记',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                );
              }

              return ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 36),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: filtered.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final note = filtered[index];
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _editNote(note),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Chip(
                                        visualDensity: VisualDensity.compact,
                                        label: Text(note.kind.label),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          note.targetText,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    note.content,
                                    maxLines: 3,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _formatDate(note.updatedAt),
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '删除',
                              onPressed: () => _deleteNote(note),
                              icon: const Icon(Icons.delete_outline_rounded),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
