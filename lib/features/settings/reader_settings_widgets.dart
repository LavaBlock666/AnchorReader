import 'package:material_ui/material_ui.dart';

import '../../app/palette.dart';
import '../../core/widgets/app_section_tab_bar.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/compact_option_row.dart';
import '../../data/repositories/book_repository.dart';
import '../../domain/reader/typography/first_line_indent.dart';
import '../../domain/reader/typography/font_config.dart';
import '../../domain/reader/interaction/lookup_menu.dart';
import '../../domain/reader/navigation/reader_annotations.dart';
import '../../domain/reader/typography/reader_display_config.dart';
import '../../domain/reader/typography/reader_preferences.dart';
import '../../domain/reader/translation/translation_block_style.dart';
import '../../domain/reader/translation/translation_typography.dart';
import '../../domain/translation/model_runtime_config.dart';
import '../../domain/translation/sentence_splitter.dart';
import '../../domain/translation/translation_options_config.dart';
import '../../domain/translation/translation_style.dart';
import '../../domain/reader/typography/typography_settings.dart';
import '../../domain/theme/app_theme_config.dart';
import '../favorites/lookup_menu_settings_page.dart';
import 'font_picker_widgets.dart';
import 'prompt_template_editor_page.dart';

/// 阅读器设置与主页设置共用的分段切换栏。
/// - 书内快捷设置默认使用 3 分栏：`阅读 / 排版 / 翻译`；
/// - 全局设置页传入 4 分栏：`阅读 / 排版 / 翻译 / 高级`。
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

/// 底部「恢复默认」按钮（带二次确认弹窗）。
class SettingsResetFooterButton extends StatelessWidget {
  const SettingsResetFooterButton({
    super.key,
    required this.sectionTitle,
    required this.description,
    required this.onResetConfirmed,
  });

  final String sectionTitle;
  final String description;
  final Future<void> Function() onResetConfirmed;

  Future<void> _confirm(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('恢复「$sectionTitle」默认设置'),
        content: Text(description),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('恢复默认'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await onResetConfirmed();
    if (context.mounted) {
      showAppToast(context, '已恢复「$sectionTitle」默认设置');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(height: 8),
        const Divider(),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: ValueKey<String>('reset_section_$sectionTitle'),
            onPressed: () => _confirm(context),
            icon: const Icon(Icons.restore_rounded, size: 18),
            label: const Text('恢复默认'),
          ),
        ),
      ],
    );
  }
}

/// 可复用的正文字体、字号、字重与译文字体区（统一放在「阅读 → 显示」内）。
class ReaderBodyFontSection extends StatefulWidget {
  const ReaderBodyFontSection({
    super.key,
    required this.uiFontId,
    required this.typography,
    required this.onTypographyChanged,
    required this.fontSize,
    required this.onFontSizeChanged,
    this.translationFontId,
    this.onTranslationFontIdChanged,
    this.customFonts = const <CustomFontEntry>[],
    this.onManageCustomFonts,
    this.showHeader = false,
  });

  final String uiFontId;
  final TypographySettings typography;
  final ValueChanged<TypographySettings> onTypographyChanged;
  final double fontSize;
  final ValueChanged<double> onFontSizeChanged;
  final String? translationFontId;
  final ValueChanged<String>? onTranslationFontIdChanged;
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
        const SizedBox(height: 4),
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
        if (widget.translationFontId != null &&
            widget.onTranslationFontIdChanged != null)
          FontPickerDropdownRow(
            label: '译文字体',
            tier: FontPickerTier.translation,
            value: widget.translationFontId!,
            customFonts: widget.customFonts,
            onChanged: widget.onTranslationFontIdChanged!,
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
    this.uiFontScale = ReaderPreferences.defaultUiFontScale,
    this.onUiFontScaleChanged,
    this.translationFontId,
    this.onTranslationFontIdChanged,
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
    this.advancedMode = false,
  });

  final String themeId;
  final ValueChanged<String> onThemeChanged;
  final CustomThemeConfig customTheme;
  final VoidCallback? onEditCustomTheme;
  final String uiFontId;
  final ValueChanged<String>? onUiFontChanged;
  final double uiFontScale;
  final ValueChanged<double>? onUiFontScaleChanged;
  final String? translationFontId;
  final ValueChanged<String>? onTranslationFontIdChanged;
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
  final bool advancedMode;

  @override
  State<ReaderReadingSettingsSection> createState() =>
      _ReaderReadingSettingsSectionState();
}

