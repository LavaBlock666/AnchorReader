import 'package:material_ui/material_ui.dart';

import '../../app/palette.dart';
import '../../core/widgets/app_section_tab_bar.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/compact_option_row.dart';
import '../../data/repositories/book_repository.dart';
import '../../domain/reader/first_line_indent.dart';
import '../../domain/reader/font_config.dart';
import '../../domain/reader/lookup_menu.dart';
import '../../domain/reader/reader_annotations.dart';
import '../../domain/reader/reader_display_config.dart';
import '../../domain/reader/reader_preferences.dart';
import '../../domain/reader/translation_block_style.dart';
import '../../domain/reader/translation_typography.dart';
import '../../domain/translation/model_runtime_config.dart';
import '../../domain/translation/sentence_splitter.dart';
import '../../domain/translation/translation_options_config.dart';
import '../../domain/translation/translation_style.dart';
import '../../domain/reader/typography_settings.dart';
import '../../domain/theme/app_theme_config.dart';
import '../favorites/lookup_menu_settings_page.dart';
import 'font_picker_widgets.dart';
import 'prompt_template_editor_page.dart';

/// 阅读器设置与主页设置共用的分段切换栏。
/// - 书内快捷设置默认使用 3 分栏：`阅读 / 排版 / 翻译`；
/// - 全局设置页传入 4 分栏：`阅读 / 排版 / 翻译 / 通用`。
class ReaderSettingsSegmentedBar extends StatelessWidget {
  const ReaderSettingsSegmentedBar({
    super.key,
    required this.selected,
    required this.onChanged,
    this.labels = const ['阅读', '排版', '翻译'],
  });

  final int selected;
  final ValueChanged<int> onChanged;
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    return AppSectionTabBar(
      labels: labels,
      selectedIndex: selected,
      onChanged: onChanged,
    );
  }
}

/// 可复用的正文字体、字号、字重与本地字体管理区。
class ReaderBodyFontSection extends StatefulWidget {
  const ReaderBodyFontSection({
    super.key,
    required this.uiFontId,
    required this.typography,
    required this.onTypographyChanged,
    required this.fontSize,
    required this.onFontSizeChanged,
    this.customFonts = const <CustomFontEntry>[],
    this.onManageCustomFonts,
    this.showHeader = false,
  });

  final String uiFontId;
  final TypographySettings typography;
  final ValueChanged<TypographySettings> onTypographyChanged;
  final double fontSize;
  final ValueChanged<double> onFontSizeChanged;
  final List<CustomFontEntry> customFonts;
  final VoidCallback? onManageCustomFonts;
  final bool showHeader;

  @override
  State<ReaderBodyFontSection> createState() => _ReaderBodyFontSectionState();
}

class _ReaderBodyFontSectionState extends State<ReaderBodyFontSection> {
  late double _draftFontSize;
  int? _draftFontWeight;

  @override
  void initState() {
    super.initState();
    _draftFontSize = widget.fontSize
        .clamp(BookRepository.minFontSize, BookRepository.maxFontSize)
        .toDouble();
  }

  @override
  void didUpdateWidget(ReaderBodyFontSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fontSize != widget.fontSize) {
      _draftFontSize = widget.fontSize
          .clamp(BookRepository.minFontSize, BookRepository.maxFontSize)
          .toDouble();
    }
    if (oldWidget.typography.fontWeight != widget.typography.fontWeight ||
        oldWidget.typography.fontId != widget.typography.fontId ||
        oldWidget.uiFontId != widget.uiFontId) {
      _draftFontWeight = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final effectiveBodyFontId = AppFontCatalog.resolveEffectiveBodyFontId(
      widget.typography.fontId,
      widget.uiFontId,
    );
    final supportsWeight = AppFontCatalog.supportsFontWeightForId(
      effectiveBodyFontId,
      widget.customFonts,
    );
    final (minWeight, maxWeight) = AppFontCatalog.weightBoundsForId(
      effectiveBodyFontId,
      widget.customFonts,
    );
    final activeWeight = (_draftFontWeight ?? widget.typography.fontWeight)
        .clamp(minWeight, maxWeight);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showHeader) const SettingsSectionHeader('正文字体', showTopDivider: false),
        FontPickerDropdownRow(
          label: '正文字体',
          tier: FontPickerTier.body,
          value: widget.typography.fontId,
          customFonts: widget.customFonts,
          onChanged: (value) => widget.onTypographyChanged(
            widget.typography.copyWith(fontId: value),
          ),
        ),
        if (widget.onManageCustomFonts != null)
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              onPressed: widget.onManageCustomFonts,
              icon: const Icon(Icons.font_download_outlined, size: 16),
              label: Text(
                widget.customFonts.isEmpty
                    ? '导入本地字体…'
                    : '管理本地字体（${widget.customFonts.length}）',
              ),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
              ),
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
        if (supportsWeight) ...[
          Text('字重：$activeWeight'),
          Slider(
            value: activeWeight.toDouble(),
            min: minWeight.toDouble(),
            max: maxWeight.toDouble(),
            divisions: ((maxWeight - minWeight) ~/ 100).clamp(1, 10),
            onChanged: (value) => setState(
              () => _draftFontWeight = (value / 100).round() * 100,
            ),
            onChangeEnd: (value) {
              final next = ((value / 100).round() * 100)
                  .clamp(minWeight, maxWeight);
              setState(() => _draftFontWeight = null);
              widget.onTypographyChanged(
                widget.typography.copyWith(fontWeight: next),
              );
            },
          ),
        ],
      ],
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

