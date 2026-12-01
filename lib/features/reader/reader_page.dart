import 'package:material_ui/material_ui.dart';
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';

class ReaderPage extends StatefulWidget {
  const ReaderPage({
    super.key,
    required this.title,
    required this.source,
    this.initialCfi,
    this.onCfiChanged,
  });

  final String title;
  final EpubSource source;
  final String? initialCfi;
  final ValueChanged<String>? onCfiChanged;

  @override
  State<ReaderPage> createState() => _ReaderPageState();
}

class _ReaderPageState extends State<ReaderPage> {
  final EpubController _controller = EpubController();
  String? _currentCfi;
  double _progress = 0;
  int? _chapterPage;
  int? _chapterTotalPages;
  bool _loaded = false;
  bool _showControls = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: 'CFI 调试信息',
            onPressed: _showCfiDialog,
            icon: const Icon(Icons.link_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                EpubViewer(
                  epubController: _controller,
                  epubSource: widget.source,
                  initialCfi: widget.initialCfi,
                  useLocalServer: false,
                  displaySettings: EpubDisplaySettings(
                    fontSize: 18,
                    flow: EpubFlow.paginated,
                    snap: true,
                    allowScriptedContent: false,
                    theme: EpubTheme.light(),
                  ),
                  onEpubLoaded: () {
                    setState(() => _loaded = true);
                  },
                  onRelocated: (location) {
                    _currentCfi = location.startCfi;
                    widget.onCfiChanged?.call(location.startCfi);
                    if (!mounted) return;
                    setState(() {
                      _progress = location.progress;
                      _chapterPage = location.chapterPage;
                      _chapterTotalPages = location.chapterTotalPages;
                    });
                  },
                  onLoadError: (error) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('打开失败：${error.message}')),
                    );
                  },
                ),
                if (!_loaded)
                  const ColoredBox(
                    color: Color(0xFFF6F0E4),
                    child: Center(child: CircularProgressIndicator()),
                  ),
              ],
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            child: _showControls
                ? _ReaderControls(
                    progress: _progress,
                    chapterPage: _chapterPage,
                    chapterTotalPages: _chapterTotalPages,
                    onPrev: _controller.prev,
                    onNext: _controller.next,
                    onToggle: () => setState(() => _showControls = false),
                  )
                : Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 16, bottom: 8),
                      child: IconButton.filledTonal(
                        tooltip: '显示控制栏',
                        onPressed: () => setState(() => _showControls = true),
                        icon: const Icon(Icons.keyboard_arrow_up_rounded),
                      ),
                    ),
                  ),
          ),
        ],
      ),
      backgroundColor: theme.scaffoldBackgroundColor,
    );
  }

  void _showCfiDialog() {
    showDialog<void>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('CFI'),
        content: SelectableText(
          _currentCfi ?? widget.initialCfi ?? '尚未获得 CFI',
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }
}

class _ReaderControls extends StatelessWidget {
  const _ReaderControls({
    required this.progress,
    required this.chapterPage,
    required this.chapterTotalPages,
    required this.onPrev,
    required this.onNext,
    required this.onToggle,
  });

  final double progress;
  final int? chapterPage;
  final int? chapterTotalPages;
  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final pageLabel = chapterPage != null && chapterTotalPages != null
        ? '第 $chapterPage / $chapterTotalPages 页'
        : '阅读中';
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: BoxDecoration(
          color: Theme.of(context).scaffoldBackgroundColor,
          border: Border(
            top: BorderSide(color: Theme.of(context).dividerColor),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            LinearProgressIndicator(
              value: progress.clamp(0, 1),
              minHeight: 2,
              backgroundColor:
                  Theme.of(context).colorScheme.surfaceContainerHighest,
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  onPressed: onPrev,
                  tooltip: '上一页',
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        pageLabel,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      Text(
                        '${(progress * 100).toStringAsFixed(1)}%',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: onNext,
                  tooltip: '下一页',
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
                IconButton(
                  onPressed: onToggle,
                  tooltip: '隐藏控制栏',
                  icon: const Icon(Icons.keyboard_arrow_down_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
