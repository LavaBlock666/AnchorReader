import 'dart:convert';

import 'package:material_ui/material_ui.dart';

/// 字体选择层级：界面字体 / 正文字体 / 译文字体。
enum FontPickerTier {
  ui,
  body,
  translation,
}

enum FontCategory {
  sync('跟随上级'),
  system('系统字体'),
  serif('衬线阅读'),
  sansSerif('无衬线'),
  monospace('等宽'),
  chinese('中文手写 / 仿宋');

  const FontCategory(this.label);

  final String label;
}

/// 中文（译文）斜体样式模式。
enum TranslationItalicMode {
  normal('正常斜体', '使用倾斜字形展示斜体与强调'),
  fontSwitch('字体区别', '按 CTeX 惯例正立切换楷体/仿宋区分');

  const TranslationItalicMode(this.label, this.description);

  final String label;
  final String description;

  static TranslationItalicMode fromId(String? raw) {
    for (final mode in TranslationItalicMode.values) {
      if (mode.name == raw) return mode;
    }
    return TranslationItalicMode.normal;
  }
}

class BuiltInFontOption {
  const BuiltInFontOption({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.category,
    required this.fontFamily,
    this.supportsFontWeight = true,
    this.minWeight = 100,
    this.maxWeight = 900,
  });

  final String id;
  final String label;
  final String subtitle;
  final FontCategory category;
  final String? fontFamily;
  final bool supportsFontWeight;
  final int minWeight;
  final int maxWeight;
}

class AppFontCatalog {
  static const String followUiId = 'followUi';
  static const String followBodyId = 'followBody';
  static const String systemId = 'system';
  static const String systemSerifId = 'systemSerif';
  static const String systemSansId = 'systemSans';
  static const String systemMonoId = 'systemMono';
  static const String literataId = 'literata';
  static const String ebGaramondId = 'ebGaramond';
  static const String interId = 'inter';
  static const String jetbrainsMonoId = 'jetbrainsMono';
  static const String lxgwWenKaiId = 'lxgwWenKai';
  static const String zhuqueFangsongId = 'zhuqueFangsong';
  static const String customPrefix = 'custom:';

  static const String lxgwWenKaiFamily = 'LXGWWenKai';
  static const String zhuqueFangsongFamily = 'ZhuqueFangsong';

  static const List<BuiltInFontOption> builtInFonts = <BuiltInFontOption>[
    BuiltInFontOption(
      id: systemId,
      label: '跟随操作系统',
      subtitle: '使用系统默认全局字体',
      category: FontCategory.system,
      fontFamily: null,
      supportsFontWeight: true,
    ),
    BuiltInFontOption(
      id: systemSerifId,
      label: '系统衬线',
      subtitle: '系统默认衬线/宋体',
      category: FontCategory.system,
      fontFamily: 'serif',
      supportsFontWeight: true,
    ),
    BuiltInFontOption(
      id: systemSansId,
      label: '系统无衬线',
      subtitle: '系统默认黑体/无衬线',
      category: FontCategory.system,
      fontFamily: 'sans-serif',
      supportsFontWeight: false,
      minWeight: 400,
      maxWeight: 400,
    ),
    BuiltInFontOption(
      id: systemMonoId,
      label: '系统等宽',
      subtitle: '系统 Monospace 字体',
      category: FontCategory.system,
      fontFamily: 'monospace',
      supportsFontWeight: false,
      minWeight: 400,
      maxWeight: 400,
    ),
    BuiltInFontOption(
      id: literataId,
      label: 'Literata',
      subtitle: 'Google 阅读衬线体（可变字重）',
      category: FontCategory.serif,
      fontFamily: 'Literata',
      supportsFontWeight: true,
    ),
    BuiltInFontOption(
      id: ebGaramondId,
      label: 'EB Garamond',
      subtitle: '古典文学衬线体（可变字重）',
      category: FontCategory.serif,
      fontFamily: 'EBGaramond',
      supportsFontWeight: true,
    ),
    BuiltInFontOption(
      id: interId,
      label: 'Inter',
      subtitle: '现代护眼无衬线（可变字重）',
      category: FontCategory.sansSerif,
      fontFamily: 'Inter',
      supportsFontWeight: true,
    ),
    BuiltInFontOption(
      id: jetbrainsMonoId,
      label: 'JetBrains Mono',
      subtitle: '高清晰等宽阅读体（可变字重）',
      category: FontCategory.monospace,
      fontFamily: 'JetBrainsMono',
      supportsFontWeight: true,
    ),
    BuiltInFontOption(
      id: lxgwWenKaiId,
      label: '霞鹜文楷 Lite',
      subtitle: '温润楷体中文阅读字库',
      category: FontCategory.chinese,
      fontFamily: lxgwWenKaiFamily,
      supportsFontWeight: false,
      minWeight: 400,
      maxWeight: 400,
    ),
    BuiltInFontOption(
      id: zhuqueFangsongId,
      label: '朱雀仿宋',
      subtitle: '传统书刊民国南宋仿宋体',
      category: FontCategory.chinese,
      fontFamily: zhuqueFangsongFamily,
      supportsFontWeight: false,
      minWeight: 400,
      maxWeight: 400,
    ),
  ];

