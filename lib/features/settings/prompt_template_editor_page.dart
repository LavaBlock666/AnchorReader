import 'package:material_ui/material_ui.dart';

import '../../domain/translation/prompt_template.dart';
import '../../domain/translation/translation_style.dart';

class PromptTemplateEditorPage extends StatefulWidget {
  const PromptTemplateEditorPage({
    super.key,
    required this.initialTemplate,
    required this.onSave,
    this.modelName,
  });

  final String initialTemplate;
  final Future<void> Function(String template) onSave;
  final String? modelName;

  @override
  State<PromptTemplateEditorPage> createState() =>
      _PromptTemplateEditorPageState();
}

class _PromptTemplateEditorPageState extends State<PromptTemplateEditorPage> {
  late final TextEditingController _controller;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialTemplate.trim().isEmpty
        ? defaultPromptTemplate
        : widget.initialTemplate;
    _controller = TextEditingController(text: initial);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _insertPlaceholder(String token) {
    final text = _controller.text;
    final selection = _controller.selection;
    if (!selection.isValid || selection.start < 0 || selection.end > text.length) {
      final sep = text.isEmpty || text.endsWith('\n') ? '' : '\n';
      final next = '$text$sep$token';
      _controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    } else {
      final start = selection.start;
      final end = selection.end;
      final next = text.replaceRange(start, end, token);
      _controller.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: start + token.length),
      );
    }
    setState(() {});
  }

  void _restoreDefault() {
    _controller.value = const TextEditingValue(
      text: defaultPromptTemplate,
      selection: TextSelection.collapsed(offset: defaultPromptTemplate.length),
    );
    setState(() {});
  }

  Future<void> _save() async {
    final raw = _controller.text.trim();
    final validation = validatePromptTemplate(raw);
    if (!validation.isValid || _saving) return;

    setState(() => _saving = true);
    try {
      final normalized =
          raw == defaultPromptTemplate.trim() ? '' : _controller.text;
      await widget.onSave(normalized);
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final raw = _controller.text;
    final validation = validatePromptTemplate(raw);
    final effectiveForPreview =
        raw.trim() == defaultPromptTemplate.trim() ? '' : raw;
    final preview = validation.isValid
        ? renderPromptTemplate(
            template: effectiveForPreview,
            worldbookBlock: '背景设定：\n第一人称视角；角色之间称谓克制。',
            glossaryBlock: '参考下面的翻译：\nWinterfell 翻译成 临冬城',
            contextBlock: '前文参考：\nHe opened the gate. —— 他推开了大门。',
            preferencesBlock: '人物对话自然口语化，英文习语尽量意译',
            backgroundBlock:
                '【背景信息】\n第一人称视角；角色之间称谓克制。\n\n前文参考：\nHe opened the gate. —— 他推开了大门。',
            taskItems: const ['人物对话自然口语化，英文习语尽量意译'],
            styleInstruction: TranslationStyle.literary.instruction,
            sourceText: 'Winterfell stood quiet beneath the snow.',
          )
        : '';

    return Scaffold(
      appBar: AppBar(
        title: const Text('自定义 Prompt 模板'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _restoreDefault,
            child: const Text('恢复默认'),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: FilledButton(
              onPressed: (validation.isValid && !_saving) ? _save : null,
              child: const Text('保存'),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          Text(
            widget.modelName != null && widget.modelName!.trim().isNotEmpty
                ? '当前模型：${widget.modelName}（按模型独立保存，默认使用当前官方结构化模板；点击标签可插入占位符）'
                : '点击下方标签插入占位符；建议保留 {{worldbook}} 在顶部以最大化本地 KV Prefix Cache 复用。',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final token in promptTemplatePlaceholders)
                ActionChip(
                  label: Text(token),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _insertPlaceholder(token),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            minLines: 8,
            maxLines: 14,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(
              fontFamily: 'monospace',
              fontSize: 13,
              height: 1.45,
            ),
            decoration: InputDecoration(
              labelText: 'Prompt 模板',
              alignLabelWithHint: true,
              border: const OutlineInputBorder(),
              errorText: validation.errorMessage,
            ),
          ),
          if (validation.warnings.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              validation.warnings.join('；'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.tertiary,
              ),
            ),
          ],
          const SizedBox(height: 18),
          Text(
            '实时渲染预览',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: theme.colorScheme.outlineVariant,
              ),
            ),
            child: SelectableText(
              validation.isValid ? preview : '修正模板错误后可预览渲染结果。',
              style: theme.textTheme.bodySmall?.copyWith(
                fontFamily: 'monospace',
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
