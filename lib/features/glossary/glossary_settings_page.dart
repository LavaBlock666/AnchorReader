import 'package:material_ui/material_ui.dart';

import '../../core/db/app_database.dart';
import '../../core/widgets/app_toast.dart';
import '../../data/repositories/glossary_repository.dart';
import '../../domain/glossary/glossary_term.dart';
import '../../domain/glossary/term_type.dart';

/// Unified per-book settings page for term types, per-type attribute options +
/// defaults, and new-term default values.
class GlossarySettingsPage extends StatefulWidget {
  const GlossarySettingsPage({
    super.key,
    required this.bookId,
    this.collectionId,
    required this.repository,
  });

  final String bookId;
  final String? collectionId;
  final GlossaryRepository repository;

  @override
  State<GlossarySettingsPage> createState() => _GlossarySettingsPageState();
}

class _GlossarySettingsPageState extends State<GlossarySettingsPage> {
  bool _loading = true;
  GlossaryDefaults _defaults = const GlossaryDefaults();
  List<TermTypeDef> _types = builtInTermTypes;
  String _selectedTypeKey = 'character';
  List<TermAttributeDefRow> _defs = const [];

  @override
  void initState() {
    super.initState();
    _loadAll();
  }

  Future<void> _loadAll() async {
    final defaults = await widget.repository.getDefaults(bookId: widget.bookId);
    final types = await widget.repository.types(bookId: widget.bookId);
    if (!types.any((t) => t.key == _selectedTypeKey)) {
      _selectedTypeKey = types.first.key;
    }
    final defs = await widget.repository.attributeDefs(
      bookId: widget.bookId,
      collectionId: null,
      typeKey: _selectedTypeKey,
      scope: GlossaryScope.book,
    );
    if (!mounted) return;
    setState(() {
      _defaults = defaults;
      _types = types;
      _defs = defs;
      _loading = false;
    });
  }

  Future<void> _loadDefs() async {
    final defs = await widget.repository.attributeDefs(
      bookId: widget.bookId,
      collectionId: null,
      typeKey: _selectedTypeKey,
      scope: GlossaryScope.book,
    );
    if (!mounted) return;
    setState(() => _defs = defs);
  }

  Future<void> _saveDefaults(GlossaryDefaults next) async {
    setState(() => _defaults = next);
    await widget.repository.saveDefaults(next, bookId: widget.bookId);
  }

  Future<void> _addCustomType() async {
    final label = await _askSingleText(
      title: '新增术语类型',
      hint: '例如：势力、境界、法宝',
    );
    if (label == null || label.trim().isEmpty) return;
    final clean = label.trim();
    if (_types.any((t) => t.label == clean)) {
      if (mounted) showAppToast(context, '类型「$clean」已存在');
      return;
    }
    final created = await widget.repository.addCustomType(
      clean,
      bookId: widget.bookId,
    );
    if (!mounted) return;
    setState(() {
      _selectedTypeKey = created.key;
    });
    await _loadAll();
    if (mounted) showAppToast(context, '已新增类型：${created.label}');
  }

