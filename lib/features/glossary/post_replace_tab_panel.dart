import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/widgets/app_segmented_button.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/keyboard_inset_padding.dart';
import '../../domain/translation/post_replace_rules.dart';

Future<void> showPostReplaceRuleEditorDialog(
  BuildContext context,
  WidgetRef ref, {
  required String bookId,
  String? collectionId,
  String? collectionName,
  PostReplaceRule? rule,
}) async {
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _PostReplaceRuleEditorSheet(
      bookId: bookId,
      collectionId: collectionId,
      collectionName: collectionName,
      rule: rule,
    ),
  );
}

class _PostReplaceRuleEditorSheet extends ConsumerStatefulWidget {
  const _PostReplaceRuleEditorSheet({
    required this.bookId,
    this.collectionId,
    this.collectionName,
    this.rule,
  });

  final String bookId;
  final String? collectionId;
  final String? collectionName;
  final PostReplaceRule? rule;

  @override
  ConsumerState<_PostReplaceRuleEditorSheet> createState() =>
      _PostReplaceRuleEditorSheetState();
}

class _PostReplaceRuleEditorSheetState
    extends ConsumerState<_PostReplaceRuleEditorSheet> {
  late final TextEditingController _fromCtrl;
  late final TextEditingController _toCtrl;
  late PostReplaceScope _scope;
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    final hasCollection =
        widget.collectionId != null && widget.collectionId!.isNotEmpty;
    _fromCtrl = TextEditingController(text: widget.rule?.from ?? '');
    _toCtrl = TextEditingController(text: widget.rule?.to ?? '');
    _scope = widget.rule?.scope ?? PostReplaceScope.book;
    if (!hasCollection && _scope == PostReplaceScope.collection) {
      _scope = PostReplaceScope.book;
    }
    _enabled = widget.rule?.enabled ?? true;
  }

  @override
  void dispose() {
    _fromCtrl.dispose();
    _toCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasCollection =
        widget.collectionId != null && widget.collectionId!.isNotEmpty;
    final theme = Theme.of(context);
    final isSingleChar = _fromCtrl.text.trim().runes.length == 1;
    final screenHeight = MediaQuery.sizeOf(context).height;
    return KeyboardInsetPadding(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screenHeight * 0.85),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.rule == null ? '新增译文替换规则' : '编辑译文替换规则',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '仅在阅读显示与复制时无损即时生效，不修改原始译文缓存、无需重译。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _fromCtrl,
                autofocus: widget.rule == null,
                textInputAction: TextInputAction.next,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: '原词（中文译文精确匹配）',
                  hintText: '例如：其他人 / 每个人 / 他们',
                  border: OutlineInputBorder(),
                ),
              ),
              if (isSingleChar) ...[
                const SizedBox(height: 6),
                Text(
                  '提示：单字替换容易误伤常用词与成语，建议优先使用双字及以上词组。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.tertiary,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              TextField(
                controller: _toCtrl,
                decoration: const InputDecoration(
                  labelText: '替换为（留空表示删除该词）',
                  hintText: '输入替换后的目标文本',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              if (hasCollection)
                AppSegmentedButton<PostReplaceScope>(
                  segments: [
                    const ButtonSegment(
                      value: PostReplaceScope.book,
                      label: Text('本书'),
                    ),
                    ButtonSegment(
                      value: PostReplaceScope.collection,
                      label: Text(
                        widget.collectionName?.isNotEmpty == true
                            ? '合集：${widget.collectionName}'
                            : '本合集',
                      ),
                    ),
                  ],
                  selected: {_scope},
                  onSelectionChanged: (v) => setState(() => _scope = v.first),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('启用规则'),
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        final from = _fromCtrl.text.trim();
                        if (from.isEmpty) {
                          showAppToast(context, '请输入原词');
                          return;
                        }
                        await ref
                            .read(postReplaceRepositoryProvider)
                            .upsertRule(
                              scope: _scope,
                              id: widget.rule?.id,
                              from: from,
                              to: _toCtrl.text,
                              enabled: _enabled,
                              bookId: widget.bookId,
                              collectionId: widget.collectionId,
                              previousScope: widget.rule?.scope,
                            );
                        if (context.mounted) Navigator.of(context).pop();
                      },
                      child: const Text('保存'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class PostReplaceTabPanel extends ConsumerStatefulWidget {
  const PostReplaceTabPanel({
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
  ConsumerState<PostReplaceTabPanel> createState() =>
      _PostReplaceTabPanelState();
}

class _PostReplaceTabPanelState extends ConsumerState<PostReplaceTabPanel> {
  final TextEditingController _bookExcludeCtrl = TextEditingController();
  final TextEditingController _colExcludeCtrl = TextEditingController();
  String _lastBookExcludeRaw = '';
  String _lastColExcludeRaw = '';
  bool _initializedBook = false;
  bool _initializedCol = false;

  @override
  void dispose() {
    _bookExcludeCtrl.dispose();
    _colExcludeCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveExcludeWords(PostReplaceScope scope, String raw) async {
    final words = PostReplaceScopeData.parseExcludeWords(raw);
    await ref.read(postReplaceRepositoryProvider).setExcludeSourceWords(
          scope: scope,
          words: words,
          bookId: widget.bookId,
          collectionId: widget.collectionId,
        );
    if (!mounted) return;
    showAppToast(context, '已保存${scope.label}原文排除词');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasCollection =
        widget.collectionId != null && widget.collectionId!.isNotEmpty;
    final bundleAsync = ref.watch(
      postReplaceForBookProvider((
        bookId: widget.bookId,
        collectionId: widget.collectionId,
      )),
    );

    return bundleAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text('读取译文替换规则失败：$err')),
      data: (bundle) {
        final bookExcludeJoined = bundle.book.excludeSourceWords.join('|');
        if (!_initializedBook || bookExcludeJoined != _lastBookExcludeRaw) {
          _initializedBook = true;
          _lastBookExcludeRaw = bookExcludeJoined;
          if (_bookExcludeCtrl.text != bookExcludeJoined) {
            _bookExcludeCtrl.text = bookExcludeJoined;
          }
        }
        final colExcludeJoined = bundle.collection.excludeSourceWords.join('|');
        if (!_initializedCol || colExcludeJoined != _lastColExcludeRaw) {
          _initializedCol = true;
          _lastColExcludeRaw = colExcludeJoined;
          if (_colExcludeCtrl.text != colExcludeJoined) {
            _colExcludeCtrl.text = colExcludeJoined;
          }
        }

        final allRules = <PostReplaceRule>[
          ...bundle.book.rules,
          ...bundle.collection.rules,
        ];

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            Card(
              color: theme.colorScheme.surfaceContainerLow,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  '译文后处理替换在阅读显示与复制时无损即时生效：不占用模型 Prompt、不改变缓存键、无需重译；本书规则可覆盖合集同名原词。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      '原文排除词（选填，整句保护）',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '当英文原文命中以下任一词（英文按完整单词匹配）时，本句跳过所有译文替换规则。',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _bookExcludeCtrl,
                            decoration: const InputDecoration(
                              labelText: '本书排除词（用 | 或逗号分隔）',
                              hintText: '例如：human|man|woman',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                            onSubmitted: (v) =>
                                _saveExcludeWords(PostReplaceScope.book, v),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: () => _saveExcludeWords(
                            PostReplaceScope.book,
                            _bookExcludeCtrl.text,
                          ),
                          child: const Text('保存'),
                        ),
                      ],
                    ),
                    if (hasCollection) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _colExcludeCtrl,
                              decoration: InputDecoration(
                                labelText:
                                    '合集排除词（${widget.collectionName ?? '本合集'}）',
                                hintText: '例如：human|man|woman',
                                isDense: true,
                                border: const OutlineInputBorder(),
                              ),
                              onSubmitted: (v) => _saveExcludeWords(
                                PostReplaceScope.collection,
                                v,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FilledButton.tonal(
                            onPressed: () => _saveExcludeWords(
                              PostReplaceScope.collection,
                              _colExcludeCtrl.text,
                            ),
                            child: const Text('保存'),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            if (allRules.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Center(
                  child: Text(
                    '暂无替换规则，点击右上角 + 添加',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              for (final rule in allRules) ...[
                Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    onTap: () => showPostReplaceRuleEditorDialog(
                      context,
                      ref,
                      bookId: widget.bookId,
                      collectionId: widget.collectionId,
                      collectionName: widget.collectionName,
                      rule: rule,
                    ),
                    title: Text(
                      rule.to.isEmpty
                          ? '${rule.from} → （删除）'
                          : '${rule.from} → ${rule.to}',
                      style: TextStyle(
                        decoration:
                            rule.enabled ? null : TextDecoration.lineThrough,
                        color: rule.enabled
                            ? null
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    subtitle: Text(
                      rule.isSingleCharFrom
                          ? '${rule.scope.label} · 单字替换（注意误伤）'
                          : rule.scope.label,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: rule.isSingleCharFrom
                            ? theme.colorScheme.tertiary
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Switch(
                          value: rule.enabled,
                          onChanged: (v) => ref
                              .read(postReplaceRepositoryProvider)
                              .toggleRule(
                                scope: rule.scope,
                                id: rule.id,
                                enabled: v,
                                bookId: widget.bookId,
                                collectionId: widget.collectionId,
                              ),
                        ),
                        IconButton(
                          tooltip: '删除规则',
                          icon: const Icon(Icons.delete_outline_rounded),
                          onPressed: () => ref
                              .read(postReplaceRepositoryProvider)
                              .deleteRule(
                                scope: rule.scope,
                                id: rule.id,
                                bookId: widget.bookId,
                                collectionId: widget.collectionId,
                              ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
          ],
        );
      },
    );
  }
}
