import 'package:material_ui/material_ui.dart';

import '../../domain/reader/navigation/book_search.dart';

/// Right-side drawer (`Scaffold.endDrawer`) for full-book original-text search,
/// mirroring `_TocDrawer`'s visual style and keeping query/matches across
/// open/close transitions so the top search bar can resume back here seamlessly.
class BookSearchDrawer extends StatefulWidget {
  const BookSearchDrawer({
    super.key,
    required this.query,
    required this.matches,
    required this.groups,
    required this.truncated,
    required this.activeMatchIndex,
    required this.isOpen,
    required this.onQueryChanged,
    required this.onSelectMatch,
    required this.onClearSearch,
  });

  final String query;
  final List<BookSearchMatch> matches;
  final List<BookSearchChapterGroup> groups;
  final bool truncated;
  final int activeMatchIndex;
  final bool isOpen;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<int> onSelectMatch;
  final VoidCallback onClearSearch;

  @override
  State<BookSearchDrawer> createState() => _BookSearchDrawerState();
}

sealed class _DrawerSearchRow {}

class _DrawerHeaderRow extends _DrawerSearchRow {
  _DrawerHeaderRow(this.group);

  final BookSearchChapterGroup group;
}

class _DrawerMatchRow extends _DrawerSearchRow {
  _DrawerMatchRow(this.match, this.flatIndex);

  final BookSearchMatch match;
  final int flatIndex;
}

