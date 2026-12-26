import 'dart:async';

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
                  labelText: '原词（支持 | 合并多词）',
                  hintText: '例如：其他人|别人 / 每个人',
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
            _SubjectReplacePackCard(
              scope: PostReplaceScope.book,
              pack: bundle.book.subjectPack ?? SubjectReplacePack.empty,
              currentExcludes: bundle.book.excludeSourceWords,
              bookId: widget.bookId,
              collectionId: widget.collectionId,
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

class _SubjectReplacePackCard extends ConsumerStatefulWidget {
  const _SubjectReplacePackCard({
    required this.scope,
    required this.pack,
    required this.currentExcludes,
    required this.bookId,
    this.collectionId,
  });

  final PostReplaceScope scope;
  final SubjectReplacePack pack;
  final List<String> currentExcludes;
  final String bookId;
  final String? collectionId;

  @override
  ConsumerState<_SubjectReplacePackCard> createState() =>
      _SubjectReplacePackCardState();
}

class _SubjectReplacePackCardState
    extends ConsumerState<_SubjectReplacePackCard> {
  final TextEditingController _nounCtrl = TextEditingController();
  final TextEditingController _clsCtrl = TextEditingController();
  bool _initialized = false;
  String _lastNoun = '';
  String _lastCls = '';

  @override
  void dispose() {
    _nounCtrl.dispose();
    _clsCtrl.dispose();
    super.dispose();
  }

  Future<void> _savePack(SubjectReplacePack next, {bool seedExcludes = false}) async {
    final repo = ref.read(postReplaceRepositoryProvider);
    await repo.saveSubjectPack(
      scope: widget.scope,
      pack: next,
      bookId: widget.bookId,
      collectionId: widget.collectionId,
    );
    if (seedExcludes && next.isActive && widget.currentExcludes.isEmpty) {
      await repo.setExcludeSourceWords(
        scope: widget.scope,
        words: defaultHumanExcludeSourceWords,
        bookId: widget.bookId,
        collectionId: widget.collectionId,
      );
    }
    if (!mounted) return;
    showAppToast(
      context,
      next.isActive
          ? '已启用主体称谓替换包（${next.noun}）'
          : '已更新主体称谓替换包',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pack = widget.pack;
    if (!_initialized || pack.noun != _lastNoun) {
      _lastNoun = pack.noun;
      if (_nounCtrl.text != pack.noun) _nounCtrl.text = pack.noun;
    }
    if (!_initialized || pack.effectiveClassifier != _lastCls) {
      _lastCls = pack.effectiveClassifier;
      if (_clsCtrl.text != pack.effectiveClassifier) {
        _clsCtrl.text = pack.effectiveClassifier;
      }
    }
    _initialized = true;

    final items = pack.expandItems();
    final summary = !pack.isConfigured
        ? '未配置（展开一键替换泛指“人”的称谓）'
        : pack.isActive
            ? '已启用：${pack.noun}（量词：${pack.effectiveClassifier}）· ${pack.activeSubRuleCount} 条规则'
            : '已暂停：${pack.noun}';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Theme(
        data: theme.copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: false,
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
          title: const Text(
            '主体称谓替换包',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          subtitle: Text(
            summary,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          trailing: Switch(
            value: pack.enabled,
            onChanged: (v) {
              final noun = _nounCtrl.text.trim();
              if (v && noun.isEmpty) {
                showAppToast(context, '请先展开填写主体词后再启用');
                return;
              }
              unawaited(
                _savePack(
                  pack.copyWith(
                    enabled: v,
                    noun: noun,
                    classifier: _clsCtrl.text.trim(),
                  ),
                  seedExcludes: v,
                ),
              );
            },
          ),
          children: [
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _nounCtrl,
                    decoration: const InputDecoration(
                      labelText: '主体词',
                      hintText: '如：猫 / 狼 / 精灵',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _clsCtrl,
                    decoration: const InputDecoration(
                      labelText: '量词',
                      hintText: '默认：个',
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed: () {
                    final noun = _nounCtrl.text.trim();
                    if (noun.isEmpty) {
                      showAppToast(context, '请填写主体词');
                      return;
                    }
                    final cls = _clsCtrl.text.trim().isEmpty
                        ? '个'
                        : _clsCtrl.text.trim();
                    unawaited(
                      _savePack(
                        pack.copyWith(
                          enabled: true,
                          noun: noun,
                          classifier: cls,
                        ),
                        seedExcludes: true,
                      ),
                    );
                  },
                  child: const Text('应用'),
                ),
              ],
            ),
            if (items.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final item in items)
                CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: item.enabled,
                  title: Text(item.label, style: theme.textTheme.bodySmall),
                  onChanged: (checked) {
                    final nextDisabled = Set<String>.from(pack.disabledKeys);
                    if (checked == true) {
                      nextDisabled.remove(item.key);
                    } else {
                      nextDisabled.add(item.key);
                    }
                    unawaited(
                      _savePack(
                        pack.copyWith(disabledKeys: nextDisabled.toList()),
                      ),
                    );
                  },
                ),
            ] else ...[
              const SizedBox(height: 8),
              Text(
                '启用后自动覆盖 其他人|别人 / 你们每个人 / 每个人 / 没有人 / 所有人；若排除词为空，将默认填入常见人类英文排除词防误伤。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
