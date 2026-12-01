import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../domain/glossary/glossary_term.dart';

class GlossaryPage extends ConsumerStatefulWidget {
  const GlossaryPage({
    super.key,
    required this.bookId,
    required this.bookTitle,
  });

  final String bookId;
  final String bookTitle;

  @override
  ConsumerState<GlossaryPage> createState() => _GlossaryPageState();
}

class _GlossaryPageState extends ConsumerState<GlossaryPage> {
  Future<void> _edit([GlossaryTerm? term]) async {
    final result = await showDialog<_TermEditResult>(
      context: context,
      builder: (_) => _TermEditorDialog(term: term),
    );
    if (result == null) return;
    try {
      await ref.read(glossaryRepositoryProvider).upsert(
        id: term?.id,
        bookId: widget.bookId,
        draft: result.draft,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('术语已保存，后续翻译立即生效。')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存失败：$error')),
      );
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
  }

  @override
  Widget build(BuildContext context) {
    final terms = ref.watch(glossaryTermsProvider(widget.bookId));
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('术语库'),
            Text(
              widget.bookTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w400),
            ),
          ],
        ),
      ),
      body: terms.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (error, _) => Center(child: Text('读取术语失败：$error')),
        data: (items) {
          if (items.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.translate_rounded, size: 42),
                    const SizedBox(height: 12),
                    const Text(
                      '还没有术语。添加人名、地名或组织名，翻译时只会注入本段实际出现的条目。',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () => _edit(),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('添加第一条术语'),
                    ),
                  ],
                ),
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 100),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, index) {
              final term = items[index];
              return _TermCard(
                term: term,
                onEdit: () => _edit(term),
                onDelete: () => _delete(term),
              );
            },
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add_rounded),
        label: const Text('添加术语'),
      ),
    );
  }
}

class _TermCard extends StatelessWidget {
  const _TermCard({
    required this.term,
    required this.onEdit,
    required this.onDelete,
  });

  final GlossaryTerm term;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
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
                        label: Text(term.type.label),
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
                          style: const TextStyle(fontWeight: FontWeight.w600),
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
                    Text(term.note, style: theme.textTheme.bodySmall),
                  ],
                  if (_attributes(term).isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      _attributes(term),
                      style: theme.textTheme.labelSmall,
                    ),
                  ],
                  if (term.variants.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      '错误变体：${term.variants.join(' / ')}',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'edit') onEdit();
                if (value == 'delete') onDelete();
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'edit', child: Text('编辑')),
                PopupMenuItem(value: 'delete', child: Text('删除')),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _attributes(GlossaryTerm term) {
    final values = <String>[];
    if (term.type == GlossaryTermType.character) {
      if (term.isNonhuman) values.add('非人类');
      if (term.gender?.trim().isNotEmpty ?? false) {
        values.add('性别：${term.gender}');
      }
      if (term.species?.trim().isNotEmpty ?? false) {
        values.add('种族：${term.species}');
      }
    } else if (term.type == GlossaryTermType.location) {
      if (term.region?.trim().isNotEmpty ?? false) {
        values.add('地区：${term.region}');
      }
    } else if (term.type == GlossaryTermType.organization) {
      if (term.orgKind?.trim().isNotEmpty ?? false) {
        values.add('类型：${term.orgKind}');
      }
    }
    return values.join(' · ');
  }
}

class _TermEditResult {
  const _TermEditResult({required this.draft});

  final GlossaryTermDraft draft;
}

class _TermEditorDialog extends StatefulWidget {
  const _TermEditorDialog({this.term});

  final GlossaryTerm? term;

  @override
  State<_TermEditorDialog> createState() => _TermEditorDialogState();
}

class _TermEditorDialogState extends State<_TermEditorDialog> {
  late final TextEditingController _source;
  late final TextEditingController _target;
  late final TextEditingController _note;
  late final TextEditingController _gender;
  late final TextEditingController _species;
  late final TextEditingController _region;
  late final TextEditingController _orgKind;
  late final TextEditingController _variants;
  late GlossaryTermType _type;
  late GlossaryScope _scope;
  late bool _isNonhuman;

