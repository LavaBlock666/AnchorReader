import 'package:material_ui/material_ui.dart';

import '../../core/widgets/app_segmented_button.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/keyboard_inset_padding.dart';
import '../../data/repositories/glossary_repository.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/term_type.dart';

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
  GlossaryDefaults? defaults,
  bool allowDelete = false,
}) async {
  final resolvedTypes = types ?? await repository.types(bookId: bookId);
  final resolvedDefaults =
      defaults ?? await repository.getDefaults(bookId: bookId);
  if (!context.mounted) return null;
  return showModalBottomSheet<GlossaryTermEditorResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _GlossaryTermEditorSheet(
      term: term,
      initialSource: initialSource,
      initialTarget: initialTarget,
      bookId: bookId,
      collectionId: collectionId,
      collectionName: collectionName,
      repository: repository,
      types: resolvedTypes,
      defaults: resolvedDefaults,
      initialNote: initialNote ?? term?.note ?? '',
      allowDelete: allowDelete && term != null,
    ),
  );
}

InputDecoration _outlinedFieldDecoration(
  BuildContext context, {
  required String label,
  String? hintText,
  Widget? suffixIcon,
  bool alignLabelWithHint = false,
}) {
  final theme = Theme.of(context);
  return InputDecoration(
    labelText: label,
    hintText: hintText,
    alignLabelWithHint: alignLabelWithHint,
    isDense: true,
    filled: true,
    fillColor: theme.colorScheme.surfaceContainerLow,
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(10),
      borderSide: BorderSide(color: theme.colorScheme.outlineVariant),
    ),
    suffixIcon: suffixIcon,
  );
}

class _OptionValueField extends StatelessWidget {
  const _OptionValueField({
    required this.label,
    required this.controller,
    required this.suggestions,
  });

  final String label;
  final TextEditingController controller;
  final List<String> suggestions;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      decoration: _outlinedFieldDecoration(
        context,
        label: label,
        hintText: suggestions.isEmpty ? '直接输入，保存后自动记忆' : '直接输入或右侧快选',
        suffixIcon: suggestions.isEmpty
            ? null
            : PopupMenuButton<String>(
                tooltip: '选择已填过的值',
                icon: const Icon(Icons.arrow_drop_down_rounded),
                onSelected: (value) => controller.text = value,
                itemBuilder: (_) => [
                  for (final value in suggestions)
                    PopupMenuItem<String>(value: value, child: Text(value)),
                ],
              ),
      ),
    );
  }
}

class _OptionDef {
  const _OptionDef({
    required this.key,
    required this.label,
    this.defaultValue = '',
  });

  final String key;
  final String label;
  final String defaultValue;
}

