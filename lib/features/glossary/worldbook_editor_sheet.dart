import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../domain/translation/worldbook_config.dart';

Future<void> showWorldbookEditorSheet(
  BuildContext context, {
  required String bookId,
  required String bookTitle,
  String? collectionId,
  String? collectionName,
  int maxChars = defaultWorldbookMaxChars,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (ctx) => WorldbookEditorSheet(
      bookId: bookId,
      bookTitle: bookTitle,
      collectionId: collectionId,
      collectionName: collectionName,
      maxChars: maxChars,
    ),
  );
}

class WorldbookEditorSheet extends ConsumerStatefulWidget {
  const WorldbookEditorSheet({
    super.key,
    required this.bookId,
    required this.bookTitle,
    this.collectionId,
    this.collectionName,
    this.maxChars = defaultWorldbookMaxChars,
  });

  final String bookId;
  final String bookTitle;
  final String? collectionId;
  final String? collectionName;
  final int maxChars;

  @override
  ConsumerState<WorldbookEditorSheet> createState() =>
      _WorldbookEditorSheetState();
}

class _WorldbookEditorSheetState extends ConsumerState<WorldbookEditorSheet> {
  final _bookController = TextEditingController();
  final _collectionController = TextEditingController();
  bool _enabled = true;
  bool _loading = true;
  bool _saving = false;
  String? _resolvedCollectionId;
  String? _resolvedCollectionName;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repo = ref.read(worldbookRepositoryProvider);
    final bookRepo = ref.read(bookRepositoryProvider);
    var colId = widget.collectionId;
    var colName = widget.collectionName;
    if (colId == null || colName == null) {
      final shelfBook = await bookRepo.findBook(widget.bookId);
      colId ??= shelfBook?.collectionId;
      colName ??= shelfBook?.collectionName;
    }
    final data = await repo.loadForBook(
      widget.bookId,
      collectionId: colId,
    );
    if (!mounted) return;
    _bookController.text = data.bookText;
    _collectionController.text = data.collectionText;
    setState(() {
      _resolvedCollectionId = colId;
      _resolvedCollectionName = colName;
      _enabled = data.enabledForBook;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _bookController.dispose();
    _collectionController.dispose();
    super.dispose();
  }

  int get _combinedCharCount {
    final col = _collectionController.text.trim();
    final book = _bookController.text.trim();
    if (col.isEmpty && book.isEmpty) return 0;
    if (col.isEmpty) return book.characters.length;
    if (book.isEmpty) return col.characters.length;
    return '$col\n\n$book'.characters.length;
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final repo = ref.read(worldbookRepositoryProvider);
      await repo.setEnabledForBook(widget.bookId, _enabled);
      await repo.saveBookText(widget.bookId, _bookController.text);
      if (_resolvedCollectionId != null) {
        await repo.saveCollectionText(
          _resolvedCollectionId!,
          _collectionController.text,
        );
      }
      if (mounted) {
        Navigator.of(context).pop();
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final budget = widget.maxChars.clamp(
      minWorldbookMaxChars,
      maxWorldbookMaxChars,
    );
    final totalChars = _combinedCharCount;
    final overBudget = totalChars > budget;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 16 + bottomInset),
      child: _loading
          ? const SizedBox(
              height: 180,
              child: Center(child: CircularProgressIndicator()),
            )
          : SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '世界书（${widget.bookTitle}）',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '简短背景设定（时代、人称习惯、关系与语境），固定置于翻译提示词顶部。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('为本书启用世界书'),
                    value: _enabled,
                    onChanged: (v) => setState(() => _enabled = v),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _bookController,
                    maxLines: 5,
                    minLines: 3,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: '本书世界书',
                      hintText: '例如：第一人称视角；四族猫群设定；对话语气口语自然。',
                      border: OutlineInputBorder(),
                      alignLabelWithHint: true,
                    ),
                  ),
                  if (_resolvedCollectionId != null) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _collectionController,
                      maxLines: 4,
                      minLines: 2,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText:
                            '合集世界书（${_resolvedCollectionName ?? '所属合集'}）',
                        hintText: '合集内全部书籍共享设定',
                        helperText: '注入顺序：合集世界书在前，本书世界书在后',
                        border: const OutlineInputBorder(),
                        alignLabelWithHint: true,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          overBudget
                              ? '当前合计 $totalChars / $budget 字（超出部分将在翻译时截断）'
                              : '当前合计 $totalChars / $budget 字',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: overBudget
                                ? theme.colorScheme.error
                                : theme.colorScheme.onSurfaceVariant,
                            fontWeight: overBudget ? FontWeight.w600 : null,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed:
                            _saving ? null : () => Navigator.of(context).pop(),
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _saving ? null : _save,
                        child: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('保存'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