  static final Map<String, BuiltInFontOption> _byId = <String, BuiltInFontOption>{
    for (final opt in builtInFonts) opt.id: opt,
  };

  static BuiltInFontOption? findBuiltIn(String id) => _byId[id];

  static bool isCustomFontId(String id) => id.startsWith(customPrefix);

  static String? customIdFromFontId(String id) =>
      isCustomFontId(id) ? id.substring(customPrefix.length) : null;

  static String makeCustomFontId(String customId) => '$customPrefix$customId';

  /// 将旧版 `ReaderFontFamily` / `TranslationFontFamily` 枚举名迁移为统一字体 ID。
  static String migrateLegacyFontId(String? raw, {required String fallback}) {
    if (raw == null || raw.trim().isEmpty) return fallback;
    final trimmed = raw.trim();
    switch (trimmed) {
      case 'serif':
        return systemSerifId;
      case 'sansSerif':
        return systemSansId;
      case 'system':
        return systemId;
      case 'followBody':
        return followBodyId;
      case 'followUi':
        return followUiId;
    }
    if (_byId.containsKey(trimmed) || isCustomFontId(trimmed)) {
      return trimmed;
    }
    return fallback;
  }

  static List<FontPickerOption> optionsForTier(
    FontPickerTier tier,
    List<CustomFontEntry> customFonts,
  ) {
    return <FontPickerOption>[
      if (tier == FontPickerTier.translation)
        const FontPickerOption(
          id: followBodyId,
          label: '跟随正文字体',
          subtitle: '与当前正文所选字体保持一致',
          category: FontCategory.sync,
        ),
      if (tier == FontPickerTier.body || tier == FontPickerTier.translation)
        const FontPickerOption(
          id: followUiId,
          label: '跟随界面字体',
          subtitle: '与全局界面设置字体保持一致',
          category: FontCategory.sync,
        ),
      for (final b in builtInFonts)
        FontPickerOption(
          id: b.id,
          label: b.label,
          subtitle: b.subtitle,
          category: b.category,
          fontFamily: b.fontFamily,
        ),
      for (final c in customFonts)
        FontPickerOption(
          id: makeCustomFontId(c.id),
          label: c.displayName,
          subtitle: '手动导入字体（${c.fileName}）',
          category: FontCategory.chinese,
          fontFamily: c.familyName,
          isCustom: true,
        ),
    ];
  }

  static String labelFor(
    String fontId,
    List<CustomFontEntry> customFonts,
  ) {
    if (fontId == followBodyId) return '跟随正文字体';
    if (fontId == followUiId) return '跟随界面字体';
    final builtIn = findBuiltIn(fontId);
    if (builtIn != null) return builtIn.label;
    final customId = customIdFromFontId(fontId);
    if (customId != null) {
      for (final c in customFonts) {
        if (c.id == customId) return c.displayName;
      }
      return '自定义字体（已移除）';
    }
    return '跟随操作系统';
  }

  static String? resolveConcreteFontFamily(
    String fontId,
    List<CustomFontEntry> customFonts,
  ) {
    final builtIn = findBuiltIn(fontId);
    if (builtIn != null) return builtIn.fontFamily;
    final customId = customIdFromFontId(fontId);
    if (customId != null) {
      for (final c in customFonts) {
        if (c.id == customId) return c.familyName;
      }
      return null;
    }
    return null;
  }