class _GlossaryTermEditorSheet extends StatefulWidget {
  const _GlossaryTermEditorSheet({
    this.term,
    this.initialSource,
    this.initialTarget,
    required this.bookId,
    required this.collectionId,
    required this.collectionName,
    required this.repository,
    required this.types,
    required this.defaults,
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
  final GlossaryDefaults defaults;
  final String initialNote;
  final bool allowDelete;

  @override
  State<_GlossaryTermEditorSheet> createState() =>
      _GlossaryTermEditorSheetState();
}

class _GlossaryTermEditorSheetState extends State<_GlossaryTermEditorSheet> {
  late final TextEditingController _source;
  late final TextEditingController _target;
  late final TextEditingController _groupController;
  late final TextEditingController _noteController;
  late final TextEditingController _sourceAliases;
  late final TextEditingController _variants;
  final Map<String, TextEditingController> _attributeControllers = {};
  final Map<String, List<String>> _optionValues = {};
  List<String> _groupSuggestions = const <String>[];
  late List<TermTypeDef> _types;
  late String _typeKey;
  late String _typeLabel;
  late GlossaryTermMode _mode;
  late GlossaryScope _scope;
  List<_OptionDef> _options = const [];
  bool _loadingOptions = false;
  late bool _caseSensitive =
      widget.term?.caseSensitive ?? widget.defaults.caseSensitive;
  late bool _active = widget.term?.active ?? widget.defaults.active;
  late final bool _expandAdvancedInitially;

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
    _groupController = TextEditingController(text: term?.groupName ?? '');
    _noteController = TextEditingController(text: widget.initialNote);
    _sourceAliases = TextEditingController(
      text: term?.sourceAliases.join(', ') ?? '',
    );
    _variants = TextEditingController(text: term?.variants.join(', ') ?? '');
    _expandAdvancedInitially = term != null &&
        (term.sourceAliases.isNotEmpty ||
            term.variants.isNotEmpty ||
            !term.caseSensitive ||
            !term.active);
    _types = List<TermTypeDef>.from(widget.types);
    _typeKey = term?.typeKey ?? widget.defaults.typeKey;
    _mode = term?.mode ?? GlossaryTermMode.fixed;
    final matchingType = _types.where((t) => t.key == _typeKey).firstOrNull;
    if (matchingType != null) {
      _typeLabel = matchingType.label;
    } else if (term != null) {
      _typeLabel = term.typeLabel;
      _types.add(TermTypeDef(key: _typeKey, label: _typeLabel));
    } else {
      _typeKey = _types.first.key;
      _typeLabel = _types.first.label;
    }
    if (term != null) {
      _scope =
          term.scope == GlossaryScope.collection && widget.collectionId != null
              ? GlossaryScope.collection
              : GlossaryScope.book;
    } else {
      _scope = widget.collectionId != null &&
              widget.defaults.scope == GlossaryScope.collection
          ? GlossaryScope.collection
          : GlossaryScope.book;
    }
    _loadOptions();
  }

  @override
  void dispose() {
    _source.dispose();
    _target.dispose();
    _groupController.dispose();
    _noteController.dispose();
    _sourceAliases.dispose();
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
      collectionId: null,
      typeKey: _typeKey,
      scope: GlossaryScope.book,
    );
    final options = <_OptionDef>[
      for (final row in rows)
        _OptionDef(
          key: row.optionKey,
          label: row.label,
          defaultValue: row.defaultValue,
        ),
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
    final groupSuggestions = await widget.repository.groupNames(
      bookId: widget.bookId,
      collectionId: widget.collectionId,
    );
    for (final option in options) {
      final initialVal = widget.term == null
          ? option.defaultValue
          : (attrs[option.key] ?? '');
      _attributeControllers.putIfAbsent(
        option.key,
        () => TextEditingController(text: initialVal),
      );
    }
    if (!mounted) return;
    setState(() {
      _options = options;
      _optionValues
        ..clear()
        ..addAll(values);
      _groupSuggestions = groupSuggestions;
      _loadingOptions = false;
    });
  }

  Future<void> _changeType(String? value) async {
    if (value == null || value == _typeKey) return;
    final type = _types.firstWhere((type) => type.key == value);
    setState(() {
      _typeKey = type.key;
      _typeLabel = type.label;
    });
    await _loadOptions();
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

  List<String> _splitTokens(String raw) => raw
      .split(RegExp(r'[,，;\n]'))
      .map((value) => value.trim())
      .where((value) => value.isNotEmpty)
      .toList(growable: false);

  void _save() {
    final source = _source.text.trim();
    final target = _target.text.trim();
    final isGuidance = _mode == GlossaryTermMode.guidance;
    if (source.isEmpty || target.isEmpty) {
      showAppToast(
        context,
        isGuidance ? '请填写源词和译法建议' : '请填写源词和目标译名',
      );
      return;
    }
    final attributes = <String, String>{};
    if (!isGuidance) {
      for (final option in _options) {
        final value = _attributeControllers[option.key]?.text.trim() ?? '';
        if (value.isNotEmpty) attributes[option.key] = value;
      }
    }
    Navigator.of(context).pop(
      GlossaryTermEditorResult(
        draft: GlossaryTermDraft(
          source: source,
          target: target,
          typeKey: isGuidance ? 'term' : _typeKey,
          typeLabel: isGuidance ? termTypeLabelFor('term') : _typeLabel,
          mode: _mode,
          scope: _scope,
          groupName: _groupController.text.trim(),
          note: isGuidance ? '' : _noteController.text.trim(),
          priority: widget.term?.priority ?? 0,
          active: _active,
          caseSensitive: _caseSensitive,
          attributes: attributes,
          sourceAliases: _splitTokens(_sourceAliases.text),
          variants: isGuidance ? const <String>[] : _splitTokens(_variants.text),
        ),
      ),
    );
  }

  Widget _sectionLabel(ThemeData theme, String text) {
    return Text(
      text,
      style: theme.textTheme.labelMedium?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasCollection = widget.collectionId != null;
    final theme = Theme.of(context);
    final screenHeight = MediaQuery.sizeOf(context).height;
    return KeyboardInsetPadding(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: screenHeight * 0.88),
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
                      widget.term == null ? '添加术语' : '编辑术语',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  if (widget.allowDelete)
                    TextButton.icon(
                      onPressed: _deleteTerm,
                      style: TextButton.styleFrom(
                        foregroundColor: theme.colorScheme.error,
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: const Text('删除'),
                    ),
                ],
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _sectionLabel(theme, '条目模式'),
                    const SizedBox(height: 8),
                    AppSegmentedButton<GlossaryTermMode>(
                      segments: const [
                        ButtonSegment(
                          value: GlossaryTermMode.fixed,
                          label: Text('固定译名'),
                        ),
                        ButtonSegment(
                          value: GlossaryTermMode.guidance,
                          label: Text('译法建议'),
                        ),
                      ],
                      selected: {_mode},
                      onSelectionChanged: (values) {
                        setState(() => _mode = values.first);
                      },
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _mode == GlossaryTermMode.guidance
                          ? '命中源词时仅放入上下文供模型参考偏向，不强制替换也不高亮'
                          : '命中源词时强制统一译名，支持误译纠偏与译文高亮',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    _sectionLabel(theme, '基本信息'),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _source,
                      textInputAction: TextInputAction.next,
                      decoration: _outlinedFieldDecoration(
                        context,
                        label: '源词',
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_mode == GlossaryTermMode.guidance)
                      TextField(
                        controller: _target,
                        minLines: 2,
                        maxLines: 4,
                        decoration: _outlinedFieldDecoration(
                          context,
                          label: '译法建议',
                          hintText: '尽量简短且不用斜杠，如：作名词译“甲”，作动词译“乙”；或按语境 A 译“甲”，按语境 B 译“乙”，勿译“丙”',
                          alignLabelWithHint: true,
                        ),
                      )
                    else ...[
                      TextField(
                        controller: _target,
                        textInputAction: TextInputAction.next,
                        decoration: _outlinedFieldDecoration(
                          context,
                          label: '目标译名',
                        ),
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        key: ValueKey(_typeKey),
                        initialValue: _typeKey,
                        decoration: _outlinedFieldDecoration(
                          context,
                          label: '类型',
                        ),
                        items: [
                          for (final type in _types)
                            DropdownMenuItem(
                              value: type.key,
                              child: Text(type.label),
                            ),
                        ],
                        onChanged: _changeType,
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextField(
                      controller: _groupController,
                      decoration: _outlinedFieldDecoration(
                        context,
                        label: '分组（可选）',
                        hintText: '仅用于术语库分类展示，不影响翻译注入',
                        suffixIcon: _groupSuggestions.isEmpty
                            ? null
                            : PopupMenuButton<String>(
                                tooltip: '选择已有分组',
                                icon: const Icon(Icons.arrow_drop_down_rounded),
                                onSelected: (value) =>
                                    _groupController.text = value,
                                itemBuilder: (_) => [
                                  for (final name in _groupSuggestions)
                                    PopupMenuItem<String>(
                                      value: name,
                                      child: Text(name),
                                    ),
                                ],
                              ),
                      ),
                    ),
                    if (_mode == GlossaryTermMode.fixed) ...[
                      if (_loadingOptions)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: LinearProgressIndicator(),
                        )
                      else
                        for (final option in _options) ...[
                          const SizedBox(height: 12),
                          _OptionValueField(
                            label: option.label,
                            controller: _attributeControllers[option.key]!,
                            suggestions:
                                _optionValues[option.key] ?? const <String>[],
                          ),
                        ],
                      const SizedBox(height: 12),
                      TextField(
                        controller: _noteController,
                        minLines: 2,
                        maxLines: 4,
                        decoration: _outlinedFieldDecoration(
                          context,
                          label: '备注（可选）',
                          hintText: '补充角色性别、身份或语境，开启注入后可传入翻译提示（建议 ≤40 字）',
                          alignLabelWithHint: true,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    const Divider(height: 1),
                    const SizedBox(height: 12),
                    _sectionLabel(theme, '适用范围'),
                    const SizedBox(height: 8),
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
                        onSelectionChanged: (values) {
                          setState(() => _scope = values.first);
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
                    const SizedBox(height: 14),
                    Material(
                      color: theme.colorScheme.surfaceContainerLow,
                      clipBehavior: Clip.antiAlias,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: BorderSide(
                          color: theme.colorScheme.outlineVariant,
                        ),
                      ),
                      child: Theme(
                        data: theme.copyWith(dividerColor: Colors.transparent),
                        child: ExpansionTile(
                          initiallyExpanded: _expandAdvancedInitially,
                          tilePadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 2,
                          ),
                          childrenPadding: const EdgeInsets.fromLTRB(
                            12,
                            4,
                            12,
                            12,
                          ),
                          title: Text(
                            '高级选项',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          subtitle: Text(
                            _mode == GlossaryTermMode.guidance
                                ? '英文别名、大小写与启用开关'
                                : '译名变体、错误变体、大小写与启用开关',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          children: [
                            const SizedBox(height: 6),
                            TextField(
                              controller: _sourceAliases,
                              decoration: _outlinedFieldDecoration(
                                context,
                                label: '译名变体（英文别名，逗号分隔）',
                                hintText: '查词与翻译匹配同等命中；支持用 ^ 指代原词（如 ^s, ^ed, re^）',
                              ),
                            ),
                            if (_mode == GlossaryTermMode.fixed) ...[
                              const SizedBox(height: 12),
                              TextField(
                                controller: _variants,
                                decoration: _outlinedFieldDecoration(
                                  context,
                                  label: '错误变体（逗号分隔）',
                                  hintText: '后处理会替换成目标译名；支持用 ^ 指代译名（如 ^们, 老^）',
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            SwitchListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              title: const Text('强制匹配大小写'),
                              subtitle: const Text('影响预处理匹配与查词，默认开启'),
                              value: _caseSensitive,
                              onChanged: (value) =>
                                  setState(() => _caseSensitive = value),
                            ),
                            SwitchListTile(
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              title: const Text('是否启用'),
                              subtitle: const Text('关闭后保留条目但不参与翻译注入与查词'),
                              value: _active,
                              onChanged: (value) =>
                                  setState(() => _active = value),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const Divider(height: 1),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: Row(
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
                        onPressed: _save,
                        child: const Text('保存'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
