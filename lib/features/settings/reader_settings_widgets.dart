import 'package:material_ui/material_ui.dart';

import '../../core/widgets/app_segmented_button.dart';
import '../../data/repositories/book_repository.dart';
import '../../domain/reader/reader_interaction.dart';
import '../../domain/reader/reader_preferences.dart';
import '../../domain/reader/typography_settings.dart';

/// 阅读器设置与主页设置共用的三分段切换栏：「阅读」「布局」「翻译」。
class ReaderSettingsSegmentedBar extends StatelessWidget {
  const ReaderSettingsSegmentedBar({
    super.key,
    required this.selected,
    required this.onChanged,
  });

  final int selected;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return AppSegmentedButton<int>(
      expandedInsets: EdgeInsets.zero,
      segments: const [
        ButtonSegment(
          value: 0,
          icon: Icon(Icons.menu_book_outlined, size: 18),
          label: Text('阅读'),
        ),
        ButtonSegment(
          value: 1,
          icon: Icon(Icons.format_align_left_rounded, size: 18),
          label: Text('布局'),
        ),
        ButtonSegment(
          value: 2,
          icon: Icon(Icons.translate_rounded, size: 18),
          label: Text('翻译'),
        ),
      ],
      selected: {selected},
      onSelectionChanged: (values) => onChanged(values.first),
    );
  }
}

/// 标题 + 右侧紧凑下拉菜单行（用于字体、对齐方式等选项）。
class SettingDropdownRow<T> extends StatelessWidget {
  const SettingDropdownRow({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
  });