/// 设置界面小分类标题：带可配置顶部分割线与浅色字体。
class SettingsSectionHeader extends StatelessWidget {
  const SettingsSectionHeader(
    this.title, {
    super.key,
    this.showTopDivider = true,
  });

  final String title;
  final bool showTopDivider;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showTopDivider) const Divider(),
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
  }
}

/// 共用的「阅读」分页内容：分为「显示」与「操作」两段。
class ReaderReadingSettingsSection extends StatefulWidget {
  const ReaderReadingSettingsSection({
    super.key,
    required this.themeId,
    required this.onThemeChanged,
    this.customTheme = CustomThemeConfig.defaults,
    this.onEditCustomTheme,
    this.uiFontId = AppFontCatalog.systemId,
    this.onUiFontChanged,
    this.customFonts = const <CustomFontEntry>[],
    this.onManageCustomFonts,
    required this.typography,
    required this.onTypographyChanged,
    required this.fontSize,
    required this.onFontSizeChanged,
    required this.brightness,
    this.onBrightnessPreview,
    required this.onBrightnessChanged,
    this.statusBarMode = StatusBarMode.native,
    this.onStatusBarModeChanged,
    this.topInfoPlacement = TopInfoPlacement.pageTop,
    this.onTopInfoPlacementChanged,
    this.bottomInfoLayout = BottomInfoLayout.centered,
    this.onBottomInfoLayoutChanged,
    this.scrollInfoMode = ScrollInfoMode.hidden,
    this.onScrollInfoModeChanged,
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
    this.suppressShortLinks = true,
    this.onSuppressShortLinksChanged,
    this.defaultHighlightColor = HighlightColor.amber,
    this.onDefaultHighlightColorChanged,
    this.showBodyFontControls = true,
  });