  static String? resolveUiFontFamily(
    String uiFontId,
    List<CustomFontEntry> customFonts,
  ) =>
      resolveConcreteFontFamily(uiFontId, customFonts);

  static String resolveEffectiveBodyFontId(String bodyFontId, String uiFontId) {
    if (bodyFontId == followUiId || bodyFontId == followBodyId) {
      return uiFontId;
    }
    return bodyFontId;
  }

  static String? resolveBodyFontFamily(
    String bodyFontId,
    String uiFontId,
    List<CustomFontEntry> customFonts,
  ) {
    final effectiveId = resolveEffectiveBodyFontId(bodyFontId, uiFontId);
    return resolveConcreteFontFamily(effectiveId, customFonts);
  }

  static String resolveEffectiveTranslationFontId(
    String translationFontId,
    String bodyFontId,
    String uiFontId,
  ) {
    if (translationFontId == followBodyId) {
      return resolveEffectiveBodyFontId(bodyFontId, uiFontId);
    }
    if (translationFontId == followUiId) {
      return uiFontId;
    }
    return translationFontId;
  }

  static String? resolveTranslationFontFamily(
    String translationFontId,
    String bodyFontId,
    String uiFontId,
    List<CustomFontEntry> customFonts,
  ) {
    final effectiveId = resolveEffectiveTranslationFontId(
      translationFontId,
      bodyFontId,
      uiFontId,
    );
    return resolveConcreteFontFamily(effectiveId, customFonts);
  }

  static bool supportsFontWeightForId(
    String effectiveFontId,
    List<CustomFontEntry> customFonts,
  ) {
    final builtIn = findBuiltIn(effectiveFontId);
    if (builtIn != null) return builtIn.supportsFontWeight;
    return false;
  }

  static (int min, int max) weightBoundsForId(
    String effectiveFontId,
    List<CustomFontEntry> customFonts,
  ) {
    final builtIn = findBuiltIn(effectiveFontId);
    if (builtIn != null) return (builtIn.minWeight, builtIn.maxWeight);
    return (400, 400);
  }

  /// 按 CTeX 中文排印惯例配对斜体替代字族：
  /// - 译文正体已是楷体（`lxgwWenKai` 或自定义楷体）时切换为 `朱雀仿宋`；
  /// - 其余情况（系统默认/宋体/黑体/无衬线/仿宋等）切换为 `霞鹜文楷 Lite`。
  static String resolveChineseItalicFontFamily(
    String effectiveTranslationFontId,
    List<CustomFontEntry> customFonts,
  ) {
    if (effectiveTranslationFontId == lxgwWenKaiId) {
      return zhuqueFangsongFamily;
    }
    final customId = customIdFromFontId(effectiveTranslationFontId);
    if (customId != null) {
      for (final c in customFonts) {
        if (c.id == customId) {
          final lower = c.displayName.toLowerCase();
          if (lower.contains('楷') || lower.contains('kai')) {
            return zhuqueFangsongFamily;
          }
          break;
        }
      }
    }
    return lxgwWenKaiFamily;
  }

  /// 判断当前生效的译文字体是否属于衬线类（用于 `字体区别` 模式下调高正体字重以区分楷体斜体）。
  static bool isSerifTranslationFont(
    String effectiveTranslationFontId,
    List<CustomFontEntry> customFonts,
  ) {
    if (effectiveTranslationFontId == systemSerifId ||
        effectiveTranslationFontId == literataId ||
        effectiveTranslationFontId == ebGaramondId ||
        effectiveTranslationFontId == zhuqueFangsongId) {
      return true;
    }
    final customId = customIdFromFontId(effectiveTranslationFontId);
    if (customId != null) {
      for (final c in customFonts) {
        if (c.id == customId) {
          final hay = '${c.displayName} ${c.fileName}'.toLowerCase();
          return hay.contains('serif') ||
              hay.contains('宋') ||
              hay.contains('明') ||
              hay.contains('song') ||
              hay.contains('ming') ||
              hay.contains('garamond') ||
              hay.contains('literata');
        }
      }
    }
    return false;
  }

  static FontWeight _fontWeightFromInt(int raw) {
    final snapped = ((raw / 100).round() * 100).clamp(100, 900);
    return switch (snapped) {
      100 => FontWeight.w100,
      200 => FontWeight.w200,
      300 => FontWeight.w300,
      400 => FontWeight.w400,
      500 => FontWeight.w500,
      600 => FontWeight.w600,
      700 => FontWeight.w700,
      800 => FontWeight.w800,
      _ => FontWeight.w900,
    };
  }

