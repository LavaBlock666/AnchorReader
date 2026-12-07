import 'package:flutter/foundation.dart';

import 'typography_settings.dart';

/// 阅读器与首页「设置」共享的统一偏好快照。
@immutable
class ReaderPreferences {
  const ReaderPreferences({
    this.themeId = 'paper',
    this.fontSize = 18.0,
    this.typography = TypographySettings.defaults,
    this.brightness = -1.0,
    this.showTopInfo = true,
    this.showBottomInfo = true,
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
  });

  static const defaults = ReaderPreferences();
  static const defaultTranslationQueueSize = 4;
  static const minTranslationQueueSize = 1;
  static const maxTranslationQueueSize = 12;

  static const themeKey = 'reader.theme';
  static const fontSizeKey = 'reader.font_size';
  static const typographyKey = 'reader.typography.v1';
  static const brightnessKey = 'reader.brightness';
  static const showTopKey = 'reader.show_top_info';
  static const showBottomKey = 'reader.show_bottom_info';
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

  final String themeId;
  final double fontSize;
  final TypographySettings typography;
  final double brightness;
  final bool showTopInfo;
  final bool showBottomInfo;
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

  factory ReaderPreferences.fromSettingsMap(Map<String, String> map) {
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
    return ReaderPreferences(
      themeId: map[themeKey] ?? 'paper',
      fontSize: fontSize,
      typography: TypographySettings.parse(map[typographyKey]),
      brightness: brightness,
      showTopInfo: map[showTopKey] != '0',
      showBottomInfo: map[showBottomKey] != '0',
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
    );
  }

  ReaderPreferences copyWith({
    String? themeId,
    double? fontSize,
    TypographySettings? typography,
    double? brightness,
    bool? showTopInfo,
    bool? showBottomInfo,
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
  }) {
    return ReaderPreferences(
      themeId: themeId ?? this.themeId,
      fontSize: (fontSize ?? this.fontSize).clamp(16.0, 40.0).toDouble(),
      typography: typography ?? this.typography,
      brightness: (brightness ?? this.brightness).clamp(-1.0, 1.0).toDouble(),
      showTopInfo: showTopInfo ?? this.showTopInfo,
      showBottomInfo: showBottomInfo ?? this.showBottomInfo,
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
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ReaderPreferences &&
        other.themeId == themeId &&
        other.fontSize == fontSize &&
        other.typography == typography &&
        other.brightness == brightness &&
        other.showTopInfo == showTopInfo &&
        other.showBottomInfo == showBottomInfo &&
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
        other.quickLookup == quickLookup;
  }

  @override
  int get hashCode => Object.hashAll([
        themeId,
        fontSize,
        typography,
        brightness,
        showTopInfo,
        showBottomInfo,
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
      ]);
}