class _BookSearchDrawerState extends State<BookSearchDrawer> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.query);
    if (widget.isOpen) {
      _focusSearchField();
    }
  }

  @override
  void didUpdateWidget(covariant BookSearchDrawer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != oldWidget.query && widget.query != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
    }
    if (!oldWidget.isOpen && widget.isOpen) {
      if (_controller.text != widget.query) {
        _controller.value = TextEditingValue(
          text: widget.query,
          selection: TextSelection.collapsed(offset: widget.query.length),
        );
      }
      _focusSearchField();
    }
  }

  void _focusSearchField() {
    if (widget.query.isNotEmpty && widget.matches.isNotEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.isOpen) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  List<_DrawerSearchRow> _buildRows() {
    final rows = <_DrawerSearchRow>[];
    var flatIndex = 0;
    for (final group in widget.groups) {
      rows.add(_DrawerHeaderRow(group));
      for (final match in group.matches) {
        rows.add(_DrawerMatchRow(match, flatIndex));
        flatIndex++;
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final trimmedQuery = widget.query.trim();
    final rows = _buildRows();

    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '书内搜索',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (widget.matches.isNotEmpty)
                    Text(
                      widget.truncated
                          ? '前 ${widget.matches.length} 处'
                          : '${widget.matches.length} 处',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                textInputAction: TextInputAction.search,
                onChanged: widget.onQueryChanged,
                onSubmitted: widget.onQueryChanged,
                decoration: InputDecoration(
                  hintText: '搜索本书原文…',
                  prefixIcon: const Icon(Icons.search, size: 20),
                  suffixIcon: _controller.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: '清空',
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _controller.clear();
                            widget.onClearSearch();
                            _focusNode.requestFocus();
                          },
                        ),
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: trimmedQuery.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          '输入英文关键词搜索全书原文\n（忽略大小写，按章节分组展示）',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : rows.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          '未找到“${trimmedQuery.length > 36 ? '${trimmedQuery.substring(0, 36)}…' : trimmedQuery}”的匹配原文',
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 20),
                      itemCount: rows.length,
                      itemBuilder: (context, index) {
                        final row = rows[index];
                        if (row is _DrawerHeaderRow) {
                          return Padding(
                            padding: const EdgeInsets.fromLTRB(6, 12, 6, 4),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    row.group.chapterTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${row.group.matches.length} 处',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                        final matchRow = row as _DrawerMatchRow;
                        final match = matchRow.match;
                        final isActive =
                            matchRow.flatIndex == widget.activeMatchIndex;
                        final before = match.snippet.substring(
                          0,
                          match.snippetMatchStart,
                        );
                        final hit = match.snippet.substring(
                          match.snippetMatchStart,
                          match.snippetMatchEnd,
                        );
                        final after = match.snippet.substring(
                          match.snippetMatchEnd,
                        );
                        return ListTile(
                          dense: true,
                          selected: isActive,
                          selectedTileColor:
                              scheme.secondaryContainer.withValues(alpha: 0.45),
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          title: Text.rich(
                            TextSpan(
                              style: theme.textTheme.bodyMedium,
                              children: [
                                TextSpan(text: before),
                                TextSpan(
                                  text: hit,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    color: scheme.onPrimaryContainer,
                                    backgroundColor: scheme.primaryContainer,
                                  ),
                                ),
                                TextSpan(text: after),
                              ],
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: () => widget.onSelectMatch(matchRow.flatIndex),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Top floating single-row search bar shown during an active book-search
/// session. Displays a truncated query + right-aligned `active/total` counter
/// alongside compact navigation controls, and expands its inline `TextField`
/// when focused (hiding secondary nav buttons) with bidirectional query sync.
class BookSearchSessionBar extends StatefulWidget {
  const BookSearchSessionBar({
    super.key,
    required this.query,
    required this.activeMatchIndex,
    required this.totalMatches,
    required this.onQueryChanged,
    required this.onPrevious,
    required this.onNext,
    required this.onOpenDrawer,
    required this.onClose,
    this.focusNode,
  });

  final String query;
  final int activeMatchIndex;
  final int totalMatches;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onOpenDrawer;
  final VoidCallback onClose;
  final FocusNode? focusNode;

  @override
  State<BookSearchSessionBar> createState() => _BookSearchSessionBarState();
}

class _BookSearchSessionBarState extends State<BookSearchSessionBar> {
  late final TextEditingController _controller;
  FocusNode? _ownedFocusNode;
  bool _focused = false;

  FocusNode get _effectiveFocusNode => widget.focusNode ?? _ownedFocusNode!;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.query);
    if (widget.focusNode == null) {
      _ownedFocusNode = FocusNode();
    }
    _effectiveFocusNode.addListener(_handleFocusChanged);
    _focused = _effectiveFocusNode.hasFocus;
  }

  @override
  void didUpdateWidget(covariant BookSearchSessionBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.focusNode != oldWidget.focusNode) {
      (oldWidget.focusNode ?? _ownedFocusNode)?.removeListener(
        _handleFocusChanged,
      );
      if (widget.focusNode != null) {
        _ownedFocusNode?.dispose();
        _ownedFocusNode = null;
      } else {
        _ownedFocusNode ??= FocusNode();
      }
      _effectiveFocusNode.addListener(_handleFocusChanged);
      _focused = _effectiveFocusNode.hasFocus;
    }
    if (widget.query != oldWidget.query && widget.query != _controller.text) {
      _controller.value = TextEditingValue(
        text: widget.query,
        selection: TextSelection.collapsed(offset: widget.query.length),
      );
    }
  }

  void _handleFocusChanged() {
    if (!mounted) return;
    final hasFocus = _effectiveFocusNode.hasFocus;
    if (_focused != hasFocus) {
      setState(() => _focused = hasFocus);
    }
  }

  void _expandAndFocus() {
    if (!_focused) {
      setState(() => _focused = true);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _effectiveFocusNode.requestFocus();
      }
    });
  }

  void _collapseFocus() {
    _effectiveFocusNode.unfocus();
    if (_focused && mounted) {
      setState(() => _focused = false);
    }
  }

  @override
  void dispose() {
    _effectiveFocusNode.removeListener(_handleFocusChanged);
    _ownedFocusNode?.dispose();
    _controller.dispose();
    super.dispose();
  }

  Widget _compactIconButton({
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 32, height: 34),
      visualDensity: VisualDensity.compact,
      iconSize: 20,
      icon: Icon(icon),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final countText = widget.totalMatches <= 0
        ? '0/0'
        : '${widget.activeMatchIndex.clamp(0, widget.totalMatches - 1) + 1}/${widget.totalMatches}';
    final countStyle = theme.textTheme.labelMedium?.copyWith(
      color: scheme.onSurfaceVariant,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final trimmedQuery = widget.query.trim();

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {},
      child: Material(
        color: scheme.surfaceContainerHigh,
        elevation: 4,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.fromLTRB(6, 5, 4, 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.55),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: _focused
                    ? Container(
                        padding: const EdgeInsets.only(left: 10, right: 8),
                        decoration: BoxDecoration(
                          color: scheme.surface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: scheme.primary,
                            width: 1.2,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.search_rounded,
                              size: 16,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: TextField(
                                controller: _controller,
                                focusNode: _effectiveFocusNode,
                                maxLines: 1,
                                textInputAction: TextInputAction.search,
                                onChanged: (value) {
                                  setState(() {});
                                  widget.onQueryChanged(value);
                                },
                                onSubmitted: (_) => _collapseFocus(),
                                style: theme.textTheme.bodyMedium,
                                decoration: const InputDecoration(
                                  hintText: '搜索本书原文…',
                                  filled: false,
                                  border: InputBorder.none,
                                  enabledBorder: InputBorder.none,
                                  focusedBorder: InputBorder.none,
                                  disabledBorder: InputBorder.none,
                                  isDense: true,
                                  contentPadding: EdgeInsets.symmetric(
                                    vertical: 7,
                                  ),
                                ),
                              ),
                            ),
                            if (_controller.text.isNotEmpty)
                              IconButton(
                                tooltip: '清空',
                                onPressed: () {
                                  _controller.clear();
                                  setState(() {});
                                  widget.onQueryChanged('');
                                },
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 24,
                                  height: 28,
                                ),
                                visualDensity: VisualDensity.compact,
                                iconSize: 16,
                                icon: const Icon(Icons.cancel_rounded),
                              ),
                            const SizedBox(width: 4),
                            Text(countText, maxLines: 1, style: countStyle),
                          ],
                        ),
                      )
                    : Material(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(10),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: _expandAndFocus,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: scheme.outlineVariant.withValues(
                                  alpha: 0.65,
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.search_rounded,
                                  size: 16,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    trimmedQuery.isEmpty
                                        ? '搜索本书原文…'
                                        : widget.query,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: trimmedQuery.isEmpty
                                          ? scheme.onSurfaceVariant
                                          : null,
                                      fontWeight: trimmedQuery.isEmpty
                                          ? FontWeight.w400
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(countText, maxLines: 1, style: countStyle),
                              ],
                            ),
                          ),
                        ),
                      ),
              ),
              const SizedBox(width: 2),
              if (_focused) ...[
                _compactIconButton(
                  tooltip: '完成',
                  icon: Icons.check_rounded,
                  onPressed: _collapseFocus,
                ),
                _compactIconButton(
                  tooltip: '关闭搜索模式',
                  icon: Icons.close_rounded,
                  onPressed: () {
                    _collapseFocus();
                    widget.onClose();
                  },
                ),
              ] else ...[
                _compactIconButton(
                  tooltip: '上一个',
                  icon: Icons.keyboard_arrow_up_rounded,
                  onPressed: widget.totalMatches > 0 ? widget.onPrevious : null,
                ),
                _compactIconButton(
                  tooltip: '下一个',
                  icon: Icons.keyboard_arrow_down_rounded,
                  onPressed: widget.totalMatches > 0 ? widget.onNext : null,
                ),
                _compactIconButton(
                  tooltip: '返回搜索页面',
                  icon: Icons.manage_search_rounded,
                  onPressed: widget.onOpenDrawer,
                ),
                _compactIconButton(
                  tooltip: '关闭搜索模式',
                  icon: Icons.close_rounded,
                  onPressed: widget.onClose,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
