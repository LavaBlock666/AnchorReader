import 'package:material_ui/material_ui.dart';

import '../../core/widgets/keyboard_inset_padding.dart';
import '../../domain/reader/navigation/reader_annotations.dart';

/// 笔记编辑页返回结果，包含文本与可选的自定义修改时间及高亮颜色。
@immutable
class WordNoteEditResult {
  const WordNoteEditResult({
    required this.text,
    this.timestamp,
    this.color,
  });

  final String text;
  final DateTime? timestamp;
  final HighlightColor? color;
}

class WordNotePage extends StatefulWidget {
  const WordNotePage({
    super.key,
    required this.word,
    required this.initialNote,
    this.initialTimestamp,
    this.initialColor,
    this.returnDetailedResult = false,
  });

  final String word;
  final String initialNote;
  final DateTime? initialTimestamp;
  final HighlightColor? initialColor;
  final bool returnDetailedResult;

  @override
  State<WordNotePage> createState() => _WordNotePageState();
}

class _WordNotePageState extends State<WordNotePage> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialNote);
  DateTime? _timestamp;
  HighlightColor? _color;

  @override
  void initState() {
    super.initState();
    _timestamp = widget.initialTimestamp;
    _color = widget.initialColor;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _formatDateTime(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '$y-$m-$d $hh:$mm';
  }

  Future<void> _pickTimestamp() async {
    final base = _timestamp ?? DateTime.now();
    final date = await showDatePicker(
      context: context,
      initialDate: base,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(base),
      initialEntryMode: TimePickerEntryMode.inputOnly,
      helpText: '输入时间',
      hourLabelText: '时',
      minuteLabelText: '分',
      cancelText: '取消',
      confirmText: '确定',
    );
    if (!mounted) return;
    setState(() {
      _timestamp = DateTime(
        date.year,
        date.month,
        date.day,
        time?.hour ?? base.hour,
        time?.minute ?? base.minute,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final timestamp = _timestamp;
    final activeColor = _color;
    return Scaffold(
      resizeToAvoidBottomInset: false,
      appBar: AppBar(
        title: Text('笔记 · ${widget.word}'),
        actions: [
          TextButton(
            onPressed: () => _controller.clear(),
            child: const Text('清空'),
          ),
          TextButton(
            onPressed: () {
              if (widget.returnDetailedResult) {
                Navigator.of(context).pop(
                  WordNoteEditResult(
                    text: _controller.text,
                    timestamp: _timestamp,
                    color: _color,
                  ),
                );
              } else {
                Navigator.of(context).pop(_controller.text);
              }
            },
            child: const Text('保存'),
          ),
        ],
      ),
      body: KeyboardInsetPadding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (timestamp != null) ...[
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: _pickTimestamp,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.45),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: theme.colorScheme.outlineVariant,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.schedule_rounded,
                        size: 17,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '笔记时间：${_formatDateTime(timestamp)}',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const Spacer(),
                      Icon(
                        Icons.edit_calendar_outlined,
                        size: 16,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '修改',
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (activeColor != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surfaceContainerHighest
                      .withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: theme.colorScheme.outlineVariant,
                  ),
                ),
                child: Row(
                  children: [
                    Text(
                      '颜色',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(width: 10),
                    for (final option in HighlightColor.values) ...[
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Semantics(
                          button: true,
                          selected: activeColor == option,
                          label: option.label,
                          child: InkWell(
                            key: ValueKey<String>(
                              'note_editor_color_${option.id}',
                            ),
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => setState(() => _color = option),
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: option.swatchColor,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: activeColor == option
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.outlineVariant,
                                  width: activeColor == option ? 2.5 : 1,
                                ),
                              ),
                              child: activeColor == option
                                  ? Icon(
                                      Icons.check_rounded,
                                      size: 13,
                                      color: theme.colorScheme.onSurface,
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    Flexible(
                      child: Text(
                        activeColor.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
            Expanded(
              child: TextField(
                controller: _controller,
                autofocus: true,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: '记录笔记内容（可留空，仅保存高亮）…',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
