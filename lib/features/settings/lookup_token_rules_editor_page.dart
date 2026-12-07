import 'package:material_ui/material_ui.dart';

import '../../data/services/lookup_token_rules_store.dart';

/// 轻量应用内 JSON 编辑器，用于维护本地 `lookup_token_rules.json` 模板。
class LookupTokenRulesEditorPage extends StatefulWidget {
  const LookupTokenRulesEditorPage({
    super.key,
    required this.store,
  });

  final LookupTokenRulesStore store;

  @override
  State<LookupTokenRulesEditorPage> createState() =>
      _LookupTokenRulesEditorPageState();
}

class _LookupTokenRulesEditorPageState
    extends State<LookupTokenRulesEditorPage> {
  final _controller = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  String _filePath = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final status = await widget.store.load(forceReload: true);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _filePath = status.file.path;
      _error = status.parseError;
      _controller.text = status.rawJson;
    });
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.store.saveRawJson(_controller.text);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.message;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '保存失败：$e';
      });
    }
  }

  Future<void> _resetDefault() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final status = await widget.store.resetToDefault();
      if (!mounted) return;
      setState(() {
        _saving = false;
        _controller.text = status.rawJson;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已恢复默认 Token 规则模板')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '恢复失败：$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: const Text('编辑 Token 规则'),
        actions: [
          TextButton(
            onPressed: _loading || _saving ? null : _resetDefault,
            child: const Text('恢复默认'),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: _loading || _saving ? null : _save,
              child: const Text('保存'),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (_filePath.isNotEmpty)
                    Text(
                      _filePath,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                  if (_error != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        _error!,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      expands: true,
                      maxLines: null,
                      minLines: null,
                      textAlignVertical: TextAlignVertical.top,
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 13,
                        height: 1.4,
                      ),
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        contentPadding: EdgeInsets.all(12),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