  final String label;
  final T value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: theme.textTheme.bodyLarge),
          ),
          const SizedBox(width: 12),
          DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withValues(
                alpha: 0.45,
              ),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: theme.colorScheme.outlineVariant,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<T>(
                  value: value,
                  isExpanded: false,
                  isDense: true,
                  items: items,
                  onChanged: (next) {
                    if (next != null) onChanged(next);
                  },
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 共用的「阅读」分页内容：分为「显示」与「操作」两段。
class ReaderReadingSettingsSection extends StatefulWidget {
  const ReaderReadingSettingsSection({
    super.key,
    required this.themeId,
    required this.onThemeChanged,
    required this.typography,
    required this.onTypographyChanged,
    required this.fontSize,
    required this.onFontSizeChanged,
    required this.brightness,
    this.onBrightnessPreview,
    required this.onBrightnessChanged,
    required this.showTopInfo,
    required this.onShowTopInfoChanged,
    required this.showBottomInfo,
    required this.onShowBottomInfoChanged,
    required this.verticalScroll,
    required this.onVerticalScrollChanged,
    required this.volumePaging,
    required this.onVolumePagingChanged,
    required this.edgePaging,
    required this.onEdgePagingChanged,
    required this.edgeLeftNext,
    required this.onEdgeLeftNextChanged,
    required this.toolbarHideSeconds,
    required this.onToolbarHideSecondsChanged,
    this.quickLookup = true,
    this.onQuickLookupChanged,
  });

  final String themeId;
  final ValueChanged<String> onThemeChanged;
  final TypographySettings typography;
  final ValueChanged<TypographySettings> onTypographyChanged;
  final double fontSize;
  final ValueChanged<double> onFontSizeChanged;
  final double brightness;
  final ValueChanged<double>? onBrightnessPreview;
  final ValueChanged<double> onBrightnessChanged;
  final bool showTopInfo;
  final ValueChanged<bool> onShowTopInfoChanged;
  final bool showBottomInfo;
  final ValueChanged<bool> onShowBottomInfoChanged;
  final bool verticalScroll;
  final ValueChanged<bool> onVerticalScrollChanged;
  final bool volumePaging;
  final ValueChanged<bool> onVolumePagingChanged;
  final bool edgePaging;
  final ValueChanged<bool> onEdgePagingChanged;
  final bool edgeLeftNext;
  final ValueChanged<bool> onEdgeLeftNextChanged;
  final double toolbarHideSeconds;
  final ValueChanged<double> onToolbarHideSecondsChanged;
  final bool quickLookup;
  final ValueChanged<bool>? onQuickLookupChanged;

  @override
  State<ReaderReadingSettingsSection> createState() =>
      _ReaderReadingSettingsSectionState();
}

class _ReaderReadingSettingsSectionState
    extends State<ReaderReadingSettingsSection> {
  late double _draftFontSize;
  int? _draftFontWeight;
  late double _draftBrightness;
  late double _lastBrightness;
  late double _draftToolbarSeconds;

  @override
  void initState() {
    super.initState();
    _draftFontSize = widget.fontSize
        .clamp(BookRepository.minFontSize, BookRepository.maxFontSize)
        .toDouble();
    _draftBrightness = widget.brightness;
    _lastBrightness = widget.brightness >= 0 ? widget.brightness : 0.5;
    _draftToolbarSeconds =
        widget.toolbarHideSeconds.clamp(0.0, 10.0).toDouble();
  }

  @override
  void didUpdateWidget(ReaderReadingSettingsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fontSize != widget.fontSize) {
      _draftFontSize = widget.fontSize
          .clamp(BookRepository.minFontSize, BookRepository.maxFontSize)
          .toDouble();
    }
    if (oldWidget.typography.fontWeight != widget.typography.fontWeight ||
        oldWidget.typography.fontFamily != widget.typography.fontFamily) {
      _draftFontWeight = null;
    }
    if (oldWidget.brightness != widget.brightness) {
      _draftBrightness = widget.brightness;
      if (widget.brightness >= 0) {
        _lastBrightness = widget.brightness;
      }
    }
    if (oldWidget.toolbarHideSeconds != widget.toolbarHideSeconds) {
      _draftToolbarSeconds =
          widget.toolbarHideSeconds.clamp(0.0, 10.0).toDouble();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fontMeta = widget.typography.fontFamily;
    final activeWeight = (_draftFontWeight ?? widget.typography.fontWeight)
        .clamp(fontMeta.minWeight, fontMeta.maxWeight);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('显示', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
        const Text('主题'),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (final preset in readerThemePresets)
              ChoiceChip(
                label: Text(preset.name),
                selected: widget.themeId == preset.id,
                onSelected: (_) => widget.onThemeChanged(preset.id),
              ),
          ],
        ),
        const SizedBox(height: 10),
        SettingDropdownRow<ReaderFontFamily>(
          label: '字体',
          value: fontMeta,
          items: [
            for (final family in ReaderFontFamily.values)
              DropdownMenuItem(
                value: family,
                child: Text(family.label),
              ),
          ],
          onChanged: (value) => widget.onTypographyChanged(
            widget.typography.copyWith(fontFamily: value),
          ),
        ),
        const SizedBox(height: 8),
        Text('字号：${_draftFontSize.round()}'),
        Slider(
          value: _draftFontSize,
          min: BookRepository.minFontSize,
          max: BookRepository.maxFontSize,
          divisions: (BookRepository.maxFontSize - BookRepository.minFontSize)
              .round(),
          onChanged: (value) =>
              setState(() => _draftFontSize = value.roundToDouble()),
          onChangeEnd: (value) {
            final next = value.roundToDouble();
            setState(() => _draftFontSize = next);
            widget.onFontSizeChanged(next);
          },
        ),
        if (widget.typography.supportsFontWeight) ...[
          Text('字重：$activeWeight'),
          Slider(
            value: activeWeight.toDouble(),
            min: fontMeta.minWeight.toDouble(),
            max: fontMeta.maxWeight.toDouble(),
            divisions:
                ((fontMeta.maxWeight - fontMeta.minWeight) ~/ 100).clamp(1, 10),
            onChanged: (value) => setState(
              () => _draftFontWeight = (value / 100).round() * 100,
            ),
            onChangeEnd: (value) {
              final next = ((value / 100).round() * 100)
                  .clamp(fontMeta.minWeight, fontMeta.maxWeight);
              setState(() => _draftFontWeight = null);
              widget.onTypographyChanged(
                widget.typography.copyWith(fontWeight: next),
              );
            },
          ),
        ],
        Text(
          '亮度：${_draftBrightness < 0 ? '跟随系统' : '${(_draftBrightness * 100).round()}%'}',
        ),
        Slider(
          value: _draftBrightness < 0 ? 0 : _draftBrightness,
          min: 0,
          max: 1,
          onChanged: (value) {
            final stepped = (value * 100).round() / 100;
            _lastBrightness = stepped;
            setState(() => _draftBrightness = stepped);
            widget.onBrightnessPreview?.call(stepped);
          },
          onChangeEnd: (value) {
            final stepped = (value * 100).round() / 100;
            _lastBrightness = stepped;
            setState(() => _draftBrightness = stepped);
            widget.onBrightnessChanged(stepped);
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('亮度跟随系统'),
          value: _draftBrightness < 0,
          onChanged: (followSystem) {
            if (followSystem) {
              setState(() => _draftBrightness = -1);
              widget.onBrightnessChanged(-1);
            } else {
              final restore = _lastBrightness <= 0 ? 0.5 : _lastBrightness;
              setState(() => _draftBrightness = restore);
              widget.onBrightnessPreview?.call(restore);
              widget.onBrightnessChanged(restore);
            }
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('显示顶部信息（书名·章节）'),
          value: widget.showTopInfo,
          onChanged: widget.onShowTopInfoChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('显示底部信息（进度）'),
          value: widget.showBottomInfo,
          onChanged: widget.onShowBottomInfoChanged,
        ),
        const Divider(),
        Text('操作', style: theme.textTheme.titleSmall),
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('快捷查词'),
          value: widget.quickLookup,
          onChanged: widget.onQuickLookupChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('上下滚动'),
          value: widget.verticalScroll,
          onChanged: widget.onVerticalScrollChanged,
        ),
        if (!widget.verticalScroll)
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Column(
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('音量键翻页'),
                  value: widget.volumePaging,
                  onChanged: widget.onVolumePagingChanged,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('点击边缘翻页'),
                  value: widget.edgePaging,
                  onChanged: widget.onEdgePagingChanged,
                ),
                if (widget.edgePaging)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('点击屏幕左侧进入下一页'),
                    value: widget.edgeLeftNext,
                    onChanged: widget.onEdgeLeftNextChanged,
                  ),
              ],
            ),
          ),
        Text(
          _draftToolbarSeconds <= 0
              ? '工具栏自动隐藏：禁用'
              : '工具栏自动隐藏：${_draftToolbarSeconds.toStringAsFixed(1)} 秒',
        ),
        Slider(
          value: _draftToolbarSeconds,
          min: 0,
          max: 10,
          divisions: 20,
          onChanged: (value) => setState(() => _draftToolbarSeconds = value),
          onChangeEnd: widget.onToolbarHideSecondsChanged,
        ),
      ],
    );
  }
}

