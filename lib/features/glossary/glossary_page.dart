import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/widgets/app_segmented_button.dart';
import '../../data/repositories/glossary_repository.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/term_type.dart';
import '../favorites/word_note_page.dart';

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
  Future<void> _edit([GlossaryTerm? term]) async {
    final repository = ref.read(glossaryRepositoryProvider);
    final types = await repository.types();
    final favorites = ref.read(wordFavoritesRepositoryProvider);
    final favoriteNote = term == null
        ? ''
        : await favorites.getNote(term.source, bookId: widget.bookId);
    final initialNote = term != null ? term.note : favoriteNote;
    if (!mounted) return;
    final result = await showDialog<_TermEditResult>(
      context: context,
      builder: (_) => _TermEditorDialog(
        term: term,
        bookId: widget.bookId,
        collectionId: widget.collectionId,
        collectionName: widget.collectionName,
        repository: repository,
        types: types,
        initialNote: initialNote,
      ),
    );
    if (result == null) return;
    try {
      await repository.upsert(
        id: term?.id,
        bookId: widget.bookId,
        collectionId: widget.collectionId,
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
    final favorites = ref.read(wordFavoritesRepositoryProvider);
    await favorites.removeWord(term.source);
    await favorites.removeNote(term.source);
  }

  @override
  Widget build(BuildContext context) {
    final terms = ref.watch(glossaryTermsProvider(widget.bookId));
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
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
                      '还没有术语。添加角色名、地名或组织名，翻译时只会注入本段实际出现的条目。',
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
}


class _OptionValueField extends StatelessWidget {
  const _OptionValueField({
    required this.label,
    required this.controller,
    required this.suggestions,
    required this.onRemove,
  });

  final String label;
  final TextEditingController controller;
  final List<String> suggestions;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(
        labelText: label,
        helperText: suggestions.isEmpty
            ? '可直接输入；保存后下次可快速选择'
            : '可直接输入，或点右侧选择已填过的值',
        suffixIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (suggestions.isNotEmpty)
              PopupMenuButton<String>(
                tooltip: '选择已填过的值',
                icon: const Icon(Icons.arrow_drop_down_rounded),
                onSelected: (value) => controller.text = value,
                itemBuilder: (_) => [
                  for (final value in suggestions)
                    PopupMenuItem<String>(value: value, child: Text(value)),
                ],
              ),
            IconButton(
              tooltip: '移除附加选项',
              visualDensity: VisualDensity.compact,
              onPressed: onRemove,
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ],
        ),
      ),
    );
  }
}

class _TermEditResult {
  const _TermEditResult({required this.draft});

  final GlossaryTermDraft draft;
}

class _OptionDef {
  const _OptionDef({required this.key, required this.label, this.defId});

  final String key;
  final String label;
  final String? defId;
}

class _TermEditorDialog extends StatefulWidget {
  const _TermEditorDialog({
    this.term,
    required this.bookId,
    required this.collectionId,
    required this.collectionName,
    required this.repository,
    required this.types,
    required this.initialNote,
  });

  final GlossaryTerm? term;
  final String bookId;
  final String? collectionId;
  final String? collectionName;
  final GlossaryRepository repository;
  final List<TermTypeDef> types;
  final String initialNote;

  @override
  State<_TermEditorDialog> createState() => _TermEditorDialogState();
}

class _TermEditorDialogState extends State<_TermEditorDialog> {
  late final TextEditingController _source;
  late final TextEditingController _target;
  late String _note;
  late final TextEditingController _variants;
  final Map<String, TextEditingController> _attributeControllers = {};
  final Map<String, List<String>> _optionValues = {};
  late List<TermTypeDef> _types;
  late String _typeKey;
  late String _typeLabel;
  late GlossaryScope _scope;
  List<_OptionDef> _options = const [];
  final Set<String> _removedOptionKeys = <String>{};
  bool _loadingOptions = false;
  late bool _caseSensitive = widget.term?.caseSensitive ?? false;

  @override
  void initState() {
    super.initState();
    final term = widget.term;
    _source = TextEditingController(text: term?.source ?? '');
    _target = TextEditingController(text: term?.target ?? '');
    _note = widget.initialNote;
    _variants = TextEditingController(text: term?.variants.join(', ') ?? '');
    _types = List<TermTypeDef>.from(widget.types);
    _typeKey = term?.typeKey ?? 'character';
    _typeLabel = term?.typeLabel ?? termTypeLabelFor(_typeKey);
    _scope = term?.scope == GlossaryScope.collection &&
            widget.collectionId != null
        ? GlossaryScope.collection
        : GlossaryScope.book;
    _loadOptions();
  }