  Future<void> _deleteCustomType(TermTypeDef type) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除类型「${type.label}」'),
        content: const Text('使用该类型的已有术语会自动归为「专名」，其附加选项将一并移除。'),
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
    await widget.repository.deleteCustomType(type.key);
    if (_defaults.typeKey == type.key) {
      await _saveDefaults(_defaults.copyWith(typeKey: 'character'));
    }
    if (_selectedTypeKey == type.key) {
      _selectedTypeKey = 'character';
    }
    await _loadAll();
    if (mounted) showAppToast(context, '已删除类型：${type.label}');
  }

  Future<void> _addOption() async {
    final nameCtrl = TextEditingController();
    final defaultCtrl = TextEditingController();
    final result = await showDialog<({String label, String defaultValue})>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加附加选项'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '选项名称',
                hintText: '例如：性别、阵营、等级',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: defaultCtrl,
              decoration: const InputDecoration(
                labelText: '默认值（可选）',
                hintText: '新建该类型术语时自动预填',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              final name = nameCtrl.text.trim();
              if (name.isEmpty) {
                showAppToast(context, '请填写选项名称');
                return;
              }
              Navigator.of(context).pop((
                label: name,
                defaultValue: defaultCtrl.text.trim(),
              ));
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      nameCtrl.dispose();
      defaultCtrl.dispose();
    });
    if (result == null) return;
    await widget.repository.addAttributeDef(
      bookId: widget.bookId,
      collectionId: null,
      typeKey: _selectedTypeKey,
      label: result.label,
      scope: GlossaryScope.book,
      defaultValue: result.defaultValue,
    );
    await _loadDefs();
    if (mounted) showAppToast(context, '已添加附加选项：${result.label}');
  }

  Future<void> _editOptionDefault(TermAttributeDefRow def) async {
    final next = await _askSingleText(
      title: '设置「${def.label}」默认值',
      hint: '留空表示不预填',
      initialValue: def.defaultValue,
      allowEmpty: true,
    );
    if (next == null) return;
    await widget.repository.updateAttributeDefDefaultValue(def.id, next);
    await _loadDefs();
    if (mounted) showAppToast(context, '已更新默认值');
  }

  Future<void> _deleteOption(TermAttributeDefRow def) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('移除附加选项「${def.label}」'),
        content: const Text('新建术语时不再显示该选项；已有术语里的值不受影响。'),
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
    await widget.repository.deleteAttributeDef(def.id);
    await _loadDefs();
  }

  Future<String?> _askSingleText({
    required String title,
    required String hint,
    String initialValue = '',
    bool allowEmpty = false,
  }) async {
    final controller = TextEditingController(text: initialValue);
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (value) {
            if (!allowEmpty && value.trim().isEmpty) return;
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
              if (!allowEmpty && controller.text.trim().isEmpty) {
                showAppToast(context, '内容不能为空');
                return;
              }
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasCollection = widget.collectionId != null;

    return Scaffold(
      appBar: AppBar(title: const Text('类型与选项设置')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                Text('新建术语默认值（仅当前书）', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DropdownButtonFormField<String>(
                          key: ValueKey('default_type_${_defaults.typeKey}'),
                          initialValue: _types.any((t) => t.key == _defaults.typeKey)
                              ? _defaults.typeKey
                              : _types.first.key,
                          decoration: const InputDecoration(labelText: '默认类型'),
                          items: [
                            for (final type in _types)
                              DropdownMenuItem(
                                value: type.key,
                                child: Text(type.label),
                              ),
                          ],
                          onChanged: (value) {
                            if (value == null) return;
                            _saveDefaults(_defaults.copyWith(typeKey: value));
                          },
                        ),
                        const SizedBox(height: 8),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('默认强制匹配大小写'),
                          value: _defaults.caseSensitive,
                          onChanged: (value) => _saveDefaults(
                            _defaults.copyWith(caseSensitive: value),
                          ),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('默认启用术语'),
                          value: _defaults.active,
                          onChanged: (value) => _saveDefaults(
                            _defaults.copyWith(active: value),
                          ),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('默认适用本合集'),
                          subtitle: Text(
                            hasCollection
                                ? '开启后新建术语默认对本合集内所有书生效（关闭则仅本书生效）'
                                : '当前书籍尚未加入合集，新建术语将仅对本书生效',
                          ),
                          value:
                              hasCollection &&
                              _defaults.scope == GlossaryScope.collection,
                          onChanged: hasCollection
                              ? (value) => _saveDefaults(
                                  _defaults.copyWith(
                                    scope: value
                                        ? GlossaryScope.collection
                                        : GlossaryScope.book,
                                  ),
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: Text('术语类型管理', style: theme.textTheme.titleMedium),
                    ),
                    TextButton.icon(
                      onPressed: _addCustomType,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('新增类型'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Card(
                  child: Column(
                    children: [
                      for (var i = 0; i < _types.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        ListTile(
                          title: Text(_types[i].label),
                          subtitle: _types[i].isBuiltIn
                              ? const Text('内置类型')
                              : const Text('本书自定义类型'),
                          trailing: _types[i].isBuiltIn
                              ? null
                              : IconButton(
                                  tooltip: '删除类型',
                                  onPressed: () => _deleteCustomType(_types[i]),
                                  icon: const Icon(Icons.delete_outline_rounded),
                                ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '附加选项与默认值',
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _addOption,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('添加选项'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        DropdownButtonFormField<String>(
                          key: ValueKey('opt_type_$_selectedTypeKey'),
                          initialValue: _selectedTypeKey,
                          decoration: const InputDecoration(labelText: '所属类型'),
                          items: [
                            for (final type in _types)
                              DropdownMenuItem(
                                value: type.key,
                                child: Text(type.label),
                              ),
                          ],
                          onChanged: (value) {
                            if (value == null || value == _selectedTypeKey) {
                              return;
                            }
                            setState(() => _selectedTypeKey = value);
                            _loadDefs();
                          },
                        ),
                        const SizedBox(height: 10),
                        if (_defs.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              '该类型暂无附加选项，点击右上角添加。',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          for (final def in _defs) ...[
                            const Divider(height: 1),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              onTap: () => _editOptionDefault(def),
                              title: Text(def.label),
                              subtitle: Text(
                                def.defaultValue.trim().isEmpty
                                    ? '默认值：未设置（点击设置）'
                                    : '默认值：${def.defaultValue}',
                              ),
                              trailing: IconButton(
                                tooltip: '移除选项',
                                onPressed: () => _deleteOption(def),
                                icon: const Icon(Icons.delete_outline_rounded),
                              ),
                            ),
                          ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}
