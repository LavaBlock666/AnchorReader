import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/widgets/app_toast.dart';
import '../../domain/translation/worldbook_config.dart';

class WorldbookTabPanel extends ConsumerStatefulWidget {
  const WorldbookTabPanel({
    super.key,
    required this.bookId,
    required this.bookTitle,
    this.collectionId,
    this.collectionName,
    this.maxChars = fixedWorldbookMaxChars,
    this.showTitleHeader = false,
    this.onCancel,
    this.onSaved,
  });

  final String bookId;
  final String bookTitle;
  final String? collectionId;
  final String? collectionName;
  final int maxChars;
  final bool showTitleHeader;
  final VoidCallback? onCancel;
  final VoidCallback? onSaved;

  @override
  ConsumerState<WorldbookTabPanel> createState() => _WorldbookTabPanelState();
}

class _WorldbookTabPanelState extends ConsumerState<WorldbookTabPanel> {
  final _bookController = TextEditingController();
  final _collectionController = TextEditingController();
  bool _enabled = true;
  bool _initialEnabled = true;
  String _initialBookText = '';
  String _initialCollectionText = '';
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
      _initialEnabled = data.enabledForBook;
      _initialBookText = data.bookText;
      _initialCollectionText = data.collectionText;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _bookController.dispose();
    _collectionController.dispose();
    super.dispose();
  }

  bool get _hasChanges =>
      _enabled != _initialEnabled ||
      _bookController.text.trim() != _initialBookText.trim() ||
      _collectionController.text.trim() != _initialCollectionText.trim();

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
      if (!mounted) return;
      setState(() {
        _initialEnabled = _enabled;
        _initialBookText = _bookController.text.trim();
        _initialCollectionText = _collectionController.text.trim();
      });
      if (widget.onSaved != null) {
        widget.onSaved!();
      } else {
        showAppToast(context, '世界书已保存，后续翻译生效。');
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
    final budget = widget.maxChars.clamp(1, fixedWorldbookMaxChars);
    final totalChars = _combinedCharCount;
    final overBudget = totalChars > budget;

    if (_loading) {
      return const SizedBox(
        height: 180,
        child: Center(child: CircularProgressIndicator()),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.showTitleHeader) ...[
          Text(
            '世界书（${widget.bookTitle}）',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
        ],
        Text(
          '简短背景设定（时代、人称习惯、关系与语境），非空时置于提示词【背景信息】顶部；留空则完全不注入。',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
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
              labelText: '合集世界书（${_resolvedCollectionName ?? '所属合集'}）',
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
                    : '当前合计 $totalChars / $budget 字${_hasChanges ? ' · 有未保存更改' : ''}',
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
            if (widget.onCancel != null) ...[
              TextButton(
                onPressed: _saving ? null : widget.onCancel,
                child: const Text('取消'),
              ),
              const SizedBox(width: 8),
            ],
            FilledButton(
              onPressed: _saving || (!_hasChanges && widget.onSaved == null)
                  ? null
                  : _save,
              child: _saving
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('保存'),
            ),
          ],
        ),
      ],
    );
  }
}
