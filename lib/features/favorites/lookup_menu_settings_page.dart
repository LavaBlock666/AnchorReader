import 'package:material_ui/material_ui.dart';

import '../../domain/reader/interaction/lookup_menu.dart';

class LookupMenuSettingsPage extends StatefulWidget {
  const LookupMenuSettingsPage({super.key, required this.initial});

  final LookupMenuConfig initial;

  @override
  State<LookupMenuSettingsPage> createState() =>
      _LookupMenuSettingsPageState();
}

class _LookupMenuSettingsPageState extends State<LookupMenuSettingsPage> {
  late final List<LookupMenuOption> _options =
      List<LookupMenuOption>.from(widget.initial.options);
  late int _defaultExpanded = widget.initial.defaultExpanded;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('查词菜单'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(
              LookupMenuConfig(
                options: _options,
                defaultExpanded: _defaultExpanded,
              ),
            ),
            child: const Text('保存'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(
              '拖动排序；关闭的菜单在查词时不会出现。“笔记”和“翻译”固定保留。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: ReorderableListView.builder(
              itemCount: _options.length,
              onReorderItem: (oldIndex, newIndex) {
                setState(() {
                  final item = _options.removeAt(oldIndex);
                  _options.insert(newIndex, item);
                });
              },
              itemBuilder: (context, index) {
                final option = _options[index];
                return ListTile(
                  key: ValueKey(option.key),
                  title: Text(option.title),
                  leading: const Icon(Icons.drag_handle),
                  trailing: Switch(
                    value: option.visible,
                    onChanged: (value) {
                      setState(() {
                        _options[index] = option.copyWith(visible: value);
                      });
                    },
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('默认展开前 $_defaultExpanded 项'),
                Slider(
                  value: _defaultExpanded.toDouble(),
                  min: 0,
                  max: _options.length.toDouble(),
                  divisions: _options.length,
                  onChanged: (value) {
                    setState(() => _defaultExpanded = value.round());
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
