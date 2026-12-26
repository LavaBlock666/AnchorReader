import 'package:flutter/foundation.dart';

import '../../theme/app_theme_config.dart';
import '../../translation/model_runtime_config.dart';
import '../../translation/translation_options_config.dart';
import 'font_config.dart';
import '../interaction/lookup_menu.dart';
import '../navigation/reader_annotations.dart';
import 'reader_display_config.dart';
import '../translation/translation_block_style.dart';
import '../translation/translation_typography.dart';
import 'typography_settings.dart';

/// 阅读器与首页「设置」共享的统一偏好快照。
@immutable
class ReaderPreferences {
  const ReaderPreferences({
    this.themeId = defaultThemeId,
    this.customTheme = CustomThemeConfig.defaults,
    this.uiFontId = AppFontCatalog.systemId,
    this.uiFontScale = defaultUiFontScale,
    this.customFonts = const <CustomFontEntry>[],
    this.translationBlockStyle = TranslationBlockStyle.quote,
    this.translationTypography = TranslationTypographyConfig.defaults,
    this.fontSize = 18.0,
    this.typography = TypographySettings.defaults,
    this.brightness = -1.0,
    this.showTopInfo = true,
    this.showBottomInfo = true,
    this.statusBarMode = StatusBarMode.native,
    this.topInfoPlacement = TopInfoPlacement.pageTop,
    this.bottomInfoLayout = BottomInfoLayout.centered,
    this.scrollInfoMode = ScrollInfoMode.hidden,
    this.verticalScroll = false,
    this.volumePaging = true,
    this.edgePaging = true,
    this.edgeLeftNext = false,
    this.toolbarHideSeconds = 3.0,
    this.keepTranslationTogether = true,
    this.translationMode = false,
    this.hideTranslations = false,
    this.doubleTapAction = 'translate',
    this.translationQueueSize = defaultTranslationQueueSize,
    this.quickLookup = true,
    this.suppressShortLinks = true,
    this.advancedMode = false,
    this.translationDebugButton = false,
    this.defaultHighlightColor = HighlightColor.amber,
    this.modelRuntimeConfig = ModelRuntimeConfig.defaults,
    this.translationOptions = TranslationOptionsConfig.defaults,
    this.lookupMenus = const LookupMenuConfig(
      options: LookupMenuConfig.defaults,
      defaultExpanded: 0,
    ),
  });

  static const defaults = ReaderPreferences();
  static const defaultUiFontScale = 1.0;
  static const minUiFontScale = 0.85;
  static const maxUiFontScale = 1.25;
  static const defaultTranslationQueueSize = 4;
  static const minTranslationQueueSize = 1;
  static const maxTranslationQueueSize = 12;

  static const themeKey = 'reader.theme';
  static const customThemeKey = 'reader.custom_theme.v1';
  static const uiFontKey = 'reader.ui_font';
  static const uiFontScaleKey = 'reader.ui_font_scale';
  static const customFontsKey = 'reader.custom_fonts.v1';
  static const translationBlockStyleKey = 'reader.translation_block_style';
  static const translationTypographyKey = 'reader.translation_typography.v1';
  static const fontSizeKey = 'reader.font_size';
  static const typographyKey = 'reader.typography.v1';
  static const brightnessKey = 'reader.brightness';
  static const showTopKey = 'reader.show_top_info';
  static const showBottomKey = 'reader.show_bottom_info';
  static const statusBarModeKey = 'reader.status_bar_mode';
  static const topInfoPlacementKey = 'reader.top_info_placement';
  static const bottomInfoLayoutKey = 'reader.bottom_info_layout';
  static const scrollInfoModeKey = 'reader.scroll_info_mode';
  static const flowKey = 'reader.flow';
  static const volumePagingKey = 'reader.volume_paging';
  static const edgePagingKey = 'reader.edge_paging';
  static const edgeLeftNextKey = 'reader.edge_left_next';
  static const toolbarHideKey = 'reader.toolbar_hide_seconds';
  static const keepTogetherKey = 'reader.keep_translation_page';
  static const translationModeKey = 'reader.translation_mode';
  static const hideTranslationsKey = 'reader.hide_translations';
  static const doubleTapKey = 'reader.double_tap_action';
  static const translationQueueSizeKey = 'reader.translation_queue_size';
  static const quickLookupKey = 'reader.quick_lookup';
  static const suppressShortLinksKey = 'reader.suppress_short_links';
  static const advancedModeKey = 'reader.advanced_mode';
  static const translationDebugButtonKey = 'reader.translation_debug_button';
  static const defaultHighlightColorKey = 'reader.default_highlight_color';
  static const modelRuntimeConfigKey = 'reader.model_runtime.v1';
  static const translationOptionsKey = 'reader.translation_options.v1';
  static const lookupMenusKey = 'reader.lookup_menus';

