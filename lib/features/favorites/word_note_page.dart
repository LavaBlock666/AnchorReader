import 'package:material_ui/material_ui.dart';

/// 笔记编辑页返回结果，包含文本与可选的自定义修改时间。
@immutable
class WordNoteEditResult {
  const WordNoteEditResult({
    required this.text,
    this.timestamp,
  });

  final String text;
  final DateTime? timestamp;
}

class WordNotePage extends StatefulWidget {
  const WordNotePage({
    super.key,
    required this.word,
    required this.initialNote,
    this.initialTimestamp,
    this.returnDetailedResult = false,
  });

  final String word;
  final String initialNote;
  final DateTime? initialTimestamp;
  final bool returnDetailedResult;

  @override
  State<WordNotePage> createState() => _WordNotePageState();
}

class _WordNotePageState extends State<WordNotePage> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialNote);
  DateTime? _timestamp;

  @override
  void initState() {
    super.initState();
    _timestamp = widget.initialTimestamp;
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
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final timestamp = _timestamp;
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
      body: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + keyboard),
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
            Expanded(
              child: TextField(
                controller: _controller,
                autofocus: true,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: '记录笔记内容…',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