/// 共用的「翻译」设置项：翻译模式、同时排队翻译数、隐藏译文、双击翻译段落，以及阅读器内的清理缓存操作。
class ReaderTranslationSettingsSection extends StatefulWidget {
  const ReaderTranslationSettingsSection({
    super.key,
    required this.translationMode,
    required this.onTranslationModeChanged,
    this.translationQueueSize = ReaderPreferences.defaultTranslationQueueSize,
    this.onTranslationQueueSizeChanged,
    required this.hideTranslations,
    required this.onHideTranslationsChanged,
    required this.doubleTapAction,
    required this.onDoubleTapActionChanged,
    this.onClearBookCache,
  });

  final bool translationMode;
  final ValueChanged<bool> onTranslationModeChanged;
  final int translationQueueSize;
  final ValueChanged<int>? onTranslationQueueSizeChanged;
  final bool hideTranslations;
  final ValueChanged<bool> onHideTranslationsChanged;
  final String doubleTapAction;
  final ValueChanged<String> onDoubleTapActionChanged;
  final VoidCallback? onClearBookCache;

  @override
  State<ReaderTranslationSettingsSection> createState() =>
      _ReaderTranslationSettingsSectionState();
}

class _ReaderTranslationSettingsSectionState
    extends State<ReaderTranslationSettingsSection> {
  late int _draftQueueSize;

  @override
  void initState() {
    super.initState();
    _draftQueueSize = widget.translationQueueSize.clamp(
      ReaderPreferences.minTranslationQueueSize,
      ReaderPreferences.maxTranslationQueueSize,
    );
  }

  @override
  void didUpdateWidget(ReaderTranslationSettingsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.translationQueueSize != widget.translationQueueSize) {
      _draftQueueSize = widget.translationQueueSize.clamp(
        ReaderPreferences.minTranslationQueueSize,
        ReaderPreferences.maxTranslationQueueSize,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('翻译模式'),
          value: widget.translationMode,
          onChanged: widget.onTranslationModeChanged,
        ),
        Text('同时排队翻译数：$_draftQueueSize 段'),
        Slider(
          value: _draftQueueSize.toDouble(),
          min: ReaderPreferences.minTranslationQueueSize.toDouble(),
          max: ReaderPreferences.maxTranslationQueueSize.toDouble(),
          divisions: ReaderPreferences.maxTranslationQueueSize -
              ReaderPreferences.minTranslationQueueSize,
          onChanged: (value) =>
              setState(() => _draftQueueSize = value.round()),
          onChangeEnd: (value) {
            final next = value.round().clamp(
              ReaderPreferences.minTranslationQueueSize,
              ReaderPreferences.maxTranslationQueueSize,
            );
            setState(() => _draftQueueSize = next);
            widget.onTranslationQueueSizeChanged?.call(next);
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('隐藏译文'),
          value: widget.hideTranslations,
          onChanged: widget.onHideTranslationsChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('双击翻译段落'),
          value: widget.doubleTapAction == 'translate',
          onChanged: (value) =>
              widget.onDoubleTapActionChanged(value ? 'translate' : 'lookup'),
        ),
        if (widget.onClearBookCache != null) ...[
          const Divider(),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('清理本书译文缓存'),
            trailing: const Icon(Icons.delete_sweep_outlined),
            onTap: widget.onClearBookCache,
          ),
        ],
      ],
    );
  }
}