  @override
  void initState() {
    super.initState();
    final term = widget.term;
    _source = TextEditingController(text: term?.source ?? '');
    _target = TextEditingController(text: term?.target ?? '');
    _note = TextEditingController(text: term?.note ?? '');
    _gender = TextEditingController(text: term?.gender ?? '');
    _species = TextEditingController(text: term?.species ?? '');
    _region = TextEditingController(text: term?.region ?? '');
    _orgKind = TextEditingController(text: term?.orgKind ?? '');
    _variants = TextEditingController(text: term?.variants.join(', ') ?? '');
    _type = term?.type ?? GlossaryTermType.character;
    _scope = term?.isGlobal == true ? GlossaryScope.global : GlossaryScope.book;
    _isNonhuman = term?.isNonhuman ?? false;
  }

  @override
  void dispose() {
    _source.dispose();
    _target.dispose();
    _note.dispose();
    _gender.dispose();
    _species.dispose();
    _region.dispose();
    _orgKind.dispose();
    _variants.dispose();
    super.dispose();
  }

  void _save() {
    final source = _source.text.trim();
    final target = _target.text.trim();
    if (source.isEmpty || target.isEmpty) return;
    Navigator.of(context).pop(
      _TermEditResult(
        draft: GlossaryTermDraft(
          source: source,
          target: target,
          type: _type,
          scope: _scope,
          note: _note.text.trim(),
          caseSensitive: false,
          gender: _type == GlossaryTermType.character
              ? _gender.text.trim()
              : null,
          species: _type == GlossaryTermType.character
              ? _species.text.trim()
              : null,
          isNonhuman: _type == GlossaryTermType.character && _isNonhuman,
          region: _type == GlossaryTermType.location
              ? _region.text.trim()
              : null,
          orgKind: _type == GlossaryTermType.organization
              ? _orgKind.text.trim()
              : null,
          variants: _variants.text
              .split(RegExp(r'[,，\n]'))
              .map((value) => value.trim())
              .where((value) => value.isNotEmpty)
              .toList(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.term == null ? '添加术语' : '编辑术语'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<GlossaryTermType>(
                      initialValue: _type,
                      decoration: const InputDecoration(labelText: '类型'),
                      items: GlossaryTermType.values
                          .map(
                            (type) => DropdownMenuItem(
                              value: type,
                              child: Text(type.label),
                            ),
                          )
                          .toList(),
                      onChanged: (value) {
                        if (value != null) setState(() => _type = value);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  SegmentedButton<GlossaryScope>(
                    segments: const [
                      ButtonSegment(
                        value: GlossaryScope.book,
                        label: Text('本书'),
                      ),
                      ButtonSegment(
                        value: GlossaryScope.global,
                        label: Text('全局'),
                      ),
                    ],
                    selected: {_scope},
                    onSelectionChanged: (values) {
                      setState(() => _scope = values.first);
                    },
                  ),
                ],
              ),
              TextField(
                controller: _source,
                decoration: const InputDecoration(labelText: '英文源词'),
              ),
              TextField(
                controller: _target,
                decoration: const InputDecoration(labelText: '目标译名'),
              ),
              if (_type == GlossaryTermType.character) ...[
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _gender,
                        decoration: const InputDecoration(labelText: '性别'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _species,
                        decoration: const InputDecoration(labelText: '种族'),
                      ),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('非人类生物'),
                  subtitle: const Text('注入时过滤人类性别/身体规则'),
                  value: _isNonhuman,
                  onChanged: (value) => setState(() => _isNonhuman = value),
                ),
              ],
              if (_type == GlossaryTermType.location)
                TextField(
                  controller: _region,
                  decoration: const InputDecoration(labelText: '地区/方位'),
                ),
              if (_type == GlossaryTermType.organization)
                TextField(
                  controller: _orgKind,
                  decoration: const InputDecoration(labelText: '组织类型'),
                ),
              TextField(
                controller: _note,
                decoration: const InputDecoration(labelText: '备注（可选）'),
              ),
              TextField(
                controller: _variants,
                decoration: const InputDecoration(
                  labelText: '错误变体（逗号分隔）',
                  helperText: '后处理会把这些旧译名替换成目标译名',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}
