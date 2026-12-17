import 'package:material_ui/material_ui.dart';

/// 统一的顶部分栏切换条：与术语库页面的 Material 3 `TabBar` 风格保持一致。
class AppSectionTabBar extends StatefulWidget {
  const AppSectionTabBar({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
    this.subtitles,
    this.isScrollable = false,
  });

  final List<String> labels;
  final List<String?>? subtitles;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final bool isScrollable;

  @override
  State<AppSectionTabBar> createState() => _AppSectionTabBarState();
}

class _AppSectionTabBarState extends State<AppSectionTabBar>
    with TickerProviderStateMixin {
  late TabController _controller;

  int get _clampedSelected => widget.labels.isEmpty
      ? 0
      : widget.selectedIndex.clamp(0, widget.labels.length - 1);

  void _initController() {
    _controller = TabController(
      length: widget.labels.length,
      vsync: this,
      initialIndex: _clampedSelected,
    );
  }

  @override
  void initState() {
    super.initState();
    _initController();
  }

  @override
  void didUpdateWidget(AppSectionTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.labels.length != widget.labels.length) {
      _controller.dispose();
      _initController();
      return;
    }
    final next = _clampedSelected;
    if (_controller.index != next) {
      _controller.animateTo(next);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final subtitles = widget.subtitles;
    final hasSubtitles = subtitles != null &&
        subtitles.any((s) => s != null && s.trim().isNotEmpty);
    return TabBar(
      controller: _controller,
      isScrollable: widget.isScrollable,
      dividerHeight: 1,
      onTap: widget.onChanged,
      tabs: [
        for (var i = 0; i < widget.labels.length; i++)
          _buildTab(
            label: widget.labels[i],
            subtitle:
                (subtitles != null && i < subtitles.length) ? subtitles[i] : null,
            hasSubtitles: hasSubtitles,
          ),
      ],
    );
  }

  Widget _buildTab({
    required String label,
    required String? subtitle,
    required bool hasSubtitles,
  }) {
    if (!hasSubtitles) {
      return Tab(text: label);
    }
    final cleanSub = subtitle?.trim();
    return Tab(
      height: 52,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (cleanSub != null && cleanSub.isNotEmpty) ...[
            const SizedBox(height: 2),
            Opacity(
              opacity: 0.72,
              child: Text(
                cleanSub,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  height: 1.1,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