class _ReaderReadingSettingsSectionState
    extends State<ReaderReadingSettingsSection> {
  late double _draftUiFontScale;
  late double _draftFontSize;
  int? _draftFontWeight;
  late double _draftBrightness;
  late double _lastBrightness;
  late double _draftToolbarSeconds;

  @override
  void initState() {
    super.initState();
    _draftUiFontScale = widget.uiFontScale
        .clamp(
          ReaderPreferences.minUiFontScale,
          ReaderPreferences.maxUiFontScale,
        )
        .toDouble();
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
    if (oldWidget.uiFontScale != widget.uiFontScale) {
      _draftUiFontScale = widget.uiFontScale
          .clamp(
            ReaderPreferences.minUiFontScale,
            ReaderPreferences.maxUiFontScale,
          )
          .toDouble();
    }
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
    final normalizedThemeId = normalizeThemeId(widget.themeId);
    final themeOptions = <AppThemePreset>[
      ...appThemePresets,
      widget.customTheme.toPreset(),
    ];
    final effectiveBodyFontId = AppFontCatalog.resolveEffectiveBodyFontId(
      widget.typography.fontId,
      widget.uiFontId,
    );
    final supportsBodyWeight = AppFontCatalog.supportsFontWeightForId(
      effectiveBodyFontId,
      widget.customFonts,
    );
    final (minBodyWeight, maxBodyWeight) = AppFontCatalog.weightBoundsForId(
      effectiveBodyFontId,
      widget.customFonts,
    );
    final activeBodyWeight = (_draftFontWeight ?? widget.typography.fontWeight)
        .clamp(minBodyWeight, maxBodyWeight);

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
        if (widget.showBodyFontControls)
          FontPickerDropdownRow(
            label: '正文字体',
            tier: FontPickerTier.body,
            value: widget.typography.fontId,
            customFonts: widget.customFonts,
            onChanged: (value) => widget.onTypographyChanged(
              widget.typography.copyWith(fontId: value),
            ),
          ),
        if (widget.showBodyFontControls &&
            widget.translationFontId != null &&
            widget.onTranslationFontIdChanged != null)
          FontPickerDropdownRow(
            label: '译文字体',
            tier: FontPickerTier.translation,
            value: widget.translationFontId!,
            customFonts: widget.customFonts,
            onChanged: widget.onTranslationFontIdChanged!,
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
        if (widget.onUiFontScaleChanged != null) ...[
          const SizedBox(height: 4),
          Text('界面字体大小：${(_draftUiFontScale * 100).round()}%'),
          Slider(
            key: const ValueKey<String>('ui_font_scale_slider'),
            value: _draftUiFontScale.clamp(
              ReaderPreferences.minUiFontScale,
              ReaderPreferences.maxUiFontScale,
            ),
            min: ReaderPreferences.minUiFontScale,
            max: ReaderPreferences.maxUiFontScale,
            divisions: 8,
            onChanged: (value) => setState(
              () => _draftUiFontScale = (value * 20).round() / 20.0,
            ),
            onChangeEnd: (value) {
              final snapped = ((value * 20).round() / 20.0)
                  .clamp(
                    ReaderPreferences.minUiFontScale,
                    ReaderPreferences.maxUiFontScale,
                  )
                  .toDouble();
              setState(() => _draftUiFontScale = snapped);
              widget.onUiFontScaleChanged!(snapped);
            },
          ),
        ],
        if (widget.showBodyFontControls) ...[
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
          if (supportsBodyWeight) ...[
            Text('字重：$activeBodyWeight'),
            Slider(
              value: activeBodyWeight.toDouble(),
              min: minBodyWeight.toDouble(),
              max: maxBodyWeight.toDouble(),
              divisions: ((maxBodyWeight - minBodyWeight) ~/ 100).clamp(1, 10),
              onChanged: (value) => setState(
                () => _draftFontWeight = (value / 100).round() * 100,
              ),
              onChangeEnd: (value) {
                final next = ((value / 100).round() * 100)
                    .clamp(minBodyWeight, maxBodyWeight);
                setState(() => _draftFontWeight = null);
                widget.onTypographyChanged(
                  widget.typography.copyWith(fontWeight: next),
                );
              },
            ),
          ],
        ],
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
        if (widget.advancedMode)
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

/// 共用的「译文样式与格式」区（统一放在「排版」页签，供主页设置与书内设置复用）。
class ReaderTranslationStyleSection extends StatefulWidget {
  const ReaderTranslationStyleSection({
    super.key,
    required this.translationBlockStyle,
    required this.onTranslationBlockStyleChanged,
    required this.translationTypography,
    required this.onTranslationTypographyChanged,
    this.translationOptions,
    this.onTranslationOptionsChanged,
    this.bodyFontSize = 18.0,
    this.bodyFontFamily,
    this.bodyFontId = AppFontCatalog.systemId,
    this.uiFontId = AppFontCatalog.systemId,
    this.customFonts = const <CustomFontEntry>[],
    this.bodyIndentEm = 0.0,
    this.advancedMode = false,
  });

  final TranslationBlockStyle translationBlockStyle;
  final ValueChanged<TranslationBlockStyle> onTranslationBlockStyleChanged;
  final TranslationTypographyConfig translationTypography;
  final ValueChanged<TranslationTypographyConfig> onTranslationTypographyChanged;
  final TranslationOptionsConfig? translationOptions;
  final ValueChanged<TranslationOptionsConfig>? onTranslationOptionsChanged;
  final double bodyFontSize;
  final String? bodyFontFamily;
  final String bodyFontId;
  final String uiFontId;
  final List<CustomFontEntry> customFonts;
  final double bodyIndentEm;
  final bool advancedMode;

  @override
  State<ReaderTranslationStyleSection> createState() =>
      _ReaderTranslationStyleSectionState();
}

class _ReaderTranslationStyleSectionState
    extends State<ReaderTranslationStyleSection> {
  late double _draftFontSizeScale;
  late double _draftLineHeight;

  @override
  void initState() {
    super.initState();
    _draftFontSizeScale = widget.translationTypography.fontSizeScale;
    _draftLineHeight = widget.translationTypography.lineHeight;
  }

  @override
  void didUpdateWidget(ReaderTranslationStyleSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.translationTypography != widget.translationTypography) {
      _draftFontSizeScale = widget.translationTypography.fontSizeScale;
      _draftLineHeight = widget.translationTypography.lineHeight;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = AnchorColors.of(context);
    final previewConfig = widget.translationTypography.copyWith(
      fontSizeScale: _draftFontSizeScale,
      lineHeight: _draftLineHeight,
    );
    final previewFontSize = previewConfig.resolveFontSize(widget.bodyFontSize);
    final effectiveTrFontId = previewConfig.resolveEffectiveFontId(
      bodyFontId: widget.bodyFontId,
      uiFontId: widget.uiFontId,
    );
    final previewTextStyle = buildTranslationTextStyle(
      style: widget.translationBlockStyle,
      baseStyle: (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(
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
    final uprightPreviewStyle = AppFontCatalog.applyTranslationUprightStyle(
      previewTextStyle,
      italicMode: previewConfig.italicMode,
      effectiveTranslationFontId: effectiveTrFontId,
      customFonts: widget.customFonts,
      serifUprightBold: previewConfig.serifUprightBold,
    );
    final indentSpan = buildFirstLineIndentSpan(
      widget.bodyIndentEm.clamp(0.0, 4.0).toDouble(),
      previewFontSize,
    );
    final termStyle = buildGlossaryHighlightTextStyle(
      highlightStyle: previewConfig.glossaryHighlightStyle,
      baseStyle: uprightPreviewStyle,
      brandColor: colors.brand,
      isDark: colors.isDark,
    );
    final italicPreviewStyle = AppFontCatalog.applyTranslationItalicStyle(
      previewTextStyle,
      italicMode: previewConfig.italicMode,
      effectiveTranslationFontId: effectiveTrFontId,
      customFonts: widget.customFonts,
    );
    final isSerifTr = AppFontCatalog.isSerifTranslationFont(
      effectiveTrFontId,
      widget.customFonts,
    );
    final useFontSwitch =
        previewConfig.italicMode == TranslationItalicMode.fontSwitch;
    final options = widget.translationOptions;
    final onOptionsChanged = widget.onTranslationOptionsChanged;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SettingsSectionHeader('译文样式'),
        CompactOptionRow<TranslationBlockStyle>(
          items: [
            for (final style in TranslationBlockStyle.values)
              CompactOptionItem<TranslationBlockStyle>(
                value: style,
                label: style.label,
              ),
          ],
          selectedValue: widget.translationBlockStyle,
          onSelected: widget.onTranslationBlockStyleChanged,
        ),
        const SizedBox(height: 10),
        Container(
          width: double.infinity,
          padding: previewConfig.boxPadding(),
          decoration: buildTranslationBlockDecoration(
            style: widget.translationBlockStyle,
            theme: theme,
            colors: colors,
          ),
          child: Text.rich(
            TextSpan(
              style: uprightPreviewStyle,
              children: [
                ?indentSpan,
                const TextSpan(text: '译文预览：正体叙述，叫我'),
                TextSpan(text: '以实玛利', style: termStyle),
                const TextSpan(text: '，'),
                TextSpan(text: '斜体强调或内心独白', style: italicPreviewStyle),
                const TextSpan(text: '。'),
              ],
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
            widget.onTranslationTypographyChanged(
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
            widget.onTranslationTypographyChanged(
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
          onSelected: (preset) => widget.onTranslationTypographyChanged(
            widget.translationTypography.copyWith(paddingPreset: preset),
          ),
        ),
        if (options != null && onOptionsChanged != null) ...[
          const SizedBox(height: 6),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('译文块按句展开'),
            subtitle: const Text('原段落按句拆开后逐句下方显示译文'),
            value: options.sentenceInterleaveDisplay,
            onChanged: (value) => onOptionsChanged(
              options.copyWith(sentenceInterleaveDisplay: value),
            ),
          ),
          if (options.sentenceInterleaveDisplay)
            Padding(
              padding: const EdgeInsets.only(left: 16),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('点击仅重译单句'),
                subtitle: const Text('开启后点击某句译文只重译该句，关闭则重译整段'),
                value: options.retranslateSingleSentence,
                onChanged: (value) => onOptionsChanged(
                  options.copyWith(retranslateSingleSentence: value),
                ),
              ),
            ),
        ],
        const SizedBox(height: 6),
        const Text('译文术语高亮'),
        const SizedBox(height: 6),
        CompactOptionRow<GlossaryHighlightStyle>(
          items: [
            for (final highlight in GlossaryHighlightStyle.values)
              CompactOptionItem(value: highlight, label: highlight.label),
          ],
          selectedValue: widget.translationTypography.glossaryHighlightStyle,
          onSelected: (highlight) => widget.onTranslationTypographyChanged(
            widget.translationTypography.copyWith(
              glossaryHighlightStyle: highlight,
            ),
          ),
        ),
        const SizedBox(height: 6),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('继承原文样式'),
          subtitle: const Text('原文整段、整句及斜体/粗体术语同步到译文'),
          value: widget.translationTypography.inheritSourceFormat,
          onChanged: (value) => widget.onTranslationTypographyChanged(
            widget.translationTypography.copyWith(inheritSourceFormat: value),
          ),
        ),
        if (widget.translationTypography.inheritSourceFormat)
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (options != null && onOptionsChanged != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('句内局部格式保留'),
                    subtitle: const Text('注入分隔符保留句中重点词斜体/粗体，异常自动降级纯文本'),
                    value: options.preserveInlineFormatTags,
                    onChanged: (value) => onOptionsChanged(
                      options.copyWith(preserveInlineFormatTags: value),
                    ),
                  ),
                if (widget.advancedMode) ...[
                  SwitchListTile(
                    key: const ValueKey<String>(
                      'translation_italic_font_switch',
                    ),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('译文斜体样式以字体区别'),
                    subtitle: const Text('开启后以楷体/仿宋等独立字体区分斜体与正体'),
                    value: useFontSwitch,
                    onChanged: (value) => widget.onTranslationTypographyChanged(
                      widget.translationTypography.copyWith(
                        italicMode: value
                            ? TranslationItalicMode.fontSwitch
                            : TranslationItalicMode.normal,
                      ),
                    ),
                  ),
                  if (useFontSwitch && isSerifTr)
                    Padding(
                      padding: const EdgeInsets.only(left: 16),
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('加粗衬线译文正体'),
                        subtitle: const Text(
                          '开启后以 600 字重显示衬线非斜体正体，与 400 楷体斜体拉开区分',
                        ),
                        value: widget.translationTypography.serifUprightBold,
                        onChanged: (value) =>
                            widget.onTranslationTypographyChanged(
                          widget.translationTypography.copyWith(
                            serifUprightBold: value,
                          ),
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

/// 共用的「翻译」设置项：翻译模式、同时排队翻译数、隐藏译文、双击翻译段落、段落合并策略及模型温控。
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
    this.modelRuntimeConfig,
    this.onModelRuntimeConfigChanged,
    this.lookupMenuConfig,
    this.onLookupMenuConfigChanged,
    this.onOpenWorldbook,
    this.onOpenCustomPreferences,
    this.onClearBookCache,
    this.activeModelKey = TranslationOptionsConfig.defaultModelKey,
    this.advancedMode = false,
    this.showModeAndRange = true,
    this.showDisplayAndFormat = false,
  });

  final bool translationMode;
  final ValueChanged<bool> onTranslationModeChanged;
  final int translationQueueSize;
  final ValueChanged<int>? onTranslationQueueSizeChanged;
  final TranslationPerformancePreset? performancePreset;
  final ValueChanged<TranslationPerformancePreset>? onPerformancePresetChanged;
  final ModelRuntimeConfig? modelRuntimeConfig;
  final ValueChanged<ModelRuntimeConfig>? onModelRuntimeConfigChanged;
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
  final VoidCallback? onOpenCustomPreferences;
  final VoidCallback? onClearBookCache;
  final String activeModelKey;
  final bool advancedMode;
  final bool showModeAndRange;
  final bool showDisplayAndFormat;

  @override
  State<ReaderTranslationSettingsSection> createState() =>
      _ReaderTranslationSettingsSectionState();
}

class _ReaderTranslationSettingsSectionState
    extends State<ReaderTranslationSettingsSection> {
  late int _draftQueueSize;
  late int _draftContextMaxChars;
  late double _draftTemperature;

  @override
  void initState() {
    super.initState();
    _draftQueueSize = widget.translationQueueSize.clamp(
      ReaderPreferences.minTranslationQueueSize,
      ReaderPreferences.maxTranslationQueueSize,
    );
    _draftContextMaxChars =
        widget.translationOptions.slidingContextMaxChars.clamp(
          TranslationOptionsConfig.minSlidingContextMaxChars,
          TranslationOptionsConfig.maxSlidingContextMaxChars,
        );
    _draftTemperature = TranslationOptionsConfig.snapTemperature(
      widget.translationOptions.temperature,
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
    if (oldWidget.translationOptions != widget.translationOptions) {
      _draftContextMaxChars =
          widget.translationOptions.slidingContextMaxChars.clamp(
            TranslationOptionsConfig.minSlidingContextMaxChars,
            TranslationOptionsConfig.maxSlidingContextMaxChars,
          );
      _draftTemperature = TranslationOptionsConfig.snapTemperature(
        widget.translationOptions.temperature,
      );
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
          const SettingsSectionHeader('通用'),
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
          const SizedBox(height: 10),
          const Text('译风预设'),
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
          if (widget.translationOptions.translationStyle.instruction
              .isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              widget.translationOptions.translationStyle.instruction,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
          const SizedBox(height: 12),
          const Text('段落合并策略'),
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
          const SizedBox(height: 4),
          Text(
            switch (widget.translationOptions.sentenceMergeMode) {
              SentenceMergeMode.fine =>
                '逐句独立翻译，句间隔离最清晰；对依赖前文指代的短句上下文较弱',
              SentenceMergeMode.balanced =>
                '默认均衡策略：目标约 180 字符、安全上限 6 术语并保护代词边界',
              SentenceMergeMode.longChunk =>
                '更长语义块（目标约 280 字符），减少拆段并增强长句连贯度，小模型耗时略高',
            },
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ],
        ],
        if (widget.showDisplayAndFormat)
          ReaderTranslationStyleSection(
            translationBlockStyle: widget.translationBlockStyle,
            onTranslationBlockStyleChanged:
                widget.onTranslationBlockStyleChanged ?? (_) {},
            translationTypography: widget.translationTypography,
            onTranslationTypographyChanged:
                widget.onTranslationTypographyChanged ?? (_) {},
            translationOptions: widget.onTranslationOptionsChanged != null
                ? widget.translationOptions
                : null,
            onTranslationOptionsChanged: widget.onTranslationOptionsChanged,
            bodyFontSize: widget.bodyFontSize,
            bodyFontFamily: widget.bodyFontFamily,
            bodyFontId: widget.bodyFontId,
            uiFontId: widget.uiFontId,
            customFonts: widget.customFonts,
            bodyIndentEm: widget.bodyIndentEm,
            advancedMode: widget.advancedMode,
          ),
        if (widget.showModeAndRange &&
            (widget.onOpenWorldbook != null ||
                (widget.advancedMode &&
                    (widget.onTranslationOptionsChanged != null ||
                        widget.onOpenCustomPreferences != null)))) ...[
          SettingsSectionHeader(widget.advancedMode ? '高级翻译与上下文' : '术语与世界书'),
          if (widget.onOpenWorldbook != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('术语库、世界书与译文替换'),
              subtitle: const Text('配置专名映射、本书背景设定及无损后处理替换'),
              trailing: const Icon(Icons.auto_stories_outlined),
              onTap: widget.onOpenWorldbook,
            ),
          if (widget.advancedMode &&
              widget.onTranslationOptionsChanged != null) ...[
            const SizedBox(height: 6),
            Text(
              'Temperature（采样温度）：${_draftTemperature.toStringAsFixed(1)}',
            ),
            Text(
              '0.0 最稳（推荐）· 0.1–0.3 略自然 · >0.4 小模型易丢标点/幻觉',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: _draftTemperature > 0.35
                        ? Theme.of(context).colorScheme.error
                        : Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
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
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('滑动上下文'),
              subtitle: const Text('按字符预算从近到远整句截取前文原文，不截断半句'),
              value: widget.translationOptions.slidingContextEnabled,
              onChanged: (value) => widget.onTranslationOptionsChanged!(
                widget.translationOptions.copyWith(
                  slidingContextEnabled: value,
                ),
              ),
            ),
            if (widget.translationOptions.slidingContextEnabled) ...[
              Text('前文上下文上限：$_draftContextMaxChars 字符（按整句截断，默认 300）'),
              Slider(
                key: const ValueKey<String>('context_max_chars_slider'),
                value: _draftContextMaxChars.toDouble(),
                min: TranslationOptionsConfig.minSlidingContextMaxChars
                    .toDouble(),
                max: TranslationOptionsConfig.maxSlidingContextMaxChars
                    .toDouble(),
                divisions: (TranslationOptionsConfig.maxSlidingContextMaxChars -
                        TranslationOptionsConfig.minSlidingContextMaxChars) ~/
                    50,
                onChanged: (value) => setState(
                  () => _draftContextMaxChars = (value / 50).round() * 50,
                ),
                onChangeEnd: (value) {
                  final next = ((value / 50).round() * 50).clamp(
                    TranslationOptionsConfig.minSlidingContextMaxChars,
                    TranslationOptionsConfig.maxSlidingContextMaxChars,
                  );
                  setState(() => _draftContextMaxChars = next);
                  widget.onTranslationOptionsChanged!(
                    widget.translationOptions.copyWith(
                      slidingContextMaxChars: next,
                    ),
                  );
                },
              ),
            ],
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('自定义 Prompt 模板'),
              subtitle: Text(
                widget.translationOptions
                        .promptTemplateForModel(widget.activeModelKey)
                        .trim()
                        .isEmpty
                    ? '当前使用：内置官方模板（推荐）'
                    : '当前使用：自定义模板（${widget.activeModelKey}）',
              ),
              trailing: const Icon(Icons.chevron_right_rounded),
              onTap: _openPromptTemplateEditor,
            ),
          ],
          if (widget.advancedMode && widget.onOpenCustomPreferences != null)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('自定义附加要求'),
              subtitle: const Text('仅建议在换用更大 GGUF 模型时按需添加'),
              trailing: const Icon(Icons.tune_rounded),
              onTap: widget.onOpenCustomPreferences,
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
          if (widget.modelRuntimeConfig != null) ...[
            const SizedBox(height: 8),
            Text(
              'Context：${widget.modelRuntimeConfig!.contextSize} · FlashAttention：${widget.modelRuntimeConfig!.effectiveFlashAttention ? '开' : '关'} · KV：${widget.modelRuntimeConfig!.kvCacheQuantized ? 'Q8_0' : 'F16'}',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            if (widget.advancedMode &&
                widget.onModelRuntimeConfigChanged != null) ...[
              const SizedBox(height: 12),
              const Text('上下文长度（Context Size）'),
              const SizedBox(height: 6),
              CompactOptionRow<int>(
                items: [
                  for (final size in ModelRuntimeConfig.contextChoices)
                    CompactOptionItem(value: size, label: '$size'),
                ],
                selectedValue: widget.modelRuntimeConfig!.contextSize,
                onSelected: (size) => widget.onModelRuntimeConfigChanged!(
                  widget.modelRuntimeConfig!.copyWith(
                    preset: TranslationPerformancePreset.custom,
                    contextSize: size,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('实验性 Vulkan GPU 卸载'),
                subtitle: const Text('仅部分驱动支持；高通等不兼容设备将自动回退 CPU'),
                value: widget.modelRuntimeConfig!.experimentalVulkanGpu,
                onChanged: (v) => widget.onModelRuntimeConfigChanged!(
                  widget.modelRuntimeConfig!.copyWith(
                    experimentalVulkanGpu: v,
                  ),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('过热保护'),
                subtitle: const Text('轻度升温加倍冷却，严重过热暂停自动预译（仍可手动翻译）'),
                value: widget.modelRuntimeConfig!.thermalProtection,
                onChanged: (v) => widget.onModelRuntimeConfigChanged!(
                  widget.modelRuntimeConfig!.copyWith(thermalProtection: v),
                ),
              ),
            ],
          ],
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
