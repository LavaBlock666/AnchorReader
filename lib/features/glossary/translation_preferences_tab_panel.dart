import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/widgets/app_segmented_button.dart';
import '../../core/widgets/app_toast.dart';
import '../../domain/translation/translation_preference.dart';

Future<void> showTranslationPreferenceEditorDialog(
  BuildContext context,
  WidgetRef ref, {
  required String bookId,
  String? collectionId,
  String? collectionName,
  TranslationPreferenceItem? existing,
  String? initialText,
  TranslationPreferenceScope? initialScope,
}) async {
  final hasCollection = collectionId != null && collectionId.isNotEmpty;
  final initialEffectiveScope = existing?.scope ??
      initialScope ??
      (hasCollection
          ? TranslationPreferenceScope.collection
          : TranslationPreferenceScope.global);
  var scope = initialEffectiveScope;
  if (scope == TranslationPreferenceScope.collection && !hasCollection) {
    scope = TranslationPreferenceScope.book;
  }
  final controller = TextEditingController(
    text: existing?.text ?? initialText ?? '',
  );
  var enabled = existing?.enabled ?? true;

  final submitted = await showDialog<
      ({String text, TranslationPreferenceScope scope, bool enabled})>(
    context: context,
    builder: (dialogCtx) => StatefulBuilder(
      builder: (dialogCtx, setDialogState) {
        final canSave = controller.text.trim().isNotEmpty;
        return AlertDialog(
          title: Text(existing == null ? '新增翻译偏好' : '编辑翻译偏好'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: controller,
                  minLines: 2,
                  maxLines: 4,
                  autofocus: existing == null && (initialText ?? '').isEmpty,
                  onChanged: (_) => setDialogState(() {}),
                  decoration: const InputDecoration(
                    labelText: '偏好描述',
                    hintText: '例如：人物对话自然口语化，英文习语尽量意译',
                    border: OutlineInputBorder(),
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '适用范围',
                  style: Theme.of(dialogCtx).textTheme.labelMedium,
                ),
                const SizedBox(height: 6),
                AppSegmentedButton<TranslationPreferenceScope>(
                  segments: [
                    const ButtonSegment(
                      value: TranslationPreferenceScope.global,
                      label: Text('全局'),
                    ),
                    if (hasCollection)
                      const ButtonSegment(
                        value: TranslationPreferenceScope.collection,
                        label: Text('本合集'),
                      ),
                    const ButtonSegment(
                      value: TranslationPreferenceScope.book,
                      label: Text('本书'),
                    ),
                  ],
                  selected: {scope},
                  onSelectionChanged: (values) =>
                      setDialogState(() => scope = values.first),
                ),
                if (existing != null) ...[
                  const SizedBox(height: 6),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('启用该条偏好'),
                    value: enabled,
                    onChanged: (v) => setDialogState(() => enabled = v),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogCtx).pop(),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: canSave
                  ? () => Navigator.of(dialogCtx).pop((
                        text: controller.text.trim(),
                        scope: scope,
                        enabled: enabled,
                      ))
                  : null,
              child: const Text('保存'),
            ),
          ],
        );
      },
    ),
  );
  controller.dispose();
  if (submitted == null) return;

  await ref.read(translationPreferencesRepositoryProvider).upsertItem(
        scope: submitted.scope,
        id: existing?.id,
        text: submitted.text,
        enabled: submitted.enabled,
        bookId: bookId,
        collectionId: collectionId,
        previousScope: existing?.scope,
      );
  if (context.mounted) {
    showAppToast(context, '翻译偏好已保存，后续翻译生效。');
  }
}