  final String themeId;
  final CustomThemeConfig customTheme;
  final String uiFontId;
  final double uiFontScale;
  final List<CustomFontEntry> customFonts;
  final TranslationBlockStyle translationBlockStyle;
  final TranslationTypographyConfig translationTypography;
  final double fontSize;
  final TypographySettings typography;
  final double brightness;
  final bool showTopInfo;
  final bool showBottomInfo;
  final StatusBarMode statusBarMode;
  final TopInfoPlacement topInfoPlacement;
  final BottomInfoLayout bottomInfoLayout;
  final ScrollInfoMode scrollInfoMode;
  final bool verticalScroll;
  final bool volumePaging;
  final bool edgePaging;
  final bool edgeLeftNext;
  final double toolbarHideSeconds;
  final bool keepTranslationTogether;
  final bool translationMode;
  final bool hideTranslations;
  final String doubleTapAction;
  final int translationQueueSize;
  final bool quickLookup;
  final bool suppressShortLinks;
  final bool advancedMode;
  final bool translationDebugButton;
  final HighlightColor defaultHighlightColor;
  final ModelRuntimeConfig modelRuntimeConfig;
  final TranslationOptionsConfig translationOptions;
  final LookupMenuConfig lookupMenus;

  factory ReaderPreferences.fromSettingsMap(Map<String, String> map) {
    final uiFontScale = (double.tryParse(map[uiFontScaleKey] ?? '') ??
            defaultUiFontScale)
        .clamp(minUiFontScale, maxUiFontScale)
        .toDouble();
    final fontSize = (double.tryParse(map[fontSizeKey] ?? '') ?? 18.0)
        .clamp(16.0, 40.0)
        .toDouble();
    final brightness = (double.tryParse(map[brightnessKey] ?? '') ?? -1.0)
        .clamp(-1.0, 1.0)
        .toDouble();
    final toolbarSeconds =
        (double.tryParse(map[toolbarHideKey] ?? '') ?? 3.0)
            .clamp(0.0, 10.0)
            .toDouble();
    final queueSize =
        (int.tryParse(map[translationQueueSizeKey] ?? '') ??
                defaultTranslationQueueSize)
            .clamp(minTranslationQueueSize, maxTranslationQueueSize);
    final rawTopPlacement = map[topInfoPlacementKey];
    final topPlacement = rawTopPlacement != null
        ? TopInfoPlacement.fromId(rawTopPlacement)
        : (map[showTopKey] == '0'
              ? TopInfoPlacement.hidden
              : TopInfoPlacement.pageTop);
    final rawBottomLayout = map[bottomInfoLayoutKey];
    final bottomLayout = rawBottomLayout != null
        ? BottomInfoLayout.fromId(rawBottomLayout)
        : (map[showBottomKey] == '0'
              ? BottomInfoLayout.hidden
              : BottomInfoLayout.centered);
    return ReaderPreferences(
      themeId: normalizeThemeId(map[themeKey]),
      customTheme: CustomThemeConfig.parse(map[customThemeKey]),
      uiFontId: AppFontCatalog.migrateLegacyFontId(
        map[uiFontKey],
        fallback: AppFontCatalog.systemId,
      ),
      uiFontScale: uiFontScale,
      customFonts: CustomFontEntry.decodeList(map[customFontsKey]),
      translationBlockStyle: TranslationBlockStyle.fromId(
        map[translationBlockStyleKey],
      ),
      translationTypography: TranslationTypographyConfig.parse(
        map[translationTypographyKey],
      ),
      fontSize: fontSize,
      typography: TypographySettings.parse(map[typographyKey]),
      brightness: brightness,
      showTopInfo: topPlacement != TopInfoPlacement.hidden,
      showBottomInfo: bottomLayout != BottomInfoLayout.hidden,
      statusBarMode: StatusBarMode.fromId(map[statusBarModeKey]),
      topInfoPlacement: topPlacement,
      bottomInfoLayout: bottomLayout,
      scrollInfoMode: ScrollInfoMode.fromId(map[scrollInfoModeKey]),
      verticalScroll: map[flowKey] == 'scrolled',
      volumePaging: map[volumePagingKey] != '0',
      edgePaging: map[edgePagingKey] != '0',
      edgeLeftNext: map[edgeLeftNextKey] == '1',
      toolbarHideSeconds: toolbarSeconds,
      keepTranslationTogether: map[keepTogetherKey] != '0',
      translationMode: map[translationModeKey] == '1',
      hideTranslations: map[hideTranslationsKey] == '1',
      doubleTapAction: map[doubleTapKey] ?? 'translate',
      translationQueueSize: queueSize,
      quickLookup: map[quickLookupKey] != '0',
      suppressShortLinks: map[suppressShortLinksKey] != '0',
      advancedMode: map[advancedModeKey] == '1',
      translationDebugButton: map[translationDebugButtonKey] == '1',
      defaultHighlightColor:
          HighlightColor.fromId(map[defaultHighlightColorKey]),
      modelRuntimeConfig: ModelRuntimeConfig.parse(map[modelRuntimeConfigKey]),
      translationOptions: TranslationOptionsConfig.parse(
        map[translationOptionsKey],
      ),
      lookupMenus: LookupMenuConfig.parse(map[lookupMenusKey]),
    );
  }