  final String themeId;
  final ValueChanged<String> onThemeChanged;
  final CustomThemeConfig customTheme;
  final VoidCallback? onEditCustomTheme;
  final String uiFontId;
  final ValueChanged<String>? onUiFontChanged;
  final List<CustomFontEntry> customFonts;
  final VoidCallback? onManageCustomFonts;
  final TypographySettings typography;
  final ValueChanged<TypographySettings> onTypographyChanged;
  final double fontSize;
  final ValueChanged<double> onFontSizeChanged;
  final double brightness;
  final ValueChanged<double>? onBrightnessPreview;
  final ValueChanged<double> onBrightnessChanged;
  final StatusBarMode statusBarMode;
  final ValueChanged<StatusBarMode>? onStatusBarModeChanged;
  final TopInfoPlacement topInfoPlacement;
  final ValueChanged<TopInfoPlacement>? onTopInfoPlacementChanged;
  final BottomInfoLayout bottomInfoLayout;
  final ValueChanged<BottomInfoLayout>? onBottomInfoLayoutChanged;
  final ScrollInfoMode scrollInfoMode;
  final ValueChanged<ScrollInfoMode>? onScrollInfoModeChanged;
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
  final bool suppressShortLinks;
  final ValueChanged<bool>? onSuppressShortLinksChanged;
  final HighlightColor defaultHighlightColor;
  final ValueChanged<HighlightColor>? onDefaultHighlightColorChanged;
  final bool showBodyFontControls;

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
        oldWidget.typography.fontId != widget.typography.fontId ||
        oldWidget.uiFontId != widget.uiFontId) {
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
    final effectiveBodyFontId = AppFontCatalog.resolveEffectiveBodyFontId(
      widget.typography.fontId,
      widget.uiFontId,
    );
    final supportsWeight = AppFontCatalog.supportsFontWeightForId(
      effectiveBodyFontId,
      widget.customFonts,
    );
    final (minWeight, maxWeight) = AppFontCatalog.weightBoundsForId(
      effectiveBodyFontId,
      widget.customFonts,
    );
    final activeWeight = (_draftFontWeight ?? widget.typography.fontWeight)
        .clamp(minWeight, maxWeight);
    final normalizedThemeId = normalizeThemeId(widget.themeId);
    final themeOptions = <AppThemePreset>[
      ...appThemePresets,
      widget.customTheme.toPreset(),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsSectionHeader('显示'),
        Row(
          children: [
            const Text('主题'),
            const Spacer(),
            if (widget.onEditCustomTheme != null)
              TextButton.icon(
                onPressed: widget.onEditCustomTheme,
                icon: const Icon(Icons.palette_outlined, size: 16),
                label: const Text('自定义…'),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        CompactOptionRow<String>(
          items: [
            for (final preset in themeOptions)
              CompactOptionItem<String>(
                value: preset.id,
                label: preset.name,
                leading: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: preset.backgroundColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: preset.brandColor,
                      width: 1.8,
                    ),
                  ),
                ),
              ),
          ],
          selectedValue: normalizedThemeId,
          onSelected: (id) {
            if (id == customThemeId &&
                normalizedThemeId == customThemeId &&
                widget.onEditCustomTheme != null) {
              widget.onEditCustomTheme!.call();
            } else {
              widget.onThemeChanged(id);
            }
          },
        ),
        const SizedBox(height: 10),
        if (widget.onUiFontChanged != null)
          FontPickerDropdownRow(
            label: '界面字体',
            tier: FontPickerTier.ui,
            value: widget.uiFontId,
            customFonts: widget.customFonts,
            onChanged: widget.onUiFontChanged!,
          ),
        if (widget.showBodyFontControls) ...[
          FontPickerDropdownRow(
            label: '正文字体',
            tier: FontPickerTier.body,
            value: widget.typography.fontId,
            customFonts: widget.customFonts,
            onChanged: (value) => widget.onTypographyChanged(
              widget.typography.copyWith(fontId: value),
            ),
          ),
          if (widget.onManageCustomFonts != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: widget.onManageCustomFonts,
                icon: const Icon(Icons.font_download_outlined, size: 16),
                label: Text(
                  widget.customFonts.isEmpty
                      ? '导入本地字体…'
                      : '管理本地字体（${widget.customFonts.length}）',
                ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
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
          if (supportsWeight) ...[
            Text('字重：$activeWeight'),
            Slider(
              value: activeWeight.toDouble(),
              min: minWeight.toDouble(),
              max: maxWeight.toDouble(),
              divisions: ((maxWeight - minWeight) ~/ 100).clamp(1, 10),
              onChanged: (value) => setState(
                () => _draftFontWeight = (value / 100).round() * 100,
              ),
              onChangeEnd: (value) {
                final next = ((value / 100).round() * 100)
                    .clamp(minWeight, maxWeight);
                setState(() => _draftFontWeight = null);
                widget.onTypographyChanged(
                  widget.typography.copyWith(fontWeight: next),
                );
              },
            ),
          ],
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
        const SizedBox(height: 6),
        ReaderInfoBarControls(
          verticalScroll: widget.verticalScroll,
          statusBarMode: widget.statusBarMode,
          onStatusBarModeChanged: widget.onStatusBarModeChanged ?? (_) {},
          topInfoPlacement: widget.topInfoPlacement,
          onTopInfoPlacementChanged: widget.onTopInfoPlacementChanged ?? (_) {},
          bottomInfoLayout: widget.bottomInfoLayout,
          onBottomInfoLayoutChanged: widget.onBottomInfoLayoutChanged ?? (_) {},
          scrollInfoMode: widget.scrollInfoMode,
          onScrollInfoModeChanged: widget.onScrollInfoModeChanged ?? (_) {},
        ),
        if (widget.onDefaultHighlightColorChanged != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: Text(
                  '默认高亮颜色',
                  style: Theme.of(context).textTheme.bodyLarge,
                ),
              ),
              const SizedBox(width: 8),
              for (final color in HighlightColor.values)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Tooltip(
                    message: color.label,
                    child: Semantics(
                      label: '默认高亮颜色：${color.label}',
                      selected: widget.defaultHighlightColor == color,
                      button: true,
                      child: InkWell(
                        key: ValueKey<String>(
                          'default_highlight_color_${color.id}',
                        ),
                        borderRadius: BorderRadius.circular(999),
                        onTap: () =>
                            widget.onDefaultHighlightColorChanged!(color),
                        child: Container(
                          width: 28,
                          height: 28,
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: widget.defaultHighlightColor == color
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.transparent,
                              width: 2,
                            ),
                          ),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: color.swatchColor,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Theme.of(context)
                                    .colorScheme
                                    .outlineVariant,
                                width: 0.8,
                              ),
                            ),
                            child: widget.defaultHighlightColor == color
                                ? const Icon(
                                    Icons.check_rounded,
                                    size: 14,
                                    color: Colors.black87,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 6),
        const SettingsSectionHeader('操作'),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('快捷查词'),
          value: widget.quickLookup,
          onChanged: widget.onQuickLookupChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('屏蔽过短文内链接'),
          subtitle: const Text('避免正文页码、单符号等噪声链接误触跳转'),
          value: widget.suppressShortLinks,
          onChanged: widget.onSuppressShortLinksChanged,
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('左右翻页'),
          value: !widget.verticalScroll,
          onChanged: (paging) => widget.onVerticalScrollChanged(!paging),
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
    this.translationBlockStyle = TranslationBlockStyle.quote,
    this.onTranslationBlockStyleChanged,
    this.translationTypography = TranslationTypographyConfig.defaults,
    this.onTranslationTypographyChanged,
    this.translationOptions = TranslationOptionsConfig.defaults,
    this.onTranslationOptionsChanged,
    this.bodyFontSize = 18.0,
    this.bodyFontFamily,
    this.bodyFontId = AppFontCatalog.systemId,
    this.uiFontId = AppFontCatalog.systemId,
    this.customFonts = const <CustomFontEntry>[],
    this.onManageCustomFonts,
    this.bodyIndentEm = 0.0,
    this.performancePreset,
    this.onPerformancePresetChanged,
    this.lookupMenuConfig,
    this.onLookupMenuConfigChanged,
    this.onOpenWorldbook,
    this.onClearBookCache,
    this.activeModelKey = TranslationOptionsConfig.defaultModelKey,
    this.showModeAndRange = true,
    this.showDisplayAndFormat = true,
  });

  final bool translationMode;
  final ValueChanged<bool> onTranslationModeChanged;
  final int translationQueueSize;
  final ValueChanged<int>? onTranslationQueueSizeChanged;
  final TranslationPerformancePreset? performancePreset;
  final ValueChanged<TranslationPerformancePreset>? onPerformancePresetChanged;
  final bool hideTranslations;
  final ValueChanged<bool> onHideTranslationsChanged;
  final String doubleTapAction;
  final ValueChanged<String> onDoubleTapActionChanged;
  final TranslationBlockStyle translationBlockStyle;
  final ValueChanged<TranslationBlockStyle>? onTranslationBlockStyleChanged;
  final TranslationTypographyConfig translationTypography;
  final ValueChanged<TranslationTypographyConfig>?
      onTranslationTypographyChanged;
  final TranslationOptionsConfig translationOptions;
  final ValueChanged<TranslationOptionsConfig>? onTranslationOptionsChanged;
  final double bodyFontSize;
  final String? bodyFontFamily;
  final String bodyFontId;
  final String uiFontId;
  final List<CustomFontEntry> customFonts;
  final VoidCallback? onManageCustomFonts;
  final double bodyIndentEm;
  final LookupMenuConfig? lookupMenuConfig;
  final ValueChanged<LookupMenuConfig>? onLookupMenuConfigChanged;
  final VoidCallback? onOpenWorldbook;
  final VoidCallback? onClearBookCache;
  final String activeModelKey;
  final bool showModeAndRange;
  final bool showDisplayAndFormat;

  @override
  State<ReaderTranslationSettingsSection> createState() =>
      _ReaderTranslationSettingsSectionState();
}

class _ReaderTranslationSettingsSectionState
    extends State<ReaderTranslationSettingsSection> {
  late int _draftQueueSize;
  late int _draftMaxTerms;
  late int _draftContextSentences;
  late double _draftTemperature;
  late double _draftFontSizeScale;
  late double _draftLineHeight;

  @override
  void initState() {
    super.initState();
    _draftQueueSize = widget.translationQueueSize.clamp(
      ReaderPreferences.minTranslationQueueSize,
      ReaderPreferences.maxTranslationQueueSize,
    );
    _draftMaxTerms = widget.translationOptions.maxTermsPerSentence.clamp(
      TranslationOptionsConfig.minMaxTermsPerSentence,
      TranslationOptionsConfig.maxMaxTermsPerSentence,
    );
    _draftContextSentences =
        widget.translationOptions.slidingContextSentences.clamp(
          TranslationOptionsConfig.minSlidingContextSentences,
          TranslationOptionsConfig.maxSlidingContextSentences,
        );
    _draftTemperature = TranslationOptionsConfig.snapTemperature(
      widget.translationOptions.temperature,
    );
    _draftFontSizeScale = widget.translationTypography.fontSizeScale;
    _draftLineHeight = widget.translationTypography.lineHeight;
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
    if (oldWidget.translationOptions != widget.translationOptions) {
      _draftMaxTerms = widget.translationOptions.maxTermsPerSentence.clamp(
        TranslationOptionsConfig.minMaxTermsPerSentence,
        TranslationOptionsConfig.maxMaxTermsPerSentence,
      );
      _draftContextSentences =
          widget.translationOptions.slidingContextSentences.clamp(
            TranslationOptionsConfig.minSlidingContextSentences,
            TranslationOptionsConfig.maxSlidingContextSentences,
          );
      _draftTemperature = TranslationOptionsConfig.snapTemperature(
        widget.translationOptions.temperature,
      );
    }
    if (oldWidget.translationTypography != widget.translationTypography) {
      _draftFontSizeScale = widget.translationTypography.fontSizeScale;
      _draftLineHeight = widget.translationTypography.lineHeight;
    }
  }

  Future<void> _openPromptTemplateEditor() async {
    final onChanged = widget.onTranslationOptionsChanged;
    if (onChanged == null) return;
    final modelKey = widget.activeModelKey;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => PromptTemplateEditorPage(
          initialTemplate:
              widget.translationOptions.promptTemplateForModel(modelKey),
          modelName: modelKey,
          onSave: (template) async {
            onChanged(
              widget.translationOptions.withPromptTemplateForModel(
                modelKey,
                template,
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _openLookupMenuSettings() async {
    final onChanged = widget.onLookupMenuConfigChanged;
    if (onChanged == null) return;
    final initial = widget.lookupMenuConfig ?? LookupMenuConfig.initial();
    final next = await Navigator.of(context).push<LookupMenuConfig>(
      MaterialPageRoute<LookupMenuConfig>(
        builder: (_) => LookupMenuSettingsPage(initial: initial),
      ),
    );
    if (next == null) return;
    onChanged(next);
    if (mounted) {
      showAppToast(context, '已保存查词窗口设置');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.showModeAndRange) ...[
          const SettingsSectionHeader('模式与范围'),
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
        if (widget.onTranslationOptionsChanged != null) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('按句拆分与渐进翻译'),
            subtitle: const Text('长段逐句推理与实时显示，突破整段术语数量限制'),
            value: widget.translationOptions.sentenceSplitEnabled,
            onChanged: (value) => widget.onTranslationOptionsChanged!(
              widget.translationOptions.copyWith(sentenceSplitEnabled: value),
            ),
          ),
          if (widget.translationOptions.sentenceSplitEnabled) ...[
            const SizedBox(height: 4),
            const Text('分句合并力度'),
            const SizedBox(height: 6),
            CompactOptionRow<SentenceMergeMode>(
              items: [
                for (final mode in SentenceMergeMode.values)
                  CompactOptionItem<SentenceMergeMode>(
                    value: mode,
                    label: mode.label,
                  ),
              ],
              selectedValue: widget.translationOptions.sentenceMergeMode,
              onSelected: (mode) => widget.onTranslationOptionsChanged!(
                widget.translationOptions.copyWith(sentenceMergeMode: mode),
              ),
            ),
          ],
          const SizedBox(height: 10),
          const Text('翻译风格'),
          const SizedBox(height: 6),
          CompactOptionRow<String>(
            items: [
              for (final style in TranslationStyle.all)
                CompactOptionItem<String>(
                  value: style.id,
                  label: style.label,
                ),
            ],
            selectedValue: widget.translationOptions.translationStyle.id,
            onSelected: (styleId) => widget.onTranslationOptionsChanged!(
              widget.translationOptions.copyWith(translationStyleId: styleId),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '翻译温度：${_draftTemperature.toStringAsFixed(1)}（${_draftTemperature <= 0.05 ? '稳定确定' : '灵活润色'}）',
          ),
          Slider(
            value: _draftTemperature.clamp(
              TranslationOptionsConfig.minTemperature,
              TranslationOptionsConfig.maxTemperature,
            ),
            min: TranslationOptionsConfig.minTemperature,
            max: TranslationOptionsConfig.maxTemperature,
            divisions: 10,
            onChanged: (value) => setState(
              () => _draftTemperature =
                  TranslationOptionsConfig.snapTemperature(value),
            ),
            onChangeEnd: (value) {
              final snapped = TranslationOptionsConfig.snapTemperature(value);
              setState(() => _draftTemperature = snapped);
              widget.onTranslationOptionsChanged!(
                widget.translationOptions.copyWith(temperature: snapped),
              );
            },
          ),
        ],
        ],
        if (widget.showDisplayAndFormat) ...[
          const SettingsSectionHeader('显示与格式'),
          const Text('译文样式'),
        const SizedBox(height: 6),
        CompactOptionRow<TranslationBlockStyle>(
          items: [
            for (final style in TranslationBlockStyle.values)
              CompactOptionItem<TranslationBlockStyle>(
                value: style,
                label: style.label,
              ),
          ],
          selectedValue: widget.translationBlockStyle,
          onSelected: (style) =>
              widget.onTranslationBlockStyleChanged?.call(style),
        ),
        const SizedBox(height: 10),
        Builder(
          builder: (context) {
            final theme = Theme.of(context);
            final colors = AnchorColors.of(context);
            final previewConfig = widget.translationTypography.copyWith(
              fontSizeScale: _draftFontSizeScale,
              lineHeight: _draftLineHeight,
            );
            final previewFontSize = previewConfig.resolveFontSize(
              widget.bodyFontSize,
            );
            final effectiveTrFontId = previewConfig.resolveEffectiveFontId(
              bodyFontId: widget.bodyFontId,
              uiFontId: widget.uiFontId,
            );
            final previewTextStyle = buildTranslationTextStyle(
              style: widget.translationBlockStyle,
              baseStyle: (theme.textTheme.bodyMedium ?? const TextStyle())
                  .copyWith(
                    fontSize: previewFontSize,
                    height: previewConfig.lineHeight,
                    fontFamily: previewConfig.resolveFontFamily(
                      widget.bodyFontFamily,
                      bodyFontId: widget.bodyFontId,
                      uiFontId: widget.uiFontId,
                      customFonts: widget.customFonts,
                    ),
                  ),
              colors: colors,
            );
            final indentSpan = buildFirstLineIndentSpan(
              widget.bodyIndentEm.clamp(0.0, 4.0).toDouble(),
              previewFontSize,
            );
            final termStyle = buildGlossaryHighlightTextStyle(
              highlightStyle: previewConfig.glossaryHighlightStyle,
              baseStyle: previewTextStyle,
              brandColor: colors.brand,
              isDark: colors.isDark,
            );
            final italicPreviewStyle = AppFontCatalog.applyTranslationItalicStyle(
              previewTextStyle,
              italicMode: previewConfig.italicMode,
              effectiveTranslationFontId: effectiveTrFontId,
              customFonts: widget.customFonts,
              italicAccentColor: previewConfig.italicAccentColor,
              italicEmphasisBoost: previewConfig.italicEmphasisBoost,
              accentColor: colors.brand,
            );
            return Container(
              width: double.infinity,
              padding: previewConfig.boxPadding(),
              decoration: buildTranslationBlockDecoration(
                style: widget.translationBlockStyle,
                theme: theme,
                colors: colors,
              ),
              child: Text.rich(
                TextSpan(
                  style: previewTextStyle,
                  children: [
                    ?indentSpan,
                    const TextSpan(text: '译文样式预览：叫我'),
                    TextSpan(text: '以实玛利', style: termStyle),
                    const TextSpan(text: '，'),
                    TextSpan(text: '风轻声吹过', style: italicPreviewStyle),
                    const TextSpan(text: '。'),
                  ],
                ),
              ),
            );
          },
        ),
        if (widget.onTranslationTypographyChanged != null) ...[
          const SizedBox(height: 8),
          FontPickerDropdownRow(
            label: '译文字体',
            tier: FontPickerTier.translation,
            value: widget.translationTypography.fontId,
            customFonts: widget.customFonts,
            onChanged: (value) => widget.onTranslationTypographyChanged?.call(
              widget.translationTypography.copyWith(fontId: value),
            ),
          ),
          if (widget.onManageCustomFonts != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: widget.onManageCustomFonts,
                icon: const Icon(Icons.font_download_outlined, size: 16),
                label: Text(
                  widget.customFonts.isEmpty
                      ? '导入本地字体…'
                      : '管理本地字体（${widget.customFonts.length}）',
                ),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ),
          const SizedBox(height: 8),
          Text('译文字号比例：${(_draftFontSizeScale * 100).round()}%'),
          Slider(
            value: _draftFontSizeScale.clamp(0.80, 1.20),
            min: 0.80,
            max: 1.20,
            divisions: 8,
            onChanged: (value) => setState(
              () => _draftFontSizeScale = (value * 20).round() / 20.0,
            ),
            onChangeEnd: (value) {
              final snapped = (value * 20).round() / 20.0;
              setState(() => _draftFontSizeScale = snapped);
              widget.onTranslationTypographyChanged?.call(
                widget.translationTypography.copyWith(fontSizeScale: snapped),
              );
            },
          ),
          Text('译文行距：${_draftLineHeight.toStringAsFixed(2)}'),
          Slider(
            value: _draftLineHeight.clamp(1.2, 2.2),
            min: 1.2,
            max: 2.2,
            divisions: 20,
            onChanged: (value) => setState(
              () => _draftLineHeight = (value * 20).round() / 20.0,
            ),
            onChangeEnd: (value) {
              final snapped = (value * 20).round() / 20.0;
              setState(() => _draftLineHeight = snapped);
              widget.onTranslationTypographyChanged?.call(
                widget.translationTypography.copyWith(lineHeight: snapped),
              );
            },
          ),
          const SizedBox(height: 10),
          const Text('译文块内边距'),
          const SizedBox(height: 6),
          CompactOptionRow<TranslationPaddingPreset>(
            items: [
              for (final preset in TranslationPaddingPreset.values)
                CompactOptionItem(value: preset, label: preset.label),
            ],
            selectedValue: widget.translationTypography.paddingPreset,
            onSelected: (preset) => widget.onTranslationTypographyChanged?.call(
              widget.translationTypography.copyWith(paddingPreset: preset),
            ),
          ),
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('继承原文样式'),
            subtitle: const Text('原文整段、整句及斜体/粗体术语同步到译文'),
            value: widget.translationTypography.inheritSourceFormat,
            onChanged: (value) => widget.onTranslationTypographyChanged?.call(
              widget.translationTypography.copyWith(inheritSourceFormat: value),
            ),
          ),
          if (widget.translationTypography.inheritSourceFormat)
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.onTranslationOptionsChanged != null)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('句内局部格式保留'),
                      subtitle: const Text('注入分隔符保留句中重点词斜体/粗体，异常自动降级纯文本'),
                      value: widget.translationOptions.preserveInlineFormatTags,
                      onChanged: (value) => widget.onTranslationOptionsChanged!(
                        widget.translationOptions.copyWith(
                          preserveInlineFormatTags: value,
                        ),
                      ),
                    ),
                  const SizedBox(height: 4),
                  const Text('译文斜体样式'),
                  const SizedBox(height: 6),
                  CompactOptionRow<TranslationItalicMode>(
                    items: [
                      for (final mode in TranslationItalicMode.values)
                        CompactOptionItem<TranslationItalicMode>(
                          value: mode,
                          label: mode.label,
                        ),
                    ],
                    selectedValue: widget.translationTypography.italicMode,
                    onSelected: (mode) =>
                        widget.onTranslationTypographyChanged?.call(
                      widget.translationTypography.copyWith(italicMode: mode),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.translationTypography.italicMode.description,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                  if (widget.translationTypography.italicMode ==
                      TranslationItalicMode.fontSwitch) ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('斜体叠加主题强调色'),
                      subtitle: const Text('仅作用于中文译文斜体，不影响英文正文'),
                      value: widget.translationTypography.italicAccentColor,
                      onChanged: (value) =>
                          widget.onTranslationTypographyChanged?.call(
                        widget.translationTypography.copyWith(
                          italicAccentColor: value,
                        ),
                      ),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('斜体微调字重/字号（+0.04em）'),
                      subtitle: const Text('提高正体与楷体/仿宋斜体的视觉辨识度'),
                      value: widget.translationTypography.italicEmphasisBoost,
                      onChanged: (value) =>
                          widget.onTranslationTypographyChanged?.call(
                        widget.translationTypography.copyWith(
                          italicEmphasisBoost: value,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 6),
                  Builder(
                    builder: (context) {
                      final swatchTheme = Theme.of(context);
                      final swatchColors = AnchorColors.of(context);
                      final effId = widget.translationTypography
                          .resolveEffectiveFontId(
                        bodyFontId: widget.bodyFontId,
                        uiFontId: widget.uiFontId,
                      );
                      final swatchBase = (swatchTheme.textTheme.bodyMedium ??
                              const TextStyle())
                          .copyWith(
                            fontSize: widget.translationTypography
                                .resolveFontSize(widget.bodyFontSize),
                            height: 1.5,
                            fontFamily: widget.translationTypography
                                .resolveFontFamily(
                              widget.bodyFontFamily,
                              bodyFontId: widget.bodyFontId,
                              uiFontId: widget.uiFontId,
                              customFonts: widget.customFonts,
                            ),
                          );
                      final swatchItalic =
                          AppFontCatalog.applyTranslationItalicStyle(
                        swatchBase,
                        italicMode: widget.translationTypography.italicMode,
                        effectiveTranslationFontId: effId,
                        customFonts: widget.customFonts,
                        italicAccentColor:
                            widget.translationTypography.italicAccentColor,
                        italicEmphasisBoost:
                            widget.translationTypography.italicEmphasisBoost,
                        accentColor: swatchColors.brand,
                      );
                      return Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: swatchTheme.colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text.rich(
                          TextSpan(
                            style: swatchBase,
                            children: [
                              const TextSpan(text: '对照样张：正体叙述，'),
                              TextSpan(
                                text: '斜体强调或内心独白',
                                style: swatchItalic,
                              ),
                              const TextSpan(text: '。'),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 6),
                ],
              ),
            ),
          if (widget.onTranslationOptionsChanged != null) ...[
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('译文块按句展开'),
              subtitle: const Text('原段落按句拆开后逐句下方显示译文'),
              value: widget.translationOptions.sentenceInterleaveDisplay,
              onChanged: (value) => widget.onTranslationOptionsChanged!(
                widget.translationOptions.copyWith(
                  sentenceInterleaveDisplay: value,
                ),
              ),
            ),
            if (widget.translationOptions.sentenceInterleaveDisplay)
              Padding(
                padding: const EdgeInsets.only(left: 16),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('点击仅重译单句'),
                  subtitle: const Text('开启后点击某句译文只重译该句，关闭则重译整段'),
                  value: widget.translationOptions.retranslateSingleSentence,
                  onChanged: (value) => widget.onTranslationOptionsChanged!(
                    widget.translationOptions.copyWith(
                      retranslateSingleSentence: value,
                    ),
                  ),
                ),
              ),
          ],
          const SizedBox(height: 4),
          const Text('译文术语高亮'),
          const SizedBox(height: 6),
          CompactOptionRow<GlossaryHighlightStyle>(
            items: [
              for (final highlight in GlossaryHighlightStyle.values)
                CompactOptionItem(value: highlight, label: highlight.label),
            ],
            selectedValue: widget.translationTypography.glossaryHighlightStyle,
            onSelected: (highlight) =>
                widget.onTranslationTypographyChanged?.call(
              widget.translationTypography.copyWith(
                glossaryHighlightStyle: highlight,
              ),
            ),
          ),
        ],
        ],
        if (!widget.showDisplayAndFormat &&
            widget.onTranslationOptionsChanged != null &&
            widget.translationTypography.inheritSourceFormat)
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('句内局部格式保留'),
            subtitle: const Text('注入分隔符保留句中重点词斜体/粗体，异常自动降级纯文本'),
            value: widget.translationOptions.preserveInlineFormatTags,
            onChanged: (value) => widget.onTranslationOptionsChanged!(
              widget.translationOptions.copyWith(
                preserveInlineFormatTags: value,
              ),
            ),
          ),
        if (!widget.showDisplayAndFormat &&
            widget.onTranslationOptionsChanged != null) ...[
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('译文块按句展开'),
            subtitle: const Text('原段落按句拆开后逐句下方显示译文'),
            value: widget.translationOptions.sentenceInterleaveDisplay,
            onChanged: (value) => widget.onTranslationOptionsChanged!(
              widget.translationOptions.copyWith(
                sentenceInterleaveDisplay: value,
              ),
            ),
          ),
          if (widget.translationOptions.sentenceInterleaveDisplay)
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('点击仅重译单句'),
                subtitle: const Text('开启后点击某句译文只重译该句，关闭则重译整段'),
                value: widget.translationOptions.retranslateSingleSentence,
                onChanged: (value) => widget.onTranslationOptionsChanged!(
                  widget.translationOptions.copyWith(
                    retranslateSingleSentence: value,
                  ),
                ),
              ),
            ),
        ],
        if (widget.showModeAndRange &&
            (widget.onTranslationOptionsChanged != null ||
                widget.onOpenWorldbook != null)) ...[
          const SettingsSectionHeader('上下文与世界书'),
          if (widget.onTranslationOptionsChanged != null) ...[
            Text('单句术语上限：$_draftMaxTerms 条'),
            Slider(
              value: _draftMaxTerms.toDouble(),
              min: TranslationOptionsConfig.minMaxTermsPerSentence.toDouble(),
              max: TranslationOptionsConfig.maxMaxTermsPerSentence.toDouble(),
              divisions: TranslationOptionsConfig.maxMaxTermsPerSentence -
                  TranslationOptionsConfig.minMaxTermsPerSentence,
              onChanged: (value) =>
                  setState(() => _draftMaxTerms = value.round()),
              onChangeEnd: (value) {
                final next = value.round().clamp(
                  TranslationOptionsConfig.minMaxTermsPerSentence,
                  TranslationOptionsConfig.maxMaxTermsPerSentence,
                );
                setState(() => _draftMaxTerms = next);
                widget.onTranslationOptionsChanged!(
                  widget.translationOptions.copyWith(maxTermsPerSentence: next),
                );
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('注入术语属性'),
              subtitle: const Text('将术语性别、种族等可见属性注入提示词以约束代词'),
              value: widget.translationOptions.injectTermAttributes,
              onChanged: (value) => widget.onTranslationOptionsChanged!(
                widget.translationOptions.copyWith(injectTermAttributes: value),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('注入术语备注'),
              subtitle: const Text('附加术语备注辅助消歧（单条截断至 40 字以内）'),
              value: widget.translationOptions.injectTermNotes,
              onChanged: (value) => widget.onTranslationOptionsChanged!(
                widget.translationOptions.copyWith(injectTermNotes: value),
              ),
            ),
            const SizedBox(height: 6),
            const Text('滑动上下文参考'),
            const SizedBox(height: 6),
            CompactOptionRow<SlidingContextMode>(
              items: [
                for (final mode in SlidingContextMode.values)
                  CompactOptionItem<SlidingContextMode>(
                    value: mode,
                    label: mode.label,
                  ),
              ],
              selectedValue: widget.translationOptions.slidingContextMode,
              onSelected: (mode) => widget.onTranslationOptionsChanged!(
                widget.translationOptions.copyWith(slidingContextMode: mode),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              widget.translationOptions.slidingContextMode.description,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
            const SizedBox(height: 4),
            if (widget.translationOptions.slidingContextEnabled) ...[
              Text('注入前文句数：$_draftContextSentences 句'),
              Slider(
                value: _draftContextSentences.toDouble(),
                min: TranslationOptionsConfig.minSlidingContextSentences
                    .toDouble(),
                max: TranslationOptionsConfig.maxSlidingContextSentences
                    .toDouble(),
                divisions: TranslationOptionsConfig.maxSlidingContextSentences -
                    TranslationOptionsConfig.minSlidingContextSentences,
                onChanged: (value) =>
                    setState(() => _draftContextSentences = value.round()),
                onChangeEnd: (value) {
                  final next = value.round().clamp(
                    TranslationOptionsConfig.minSlidingContextSentences,
                    TranslationOptionsConfig.maxSlidingContextSentences,
                  );
                  setState(() => _draftContextSentences = next);
                  widget.onTranslationOptionsChanged!(
                    widget.translationOptions.copyWith(
                      slidingContextSentences: next,
                    ),
                  );
                },
              ),
            ],
          ],
          if (widget.onOpenWorldbook != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('编辑本书 / 合集世界书'),
              subtitle: const Text('配置时代、视角与人物关系背景设定'),
              trailing: const Icon(Icons.auto_stories_outlined),
              onTap: widget.onOpenWorldbook,
            ),
          if (widget.onTranslationOptionsChanged != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('自定义 Prompt 模板'),
              subtitle: Text(
                widget.translationOptions
                        .promptTemplateForModel(widget.activeModelKey)
                        .trim()
                        .isEmpty
                    ? '当前模型（${widget.activeModelKey}）：默认模板'
                    : '当前模型（${widget.activeModelKey}）：已启用自定义模板',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _openPromptTemplateEditor,
            ),
        ],
        if (widget.performancePreset != null &&
            widget.onPerformancePresetChanged != null) ...[
          const SettingsSectionHeader('模型与温控'),
          const SizedBox(height: 4),
          Row(
            children: [
              const Text('性能档位'),
              if (widget.performancePreset ==
                  TranslationPerformancePreset.custom) ...[
                const SizedBox(width: 8),
                Text(
                  '当前为自定义参数',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 6),
          CompactOptionRow<TranslationPerformancePreset>(
            items: const [
              CompactOptionItem(
                value: TranslationPerformancePreset.powerSaver,
                label: '低温省电',
              ),
              CompactOptionItem(
                value: TranslationPerformancePreset.balanced,
                label: '均衡',
              ),
              CompactOptionItem(
                value: TranslationPerformancePreset.performance,
                label: '性能优先',
              ),
            ],
            selectedValue: widget.performancePreset!,
            onSelected: (preset) =>
                widget.onPerformancePresetChanged?.call(preset),
          ),
        ],
        if (widget.onLookupMenuConfigChanged != null) ...[
          const SettingsSectionHeader('词典与查词规则'),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('查词窗口设置'),
            subtitle: Text(
              '排序、显隐与默认展开前 ${(widget.lookupMenuConfig ?? LookupMenuConfig.initial()).defaultExpanded} 项',
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: _openLookupMenuSettings,
          ),
        ],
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

/// 共用的「状态栏与信息」配置区：系统通知栏模式、书名与章节、翻页/滚动阅读进度信息。
class ReaderInfoBarControls extends StatelessWidget {
  const ReaderInfoBarControls({
    super.key,
    required this.verticalScroll,
    required this.statusBarMode,
    required this.onStatusBarModeChanged,
    required this.topInfoPlacement,
    required this.onTopInfoPlacementChanged,
    required this.bottomInfoLayout,
    required this.onBottomInfoLayoutChanged,
    required this.scrollInfoMode,
    required this.onScrollInfoModeChanged,
  });

  final bool verticalScroll;
  final StatusBarMode statusBarMode;
  final ValueChanged<StatusBarMode> onStatusBarModeChanged;
  final TopInfoPlacement topInfoPlacement;
  final ValueChanged<TopInfoPlacement> onTopInfoPlacementChanged;
  final BottomInfoLayout bottomInfoLayout;
  final ValueChanged<BottomInfoLayout> onBottomInfoLayoutChanged;
  final ScrollInfoMode scrollInfoMode;
  final ValueChanged<ScrollInfoMode> onScrollInfoModeChanged;

  void _ensureBuiltInBar(BuildContext context) {
    if (statusBarMode != StatusBarMode.builtIn) {
      onStatusBarModeChanged(StatusBarMode.builtIn);
      showAppToast(context, '已自动开启内置通知栏');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('系统通知栏'),
        const SizedBox(height: 6),
        CompactOptionRow<StatusBarMode>(
          items: [
            for (final mode in StatusBarMode.values)
              CompactOptionItem(value: mode, label: mode.label),
          ],
          selectedValue: statusBarMode,
          onSelected: (mode) {
            onStatusBarModeChanged(mode);
            if (mode != StatusBarMode.builtIn) {
              if (bottomInfoLayout == BottomInfoLayout.builtInBar) {
                onBottomInfoLayoutChanged(BottomInfoLayout.centered);
              }
              if (scrollInfoMode == ScrollInfoMode.builtInBar) {
                onScrollInfoModeChanged(ScrollInfoMode.floatingRight);
              }
            }
          },
        ),
        if (!verticalScroll) ...[
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('书名与章节'),
            value: topInfoPlacement != TopInfoPlacement.hidden,
            onChanged: (show) => onTopInfoPlacementChanged(
              show ? TopInfoPlacement.pageTop : TopInfoPlacement.hidden,
            ),
          ),
        ],
        const SizedBox(height: 10),
        const Text('阅读进度信息'),
        const SizedBox(height: 6),
        if (!verticalScroll)
          CompactOptionRow<BottomInfoLayout>(
            items: [
              for (final layout in BottomInfoLayout.values)
                CompactOptionItem(value: layout, label: layout.label),
            ],
            selectedValue: bottomInfoLayout,
            onSelected: (layout) {
              if (layout == BottomInfoLayout.builtInBar) {
                _ensureBuiltInBar(context);
              }
              onBottomInfoLayoutChanged(layout);
            },
          )
        else
          CompactOptionRow<ScrollInfoMode>(
            items: [
              for (final mode in ScrollInfoMode.values)
                CompactOptionItem(value: mode, label: mode.label),
            ],
            selectedValue: scrollInfoMode,
            onSelected: (mode) {
              if (mode == ScrollInfoMode.builtInBar) {
                _ensureBuiltInBar(context);
              }
              onScrollInfoModeChanged(mode);
            },
          ),
      ],
    );
  }
}
