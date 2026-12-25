import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/widgets/app_toast.dart';
import '../../domain/translation/translation_debug_log.dart';

/// Displays the in-memory ring buffer of recent translation inference calls
/// (up to 50 records), with optional filtering by a specific block key and
/// one-click JSON export.
class TranslationDebugLogPage extends StatefulWidget {
  const TranslationDebugLogPage({
    super.key,
    required this.debugLog,
    this.initialBlockKey,
    this.onOpenPromptTemplate,
  });

  final TranslationDebugLog debugLog;
  final String? initialBlockKey;
  final VoidCallback? onOpenPromptTemplate;

  @override
  State<TranslationDebugLogPage> createState() =>
      _TranslationDebugLogPageState();
}

class _TranslationDebugLogPageState extends State<TranslationDebugLogPage> {
  late bool _filterByBlock;

  @override
  void initState() {
    super.initState();
    _filterByBlock = widget.initialBlockKey != null &&
        widget.initialBlockKey!.trim().isNotEmpty;
  }

  void _copyJson(String json, String message) {
    Clipboard.setData(ClipboardData(text: json));
    showAppToast(context, message);
  }

  @override
  Widget build(BuildContext context) {
    final hasBlockFilter = widget.initialBlockKey != null &&
        widget.initialBlockKey!.trim().isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: const Text('翻译调试记录'),
        actions: [
          if (widget.onOpenPromptTemplate != null)
            IconButton(
              tooltip: '自定义 Prompt 模板',
              icon: const Icon(Icons.tune_rounded),
              onPressed: widget.onOpenPromptTemplate,
            ),
          IconButton(
            tooltip: '复制全部 JSON',
            icon: const Icon(Icons.copy_all_rounded),
            onPressed: () {
              final items = _filterByBlock
                  ? widget.debugLog.recordsForBlock(widget.initialBlockKey!)
                  : widget.debugLog.records;
              if (items.isEmpty) {
                showAppToast(context, '当前无记录可复制');
                return;
              }
              final json = widget.debugLog.exportAllJson(
                blockKey: _filterByBlock ? widget.initialBlockKey : null,
              );
              _copyJson(json, '已复制调试记录 JSON');
            },
          ),
          IconButton(
            tooltip: '清空记录',
            icon: const Icon(Icons.delete_outline_rounded),
            onPressed: () {
              if (widget.debugLog.isEmpty) {
                showAppToast(context, '当前无记录可清空');
                return;
              }
              widget.debugLog.clear();
              showAppToast(context, '已清空内存调试记录');
            },
          ),
        ],
      ),
      body: ValueListenableBuilder<int>(
        valueListenable: widget.debugLog.revision,
        builder: (context, _, _) {
          final items = _filterByBlock
              ? widget.debugLog.recordsForBlock(widget.initialBlockKey!)
              : widget.debugLog.records;
          return Column(
            children: [
              if (hasBlockFilter)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Row(
                    children: [
                      FilterChip(
                        label: const Text('仅看当前块'),
                        selected: _filterByBlock,
                        onSelected: (selected) =>
                            setState(() => _filterByBlock = selected),
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        label: Text('全部 (${widget.debugLog.length})'),
                        selected: !_filterByBlock,
                        onSelected: (selected) =>
                            setState(() => _filterByBlock = !selected),
                      ),
                    ],
                  ),
                ),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            _filterByBlock
                                ? '当前段落暂无调试记录（仅保留最近 ${widget.debugLog.maxRecords} 次推理）'
                                : '暂无推理记录（仅保存在内存中，最近 ${widget.debugLog.maxRecords} 条）',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(14, 8, 14, 24),
                        itemCount: items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, index) => _DebugRecordCard(
                          record: items[index],
                          onCopyJson: () => _copyJson(
                            items[index].toPrettyJson(),
                            '已复制第 #${items[index].id} 条 JSON',
                          ),
                        ),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DebugRecordCard extends StatelessWidget {
  const _DebugRecordCard({
    required this.record,
    required this.onCopyJson,
  });

  final TranslationDebugRecord record;
  final VoidCallback onCopyJson;

  String _formatTime(DateTime dt) {
    final local = dt.toLocal();
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final ss = local.second.toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final tokensLabel = (record.promptTokens != null ||
            record.outputTokens != null)
        ? 'in:${record.promptTokens ?? '-'} / cache:${record.cachedPromptTokens ?? '-'} / out:${record.outputTokens ?? '-'}'
        : 'ctx:${record.contextSize}';
    final sentenceTag = record.sentenceTotal > 1
        ? ' · 句 ${record.sentenceIndex + 1}/${record.sentenceTotal}'
        : '';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '#${record.id} · ${_formatTime(record.timestamp)}$sentenceTag',
                    style: theme.textTheme.labelLarge,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                Text(
                  '${record.elapsedMs} ms',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                IconButton(
                  tooltip: '复制本条 JSON',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  onPressed: onCopyJson,
                ),
              ],
            ),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _Badge(label: '风格:${record.styleId}'),
                _Badge(label: 'temp:${record.temperature.toStringAsFixed(1)}'),
                _Badge(label: 'topP:${record.topP}'),
                _Badge(label: 'topK:${record.topK}'),
                _Badge(label: 'pen:${record.penalty}'),
                _Badge(label: tokensLabel),
                if (record.foreignScriptRetried)
                  _Badge(
                    label: '外语重译',
                    color: theme.colorScheme.tertiaryContainer,
                  ),
                if (record.hasError)
                  _Badge(
                    label: '错误',
                    color: theme.colorScheme.errorContainer,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              record.sourceText,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (record.hasError) ...[
              const SizedBox(height: 4),
              Text(
                record.errorMessage!,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ] else if (record.finalOutput.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                record.finalOutput,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium,
              ),
            ],
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(top: 4),
              dense: true,
              title: Text(
                '查看完整 Prompt 与详情（${record.promptUser.length} 字符）',
                style: theme.textTheme.labelMedium,
              ),
              children: [
                _DetailBlock(
                  title: '块键 / 参数',
                  body:
                      'blockKey=${record.blockKey}\nmaxTokens=${record.maxTokens} · contextSize=${record.contextSize}',
                ),
                if (record.matchedFixedTerms.isNotEmpty)
                  _DetailBlock(
                    title: '命中固定术语 (${record.matchedFixedTerms.length})',
                    body: record.matchedFixedTerms.join('\n'),
                  ),
                if (record.matchedGuidanceTerms.isNotEmpty)
                  _DetailBlock(
                    title: '命中译法建议 (${record.matchedGuidanceTerms.length})',
                    body: record.matchedGuidanceTerms.join('\n'),
                  ),
                if (record.contextEntries.isNotEmpty)
                  _DetailBlock(
                    title: '上下文条目 (${record.contextEntries.length})',
                    body: record.contextEntries.join('\n'),
                  ),
                _DetailBlock(title: '完整输入 Prompt', body: record.promptUser),
                if (record.retryPromptUser != null)
                  _DetailBlock(
                    title: '外语重译 Prompt',
                    body: record.retryPromptUser!,
                  ),
                if (record.rawOutput != record.finalOutput &&
                    record.rawOutput.isNotEmpty)
                  _DetailBlock(title: '原始模型输出', body: record.rawOutput),
                if (record.repairs.isNotEmpty)
                  _DetailBlock(
                    title: '术语自动纠偏',
                    body: record.repairs.join('\n'),
                  ),
                if (record.warnings.isNotEmpty)
                  _DetailBlock(
                    title: '告警',
                    body: record.warnings.join('\n'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, this.color});

  final String label;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color ?? theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: theme.textTheme.labelSmall,
      ),
    );
  }
}

class _DetailBlock extends StatelessWidget {
  const _DetailBlock({required this.title, required this.body});

  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.primary,
            ),
          ),
          const SizedBox(height: 2),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.5,
              ),
              borderRadius: BorderRadius.circular(6),
            ),
            child: SelectableText(
              body,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}