  /// 在 `字体区别` 模式下且当前生效译文字体为衬线类时，调高非斜体译文正体字重以区分 400 楷体斜体；
  /// 非衬线字体自动跳过。若 [style] 已显式带有更高字重（如粗体），不会降级。
  static TextStyle applyTranslationUprightStyle(
    TextStyle style, {
    required TranslationItalicMode italicMode,
    required String effectiveTranslationFontId,
    required List<CustomFontEntry> customFonts,
    required int serifUprightFontWeight,
  }) {
    if (italicMode != TranslationItalicMode.fontSwitch ||
        !isSerifTranslationFont(effectiveTranslationFontId, customFonts)) {
      return style;
    }
    final target = _fontWeightFromInt(serifUprightFontWeight.clamp(400, 700));
    final current = style.fontWeight;
    if (current != null && current.value > target.value) {
      return style;
    }
    return style.copyWith(fontWeight: target);
  }

  /// 为中文译文中的斜体片段应用用户选定的 [TranslationItalicMode]。
  /// `fontSwitch` 模式下非粗体斜体固定使用 `w400`，避免继承加粗衬线正体字重导致区分度下降。
  static TextStyle applyTranslationItalicStyle(
    TextStyle style, {
    required TranslationItalicMode italicMode,
    required String effectiveTranslationFontId,
    required List<CustomFontEntry> customFonts,
    bool preserveBoldWeight = false,
  }) {
    if (italicMode == TranslationItalicMode.normal) {
      return style.copyWith(fontStyle: FontStyle.italic);
    }
    return style.copyWith(
      fontStyle: FontStyle.normal,
      fontFamily: resolveChineseItalicFontFamily(
        effectiveTranslationFontId,
        customFonts,
      ),
      fontWeight: preserveBoldWeight ? style.fontWeight : FontWeight.w400,
    );
  }
}

class FontPickerOption {
  const FontPickerOption({
    required this.id,
    required this.label,
    required this.subtitle,
    required this.category,
    this.fontFamily,
    this.isCustom = false,
  });

  final String id;
  final String label;
  final String subtitle;
  final FontCategory category;
  final String? fontFamily;
  final bool isCustom;
}

@immutable
class CustomFontEntry {
  const CustomFontEntry({
    required this.id,
    required this.displayName,
    required this.fileName,
    required this.familyName,
    required this.addedAt,
  });

  final String id;
  final String displayName;
  final String fileName;
  final String familyName;
  final int addedAt;

  String get fontId => AppFontCatalog.makeCustomFontId(id);

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'displayName': displayName,
        'fileName': fileName,
        'familyName': familyName,
        'addedAt': addedAt,
      };

  static CustomFontEntry? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    final displayName = raw['displayName']?.toString().trim() ?? '';
    final fileName = raw['fileName']?.toString().trim() ?? '';
    final familyName = raw['familyName']?.toString().trim() ?? '';
    final addedAt = (raw['addedAt'] as num?)?.toInt() ?? 0;
    if (id.isEmpty || fileName.isEmpty || familyName.isEmpty) return null;
    return CustomFontEntry(
      id: id,
      displayName: displayName.isEmpty ? fileName : displayName,
      fileName: fileName,
      familyName: familyName,
      addedAt: addedAt,
    );
  }

  static String encodeList(List<CustomFontEntry> items) =>
      jsonEncode(<Map<String, dynamic>>[
        for (final item in items) item.toJson(),
      ]);

  static List<CustomFontEntry> decodeList(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const <CustomFontEntry>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <CustomFontEntry>[];
      final out = <CustomFontEntry>[];
      for (final item in decoded) {
        final entry = fromJson(item);
        if (entry != null) out.add(entry);
      }
      return List<CustomFontEntry>.unmodifiable(out);
    } catch (_) {
      return const <CustomFontEntry>[];
    }
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CustomFontEntry &&
          other.id == id &&
          other.displayName == displayName &&
          other.fileName == fileName &&
          other.familyName == familyName &&
          other.addedAt == addedAt);

  @override
  int get hashCode =>
      Object.hash(id, displayName, fileName, familyName, addedAt);
}
