import 'package:material_ui/material_ui.dart';

import '../../core/widgets/app_segmented_button.dart';
import '../../core/widgets/app_toast.dart';
import '../../data/repositories/glossary_repository.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/term_type.dart';
import '../favorites/word_note_page.dart';

class GlossaryTermEditorResult {
  const GlossaryTermEditorResult({this.draft, this.deleted = false});

  final GlossaryTermDraft? draft;
  final bool deleted;
}

Future<GlossaryTermEditorResult?> showGlossaryTermEditorDialog(
  BuildContext context, {
  GlossaryTerm? term,
  String? initialSource,
  String? initialTarget,
  String? initialNote,
  required String bookId,
  String? collectionId,
  String? collectionName,
  required GlossaryRepository repository,
  List<TermTypeDef>? types,
  bool allowDelete = false,
}) async {
  final resolvedTypes = types ?? await repository.types();
  if (!context.mounted) return null;
  return showDialog<GlossaryTermEditorResult>(
    context: context,
    builder: (_) => _GlossaryTermEditorDialog(
      term: term,
      initialSource: initialSource,
      initialTarget: initialTarget,
      bookId: bookId,
      collectionId: collectionId,
      collectionName: collectionName,
      repository: repository,
      types: resolvedTypes,
      initialNote: initialNote ?? term?.note ?? '',
      allowDelete: allowDelete && term != null,
    ),
  );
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

class _OptionDef {
  const _OptionDef({required this.key, required this.label, this.defId});

  final String key;
  final String label;
  final String? defId;
}

class _GlossaryTermEditorDialog extends StatefulWidget {
  const _GlossaryTermEditorDialog({
    this.term,
    this.initialSource,
    this.initialTarget,
    required this.bookId,
    required this.collectionId,
    required this.collectionName,
    required this.repository,
    required this.types,
    required this.initialNote,
    required this.allowDelete,
  });

  final GlossaryTerm? term;
  final String? initialSource;
  final String? initialTarget;
  final String bookId;
  final String? collectionId;
  final String? collectionName;
  final GlossaryRepository repository;
  final List<TermTypeDef> types;
  final String initialNote;
  final bool allowDelete;

  @override
  State<_GlossaryTermEditorDialog> createState() =>
      _GlossaryTermEditorDialogState();
}

class _GlossaryTermEditorDialogState extends State<_GlossaryTermEditorDialog> {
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
  late bool _active = widget.term?.active ?? true;
  late bool _caseSensitive = widget.term?.caseSensitive ?? false;

  @override
  void initState() {
    super.initState();
    final term = widget.term;
    _source = TextEditingController(
      text: term?.source ?? widget.initialSource ?? '',
    );
    _target = TextEditingController(
      text: term?.target ?? widget.initialTarget ?? '',
    );
    _note = widget.initialNote;
    _variants = TextEditingController(text: term?.variants.join(', ') ?? '');
    _types = List<TermTypeDef>.from(widget.types);
    _typeKey = term?.typeKey ?? 'character';
    _typeLabel = term?.typeLabel ?? termTypeLabelFor(_typeKey);
    if (_types.every((type) => type.key != _typeKey)) {
      _types.add(TermTypeDef(key: _typeKey, label: _typeLabel));
    }
    _scope =
        term?.scope == GlossaryScope.collection && widget.collectionId != null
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

  Future<void> _deleteTerm() async {
    final term = widget.term;
    if (term == null) return;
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
    if (confirmed != true || !mounted) return;
    Navigator.of(context).pop(const GlossaryTermEditorResult(deleted: true));
  }

  void _save() {
    final source = _source.text.trim();
    final target = _target.text.trim();
    if (source.isEmpty || target.isEmpty) {
      showAppToast(context, '请填写英文源词和目标译名');
      return;
    }
    final attributes = <String, String>{};
    for (final option in _options) {
      if (_removedOptionKeys.contains(option.key)) continue;
      final value = _attributeControllers[option.key]?.text.trim() ?? '';
      if (value.isNotEmpty) attributes[option.key] = value;
    }
    Navigator.of(context).pop(
      GlossaryTermEditorResult(
        draft: GlossaryTermDraft(
          source: source,
          target: target,
          typeKey: _typeKey,
          typeLabel: _typeLabel,
          scope: _scope,
          note: _note.trim(),
          priority: widget.term?.priority ?? 0,
          active: _active,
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
    final theme = Theme.of(context);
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
                      style: theme.textTheme.bodySmall,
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
                    style: theme.textTheme.bodyMedium,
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
              if (widget.term != null)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('启用该术语'),
                  subtitle: const Text('停用后保留条目，但不再注入翻译或高亮查词'),
                  value: _active,
                  onChanged: (value) => setState(() => _active = value),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('强制匹配大小写'),
                subtitle: const Text('影响预处理匹配与查词，不影响翻译模型'),
                value: _caseSensitive,
                onChanged: (value) => setState(() => _caseSensitive = value),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (widget.allowDelete)
          TextButton(
            onPressed: _deleteTerm,
            style: TextButton.styleFrom(
              foregroundColor: theme.colorScheme.error,
            ),
            child: const Text('删除'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(onPressed: _save, child: const Text('保存')),
      ],
    );
  }
}
