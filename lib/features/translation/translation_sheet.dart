import 'package:material_ui/material_ui.dart';

import '../../data/models/shelf_book.dart';
import '../../data/services/translation/translation_service.dart';
import '../../domain/translation/translation_debug_log.dart';
import '../../domain/translation/translation_result.dart';
import '../settings/translation_debug_log_page.dart';

class TranslationSheet extends StatefulWidget {
  const TranslationSheet({
    super.key,
    required this.book,
    required this.service,
    required this.blocks,
    this.cfiStart,
    this.cfiEnd,
    this.onOpenPromptTemplate,
  });

  final ShelfBook book;
  final TranslationService service;
  final List<String> blocks;
  final String? cfiStart;
  final String? cfiEnd;
  final VoidCallback? onOpenPromptTemplate;

  @override
  State<TranslationSheet> createState() => _TranslationSheetState();
}

class _TranslationSheetState extends State<TranslationSheet> {
  bool _running = false;
  int _completed = 0;
  int _total = 0;
  String _status = '';
  String? _error;
  List<TranslationBlockResult> _results = const <TranslationBlockResult>[];

  @override
  void initState() {
    super.initState();
    _total = widget.blocks.length;
    _run();
  }

  Future<void> _run({bool force = false}) async {
    if (_running) return;
    setState(() {
      _running = true;
      _error = null;
      _status = '准备翻译';
      _completed = 0;
      if (force) _results = const <TranslationBlockResult>[];
    });
    try {
      final results = await widget.service.translateBlocks(
        bookId: widget.book.id,
        blocks: widget.blocks,
        cfiStart: widget.cfiStart,
        cfiEnd: widget.cfiEnd,
        force: force,
        onProgress: (completed, total, status) {
          if (!mounted) return;
          setState(() {
            _completed = completed;
            _total = total;
            _status = status;
          });
        },
      );
      if (!mounted) return;
      setState(() {
        _results = results;
        _running = false;
        _status = '完成';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = error.toString();
        _status = '失败';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = _total == 0 ? null : _completed / _total;
    return FractionallySizedBox(
      heightFactor: 0.9,
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('本地对照翻译', style: theme.textTheme.titleLarge),
                        Text(
                          '${widget.book.title} · 当前页 ${widget.blocks.length} 段',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (_running)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(value: progress),
                    const SizedBox(height: 6),
                    Text(_status),
                  ],
                ),
              ),
            if (_error != null)
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Card(
                      color: theme.colorScheme.errorContainer,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: SelectableText(
                          _error!,
                          style: TextStyle(
                            color: theme.colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => _run(force: true),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('重试'),
                    ),
                  ],
                ),
              )
            else
              Expanded(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: _results.length + (_running ? 1 : 0),
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    if (index >= _results.length) {
                      return const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      );
                    }
                    return _TranslationCard(
                      index: index,
                      result: _results[index],
                      debugLog: widget.service.debugLog,
                      blockKey: widget.cfiStart,
                      onOpenPromptTemplate: widget.onOpenPromptTemplate,
                    );
                  },
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _running
                          ? '正在本地推理，不会上传正文。'
                          : '译文已缓存；相同术语版本会直接复用。',
                      style: theme.textTheme.bodySmall,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _running ? null : () => _run(force: true),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('强制重译'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TranslationCard extends StatelessWidget {
  const _TranslationCard({
    required this.index,
    required this.result,
    required this.debugLog,
    this.blockKey,
    this.onOpenPromptTemplate,
  });

  final int index;
  final TranslationBlockResult result;
  final TranslationDebugLog debugLog;
  final String? blockKey;
  final VoidCallback? onOpenPromptTemplate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  '第 ${index + 1} 段',
                  style: theme.textTheme.labelMedium,
                ),
                const SizedBox(width: 8),
                if (result.fromCache)
                  const Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text('缓存'),
                  ),
                const Spacer(),
                if (!debugLog.isEmpty)
                  IconButton(
                    tooltip: '查看调试记录',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.bug_report_outlined, size: 18),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => TranslationDebugLogPage(
                          debugLog: debugLog,
                          initialBlockKey: blockKey,
                          onOpenPromptTemplate: onOpenPromptTemplate,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              result.sourceText,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
            const Divider(height: 18),
            SelectableText(
              result.targetText,
              style: theme.textTheme.bodyLarge?.copyWith(height: 1.55),
            ),
            if (result.warnings.isNotEmpty) ...[
              const SizedBox(height: 8),
              for (final warning in result.warnings)
                Text(
                  warning,
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontSize: 12,
                  ),
                ),
            ],
            const SizedBox(height: 8),
            Text(
              '术语 ${result.report.termCount} · 注入 ${result.report.glossaryChars} 字符'
              ' · Prompt ${result.report.promptChars} 字符',
              style: theme.textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }
}