class TranslationPreferencesTabPanel extends ConsumerWidget {
  const TranslationPreferencesTabPanel({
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
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final hasCollection = collectionId != null && collectionId!.isNotEmpty;
    final asyncPrefs = ref.watch(
      translationPreferencesForBookProvider((
        bookId: bookId,
        collectionId: collectionId,
      )),
    );

    return asyncPrefs.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text('读取翻译偏好失败：$err')),
      data: (data) {
        final activeComposed = data.composeActive();
        final allExistingTexts = <String>{
          ...data.global.map((e) => e.text.trim()),
          ...data.collection.map((e) => e.text.trim()),
          ...data.book.map((e) => e.text.trim()),
        };

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: [
            Text(
              '用于表达偏好的译风与惯例（如对话口语、习语意译等），非空时自动编入【翻译任务】；留空则不注入。与强制替换译名的术语相互独立。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '当前本书生效 ${activeComposed.length} 条（全局 → 本合集 → 本书依次叠加，最多 12 条 / 400 字）',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '常用预设（点击快速添加）',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final preset in builtInTranslationPreferencePresets)
                  ActionChip(
                    avatar: Icon(
                      allExistingTexts.contains(preset)
                          ? Icons.check_rounded
                          : Icons.add_rounded,
                      size: 16,
                    ),
                    label: Text(preset),
                    onPressed: () => showTranslationPreferenceEditorDialog(
                      context,
                      ref,
                      bookId: bookId,
                      collectionId: collectionId,
                      collectionName: collectionName,
                      initialText: preset,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _PreferenceScopeSection(
              title: '全局偏好',
              subtitle: '对书架内全部书籍生效',
              items: data.global,
              scope: TranslationPreferenceScope.global,
              bookId: bookId,
              collectionId: collectionId,
              collectionName: collectionName,
            ),
            if (hasCollection) ...[
              const SizedBox(height: 14),
              _PreferenceScopeSection(
                title:
                    '合集偏好（${collectionName ?? '所属合集'}）',
                subtitle: '仅对该合集内书籍生效',
                items: data.collection,
                scope: TranslationPreferenceScope.collection,
                bookId: bookId,
                collectionId: collectionId,
                collectionName: collectionName,
              ),
            ],
            const SizedBox(height: 14),
            _PreferenceScopeSection(
              title: '本书偏好（$bookTitle）',
              subtitle: '仅对当前书籍生效',
              items: data.book,
              scope: TranslationPreferenceScope.book,
              bookId: bookId,
              collectionId: collectionId,
              collectionName: collectionName,
            ),
          ],
        );
      },
    );
  }
}

class _PreferenceScopeSection extends ConsumerWidget {
  const _PreferenceScopeSection({
    required this.title,
    required this.subtitle,
    required this.items,
    required this.scope,
    required this.bookId,
    this.collectionId,
    this.collectionName,
  });

  final String title;
  final String subtitle;
  final List<TranslationPreferenceItem> items;
  final TranslationPreferenceScope scope;
  final String bookId;
  final String? collectionId;
  final String? collectionName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final repo = ref.read(translationPreferencesRepositoryProvider);
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: '添加${scope.label}偏好',
                  onPressed: () => showTranslationPreferenceEditorDialog(
                    context,
                    ref,
                    bookId: bookId,
                    collectionId: collectionId,
                    collectionName: collectionName,
                    initialScope: scope,
                  ),
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 20),
                ),
              ],
            ),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  '暂无条目（未配置时不占用提示词）',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else ...[
              const Divider(height: 12),
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const Divider(height: 8),
                Row(
                  children: [
                    Switch(
                      value: items[i].enabled,
                      onChanged: (value) => repo.toggleItem(
                        scope: scope,
                        id: items[i].id,
                        enabled: value,
                        bookId: bookId,
                        collectionId: collectionId,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: InkWell(
                        onTap: () => showTranslationPreferenceEditorDialog(
                          context,
                          ref,
                          bookId: bookId,
                          collectionId: collectionId,
                          collectionName: collectionName,
                          existing: items[i],
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Text(
                            items[i].text,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: items[i].enabled
                                  ? null
                                  : theme.colorScheme.onSurfaceVariant,
                              decoration: items[i].enabled
                                  ? null
                                  : TextDecoration.lineThrough,
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: '删除偏好',
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      onPressed: () => repo.deleteItem(
                        scope: scope,
                        id: items[i].id,
                        bookId: bookId,
                        collectionId: collectionId,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