  @override
  void dispose() {
    _source.dispose();
    _target.dispose();
    _variants.dispose();
    for (final controller in _attributeControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _loadOptions() async {
    setState(() => _loadingOptions = true);
    final rows = await widget.repository.attributeDefs(
      bookId: widget.bookId,
      collectionId: widget.collectionId,
      typeKey: _typeKey,
      scope: _scope,
    );
    final options = <_OptionDef>[
      for (final row in rows)
        _OptionDef(key: row.optionKey, label: row.label, defId: row.id),
    ];
    final known = options.map((option) => option.key).toSet();
    final attrs = widget.term?.attributes ?? const <String, String>{};
    for (final key in attrs.keys) {
      if (known.add(key)) {
        options.add(_OptionDef(key: key, label: attributeLabelFor(key)));
      }
    }
    final values = <String, List<String>>{};
    for (final option in options) {
      values[option.key] = await widget.repository.optionValues(
        bookId: widget.bookId,
        collectionId: widget.collectionId,
        typeKey: _typeKey,
        optionKey: option.key,
      );
    }
    for (final option in options) {
      _attributeControllers.putIfAbsent(
        option.key,
        () => TextEditingController(text: attrs[option.key] ?? ''),
      );
    }
    if (!mounted) return;
    setState(() {
      _options = options;
      _optionValues
        ..clear()
        ..addAll(values);
      _loadingOptions = false;
    });
  }

  Future<void> _changeType(String? value) async {
    if (value == null) return;
    if (value == '__new__') {
      await _createCustomType();
      return;
    }
    if (value == _typeKey) return;
    final type = _types.firstWhere((type) => type.key == value);
    setState(() {
      _typeKey = type.key;
      _typeLabel = type.label;
    });
    await _loadOptions();
  }

  Future<void> _createCustomType() async {
    final label = await _askText('自定义类型', '例如：种族、组织、魔法体系');
    if (label == null || label.trim().isEmpty) return;
    final type = await widget.repository.addCustomType(label);
    if (!mounted) return;
    setState(() {
      _types.add(type);
      _typeKey = type.key;
      _typeLabel = type.label;
    });
    await _loadOptions();
  }

  Future<void> _addOption() async {
    final label = await _askText('添加附加选项', '例如：种族、阵营、年龄');
    if (label == null || label.trim().isEmpty) return;
    final clean = label.trim();
    await widget.repository.addAttributeDef(
      bookId: widget.bookId,
      collectionId: widget.collectionId,
      typeKey: _typeKey,
      label: clean,
      scope: _scope,
    );
    if (!mounted) return;
    await _loadOptions();
  }

  Future<void> _removeOption(_OptionDef option) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('移除附加选项「${option.label}」'),
        content: const Text('只会从新建术语里移除这个选项；已保存术语里的值不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final defId = option.defId;
    if (defId != null) {
      await widget.repository.deleteAttributeDef(defId);
    }
    if (!mounted) return;
    setState(() {
      _removedOptionKeys.add(option.key);
      _options = _options
          .where((candidate) => candidate.key != option.key)
          .toList(growable: false);
      _optionValues.remove(option.key);
    });
  }

  Future<String?> _askText(String title, String hint) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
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

  Future<void> _editNote() async {
    final word = _source.text.trim().isEmpty ? '术语' : _source.text.trim();
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => WordNotePage(word: word, initialNote: _note),
      ),
    );
    if (result == null || !mounted) return;
    setState(() => _note = result);
  }

  Future<void> _save() async {
    final source = _source.text.trim();
    final target = _target.text.trim();
    if (source.isEmpty || target.isEmpty) return;
    final attributes = <String, String>{};
    for (final option in _options) {
      if (_removedOptionKeys.contains(option.key)) continue;
      final value = _attributeControllers[option.key]?.text.trim() ?? '';
      if (value.isNotEmpty) attributes[option.key] = value;
    }
    Navigator.of(context).pop(
      _TermEditResult(
        draft: GlossaryTermDraft(
          source: source,
          target: target,
          typeKey: _typeKey,
          typeLabel: _typeLabel,
          scope: _scope,
          note: _note.trim(),
          caseSensitive: _caseSensitive,
          attributes: attributes,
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
    final hasCollection = widget.collectionId != null;
    return AlertDialog(
      title: Text(widget.term == null ? '添加术语' : '编辑术语'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                key: ValueKey(_typeKey),
                initialValue: _typeKey,
                decoration: const InputDecoration(labelText: '类型'),
                items: [
                  for (final type in _types)
                    DropdownMenuItem(value: type.key, child: Text(type.label)),
                  const DropdownMenuItem(
                    value: '__new__',
                    child: Text('＋ 自定义类型…'),
                  ),
                ],
                onChanged: _changeType,
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _createCustomType,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('自定义类型'),
                ),
              ),
              if (hasCollection)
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
                  selected: {_scope},
                  onSelectionChanged: (values) async {
                    setState(() => _scope = values.first);
                    await _loadOptions();
                  },
                )
              else
                Align(
                  alignment: Alignment.centerLeft,
                  child: Chip(
                    label: Text(
                      '本书 · 尚未加入合集',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ),
              TextField(
                controller: _source,
                decoration: const InputDecoration(labelText: '英文源词'),
              ),
              TextField(
                controller: _target,
                decoration: const InputDecoration(labelText: '目标译名'),
              ),
              if (_loadingOptions)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: LinearProgressIndicator(),
                )
              else ...[
                for (final option in _options)
                  _OptionValueField(
                    label: option.label,
                    controller: _attributeControllers[option.key]!,
                    suggestions:
                        _optionValues[option.key] ?? const <String>[],
                    onRemove: () => _removeOption(option),
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _addOption,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('添加附加选项'),
                  ),
                ),
              ],
              InkWell(
                onTap: _editNote,
                borderRadius: BorderRadius.circular(4),
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: '笔记（可选）',
                    suffixIcon: Icon(Icons.edit_note),
                  ),
                  child: Text(
                    _note.trim().isEmpty ? '点击编辑笔记' : _note,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                ),
              ),
              TextField(
                controller: _variants,
                decoration: const InputDecoration(
                  labelText: '错误变体（逗号分隔）',
                  helperText: '后处理会把这些旧译名替换成目标译名',
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('强制匹配大小写'),
                subtitle: const Text('影响预处理匹配与查词，不影响翻译模型'),
                value: _caseSensitive,
                onChanged: (value) =>
                    setState(() => _caseSensitive = value),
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