  ReaderPreferences copyWith({
    String? themeId,
    CustomThemeConfig? customTheme,
    String? uiFontId,
    double? uiFontScale,
    List<CustomFontEntry>? customFonts,
    TranslationBlockStyle? translationBlockStyle,
    TranslationTypographyConfig? translationTypography,
    double? fontSize,
    TypographySettings? typography,
    double? brightness,
    bool? showTopInfo,
    bool? showBottomInfo,
    StatusBarMode? statusBarMode,
    TopInfoPlacement? topInfoPlacement,
    BottomInfoLayout? bottomInfoLayout,
    ScrollInfoMode? scrollInfoMode,
    bool? verticalScroll,
    bool? volumePaging,
    bool? edgePaging,
    bool? edgeLeftNext,
    double? toolbarHideSeconds,
    bool? keepTranslationTogether,
    bool? translationMode,
    bool? hideTranslations,
    String? doubleTapAction,
    int? translationQueueSize,
    bool? quickLookup,
    bool? suppressShortLinks,
    bool? advancedMode,
    bool? translationDebugButton,
    HighlightColor? defaultHighlightColor,
    ModelRuntimeConfig? modelRuntimeConfig,
    TranslationOptionsConfig? translationOptions,
    LookupMenuConfig? lookupMenus,
  }) {
    return ReaderPreferences(
      themeId: themeId == null ? this.themeId : normalizeThemeId(themeId),
      customTheme: customTheme ?? this.customTheme,
      uiFontId: uiFontId ?? this.uiFontId,
      uiFontScale: (uiFontScale ?? this.uiFontScale)
          .clamp(minUiFontScale, maxUiFontScale)
          .toDouble(),
      customFonts: customFonts ?? this.customFonts,
      translationBlockStyle:
          translationBlockStyle ?? this.translationBlockStyle,
      translationTypography:
          translationTypography ?? this.translationTypography,
      fontSize: (fontSize ?? this.fontSize).clamp(16.0, 40.0).toDouble(),
      typography: typography ?? this.typography,
      brightness: (brightness ?? this.brightness).clamp(-1.0, 1.0).toDouble(),
      showTopInfo: topInfoPlacement != null
          ? topInfoPlacement != TopInfoPlacement.hidden
          : (showTopInfo ?? this.showTopInfo),
      showBottomInfo: bottomInfoLayout != null
          ? bottomInfoLayout != BottomInfoLayout.hidden
          : (showBottomInfo ?? this.showBottomInfo),
      statusBarMode: statusBarMode ?? this.statusBarMode,
      topInfoPlacement: topInfoPlacement ?? this.topInfoPlacement,
      bottomInfoLayout: bottomInfoLayout ?? this.bottomInfoLayout,
      scrollInfoMode: scrollInfoMode ?? this.scrollInfoMode,
      verticalScroll: verticalScroll ?? this.verticalScroll,
      volumePaging: volumePaging ?? this.volumePaging,
      edgePaging: edgePaging ?? this.edgePaging,
      edgeLeftNext: edgeLeftNext ?? this.edgeLeftNext,
      toolbarHideSeconds:
          (toolbarHideSeconds ?? this.toolbarHideSeconds).clamp(0.0, 10.0).toDouble(),
      keepTranslationTogether:
          keepTranslationTogether ?? this.keepTranslationTogether,
      translationMode: translationMode ?? this.translationMode,
      hideTranslations: hideTranslations ?? this.hideTranslations,
      doubleTapAction: doubleTapAction ?? this.doubleTapAction,
      translationQueueSize:
          (translationQueueSize ?? this.translationQueueSize)
              .clamp(minTranslationQueueSize, maxTranslationQueueSize),
      quickLookup: quickLookup ?? this.quickLookup,
      suppressShortLinks: suppressShortLinks ?? this.suppressShortLinks,
      advancedMode: advancedMode ?? this.advancedMode,
      translationDebugButton:
          translationDebugButton ?? this.translationDebugButton,
      defaultHighlightColor:
          defaultHighlightColor ?? this.defaultHighlightColor,
      modelRuntimeConfig: modelRuntimeConfig ?? this.modelRuntimeConfig,
      translationOptions: translationOptions ?? this.translationOptions,
      lookupMenus: lookupMenus ?? this.lookupMenus,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ReaderPreferences &&
        other.themeId == themeId &&
        other.customTheme == customTheme &&
        other.uiFontId == uiFontId &&
        other.uiFontScale == uiFontScale &&
        listEquals(other.customFonts, customFonts) &&
        other.translationBlockStyle == translationBlockStyle &&
        other.translationTypography == translationTypography &&
        other.fontSize == fontSize &&
        other.typography == typography &&
        other.brightness == brightness &&
        other.showTopInfo == showTopInfo &&
        other.showBottomInfo == showBottomInfo &&
        other.statusBarMode == statusBarMode &&
        other.topInfoPlacement == topInfoPlacement &&
        other.bottomInfoLayout == bottomInfoLayout &&
        other.scrollInfoMode == scrollInfoMode &&
        other.verticalScroll == verticalScroll &&
        other.volumePaging == volumePaging &&
        other.edgePaging == edgePaging &&
        other.edgeLeftNext == edgeLeftNext &&
        other.toolbarHideSeconds == toolbarHideSeconds &&
        other.keepTranslationTogether == keepTranslationTogether &&
        other.translationMode == translationMode &&
        other.hideTranslations == hideTranslations &&
        other.doubleTapAction == doubleTapAction &&
        other.translationQueueSize == translationQueueSize &&
        other.quickLookup == quickLookup &&
        other.suppressShortLinks == suppressShortLinks &&
        other.advancedMode == advancedMode &&
        other.translationDebugButton == translationDebugButton &&
        other.defaultHighlightColor == defaultHighlightColor &&
        other.modelRuntimeConfig == modelRuntimeConfig &&
        other.translationOptions == translationOptions &&
        other.lookupMenus == lookupMenus;
  }

  @override
  int get hashCode => Object.hashAll([
        themeId,
        customTheme,
        uiFontId,
        uiFontScale,
        Object.hashAll(customFonts),
        translationBlockStyle,
        translationTypography,
        fontSize,
        typography,
        brightness,
        showTopInfo,
        showBottomInfo,
        statusBarMode,
        topInfoPlacement,
        bottomInfoLayout,
        scrollInfoMode,
        verticalScroll,
        volumePaging,
        edgePaging,
        edgeLeftNext,
        toolbarHideSeconds,
        keepTranslationTogether,
        translationMode,
        hideTranslations,
        doubleTapAction,
        translationQueueSize,
        quickLookup,
        suppressShortLinks,
        advancedMode,
        translationDebugButton,
        defaultHighlightColor,
        modelRuntimeConfig,
        translationOptions,
        lookupMenus,
      ]);
}
