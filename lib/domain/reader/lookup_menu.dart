import 'dart:convert';

class LookupMenuOption {
  const LookupMenuOption({
    required this.key,
    required this.title,
    this.visible = true,
  });

  final String key;
  final String title;
  final bool visible;

  LookupMenuOption copyWith({bool? visible}) =>
      LookupMenuOption(key: key, title: title, visible: visible ?? this.visible);

  Map<String, dynamic> toJson() => {
        'key': key,
        'visible': visible,
      };

  static LookupMenuOption fromJson(
    Map<String, dynamic> json,
    LookupMenuOption fallback,
  ) {
    return LookupMenuOption(
      key: fallback.key,
      title: fallback.title,
      visible: json['visible'] as bool? ?? fallback.visible,
    );
  }
}

class LookupMenuConfig {
  const LookupMenuConfig({
    required this.options,
    this.defaultExpanded = 0,
  });

  final List<LookupMenuOption> options;
  final int defaultExpanded;

  static const defaults = <LookupMenuOption>[
    LookupMenuOption(key: 'chinese', title: '汉语释义'),
    LookupMenuOption(key: 'english', title: '英语释义'),
    LookupMenuOption(key: 'professional', title: '专业释义'),
    LookupMenuOption(key: 'inflection', title: '词形变换'),
    LookupMenuOption(key: 'difficulty', title: '难度'),
    LookupMenuOption(key: 'custom', title: '自定义'),
  ];

  factory LookupMenuConfig.initial() =>
      const LookupMenuConfig(options: defaults, defaultExpanded: 0);

  String encode() => jsonEncode({
        'defaultExpanded': defaultExpanded,
        'options': [for (final option in options) option.toJson()],
      });

  static LookupMenuConfig parse(String? raw) {
    if (raw == null || raw.isEmpty) return LookupMenuConfig.initial();
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final list = (decoded['options'] as List<dynamic>? ?? const []);
      final byKey = {
        for (final option in defaults) option.key: option,
      };
      final options = <LookupMenuOption>[];
      for (final item in list) {
        if (item is! Map<String, dynamic>) continue;
        final key = item['key'] as String?;
        final fallback = key == null ? null : byKey[key];
        if (fallback == null) continue;
        options.add(LookupMenuOption.fromJson(item, fallback));
      }
      for (final fallback in defaults) {
        if (!options.any((option) => option.key == fallback.key)) {
          options.add(fallback);
        }
      }
      return LookupMenuConfig(
        options: options,
        defaultExpanded:
            (decoded['defaultExpanded'] as num?)?.toInt().clamp(0, 6) ?? 0,
      );
    } catch (_) {
      return LookupMenuConfig.initial();
    }
  }

  LookupMenuConfig copyWith({
    List<LookupMenuOption>? options,
    int? defaultExpanded,
  }) =>
      LookupMenuConfig(
        options: options ?? this.options,
        defaultExpanded: defaultExpanded ?? this.defaultExpanded,
      );
}
