import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../core/widgets/app_toast.dart';
import '../../data/services/translation/model_benchmark_service.dart';

class ModelBenchmarkPage extends ConsumerStatefulWidget {
  const ModelBenchmarkPage({super.key});

  @override
  ConsumerState<ModelBenchmarkPage> createState() => _ModelBenchmarkPageState();
}

class _ModelBenchmarkPageState extends ConsumerState<ModelBenchmarkPage> {
  bool _running = false;
  bool _cancelled = false;
  BenchmarkProgress? _progress;
  ModelBenchmarkReport? _report;
  String? _error;

  Future<void> _startBenchmark() async {
    if (_running) return;
    setState(() {
      _running = true;
      _cancelled = false;
      _error = null;
      _report = null;
      _progress = const BenchmarkProgress(
        stage: '初始化',
        completedSteps: 0,
        totalSteps: 120,
        message: '准备启动基准测试…',
      );
    });

    final service = ModelBenchmarkService(
      modelManager: ref.read(modelManagerProvider),
      engine: ref.read(llamaEngineProvider),
    );

    try {
      final report = await service.runFullBenchmark(
        isCancelled: () => _cancelled || !mounted,
        onProgress: (p) {
          if (!mounted) return;
          setState(() => _progress = p);
        },
      );
      if (!mounted) return;
      setState(() {
        _running = false;
        _report = report;
      });
    } on BenchmarkCancelled {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = '基准测试已取消';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = '$error';
      });
    }
  }

  Future<void> _exportReport(ModelBenchmarkReport report) async {
    try {
      final bytes = utf8.encode(report.markdown);
      final saved = await FilePicker.saveFile(
        dialogTitle: '导出基准测试报告',
        fileName: 'p25_benchmark_report.md',
        bytes: bytes,
        mimeType: 'text/markdown',
      );
      if (!mounted || saved == null) return;
      showAppToast(context, '已导出基准测试报告');
    } catch (error) {
      if (!mounted) return;
      showAppToast(context, '导出失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final progress = _progress;
    final report = _report;

    return Scaffold(
      appBar: AppBar(
        title: const Text('本地模型基准测试'),
        actions: [
          if (report != null) ...[
            IconButton(
              tooltip: '复制报告',
              onPressed: () {
                Clipboard.setData(ClipboardData(text: report.markdown));
                showAppToast(context, '已复制 Markdown 报告');
              },
              icon: const Icon(Icons.copy_rounded),
            ),
            IconButton(
              tooltip: '导出报告',
              onPressed: () => unawaited(_exportReport(report)),
              icon: const Icon(Icons.file_upload_outlined),
            ),
          ],
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '20 句真机对照实验',
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '测试 Prefix Cache（user 与 system 世界书前缀）、温度采样（0/0.3/0.7）、'
                    '句内格式标签（<s1> 与 <i>）、Q8_0 KV + FlashAttention 加速以及 Vulkan GPU 回退。'
                    '全流程约需 2–4 分钟。',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: _running ? null : _startBenchmark,
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text(_running ? '测试运行中…' : '开始基准测试'),
                      ),
                      if (_running)
                        OutlinedButton.icon(
                          onPressed: () => setState(() => _cancelled = true),
                          icon: const Icon(Icons.stop_rounded),
                          label: const Text('中止'),
                        ),
                    ],
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 14),
                    LinearProgressIndicator(value: progress.fraction),
                    const SizedBox(height: 8),
                    Text(
                      '${progress.completedSteps}/${progress.totalSteps} · ${progress.message}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          if (report != null) ...[
            const SizedBox(height: 14),
            if (report.savedMarkdownPath != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  '报告已保存至：${report.savedMarkdownPath}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SelectableText(
                  report.markdown,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.45,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
