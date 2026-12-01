import 'package:material_ui/material_ui.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置与诊断')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          _Section(
            title: '本地模型',
            children: const [
              _KeyValueRow('模型', 'Hy-MT3-1.8B-Q8_0.gguf'),
              _KeyValueRow('量化', 'Q8_0 · 1.78 GiB'),
              _KeyValueRow('架构', 'hunyuan-dense · 32 层'),
              _KeyValueRow('运行时', 'llamadart 0.23.1 / llama.cpp'),
              _KeyValueRow('默认上下文', '4096 tokens'),
              SizedBox(height: 8),
              Text(
                'P0.0 先用 Windows 冒烟验证模型；P0.2 接入 Android 应用内推理。'
                '模型通过文件选择器或 adb push 放入应用私有目录，不打包进 APK。',
              ),
            ],
          ),
          const SizedBox(height: 16),
          _Section(
            title: '注入预算（硬限制）',
            children: const [
              _KeyValueRow('世界书摘要', '≤ 1000 字符'),
              _KeyValueRow('章节上下文', '≤ 2000 字符'),
              _KeyValueRow('本段术语', '≤ 10 条'),
              _KeyValueRow('单条术语', '≤ 150 字符'),
              SizedBox(height: 8),
              Text('P0 只启用术语注入；世界书与章节上下文在 P1 接入。'),
            ],
          ),
          const SizedBox(height: 16),
          _Section(
            title: '离线与隐私',
            children: const [
              Text('默认不发起外部网络请求，不使用付费 API，不需要 API Key。'),
              SizedBox(height: 6),
              Text('原始 EPUB 不被改写；导入后只读，标注/译文/术语写入独立数据库。'),
            ],
          ),
          const SizedBox(height: 16),
          _Section(
            title: '许可证',
            children: const [
              _KeyValueRow('Flutter', 'BSD-3-Clause'),
              _KeyValueRow('flutter_epub_viewer', 'BSD-3-Clause'),
              _KeyValueRow('llamadart', 'MIT'),
              _KeyValueRow('llama.cpp', 'MIT'),
              _KeyValueRow('Hy-MT3', 'Apache-2.0'),
            ],
          ),
        ],
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          Expanded(
            child: Text(value, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ],
      ),
    );
  }
}
