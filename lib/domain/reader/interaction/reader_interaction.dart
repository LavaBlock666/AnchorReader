import 'dart:convert';

enum ReaderAction {
  none,
  translateParagraph,
  continuousTranslate,
  lookup,
  prevPage,
  nextPage,
  toggleToolbar,
}

const readerActionLabels = <ReaderAction, String>{
  ReaderAction.none: '无操作',
  ReaderAction.translateParagraph: '翻译段落',
  ReaderAction.continuousTranslate: '连续翻译',
  ReaderAction.lookup: '查词',
  ReaderAction.prevPage: '上一页',
  ReaderAction.nextPage: '下一页',
  ReaderAction.toggleToolbar: '显隐工具栏',
};

const gestureKeys = <String, String>{
  'tapText': '点按正文',
  'tapBlank': '点按空白',
  'doubleTap': '双击',
  'longPress': '长按',
  'leftZone': '左侧点击区',
  'rightZone': '右侧点击区',
  'volumeUp': '音量加',
  'volumeDown': '音量减',
};

const defaultGestureActions = <String, ReaderAction>{
  'tapText': ReaderAction.toggleToolbar,
  'tapBlank': ReaderAction.toggleToolbar,
  'doubleTap': ReaderAction.translateParagraph,
  'longPress': ReaderAction.none,
  'leftZone': ReaderAction.prevPage,
  'rightZone': ReaderAction.nextPage,
  'volumeUp': ReaderAction.prevPage,
  'volumeDown': ReaderAction.nextPage,
};

class ReaderGestures {
  const ReaderGestures(this.actions);

  final Map<String, ReaderAction> actions;

  factory ReaderGestures.defaults() =>
      ReaderGestures(Map<String, ReaderAction>.from(defaultGestureActions));

  ReaderAction actionFor(String key) =>
      actions[key] ?? defaultGestureActions[key] ?? ReaderAction.none;

  ReaderGestures copyWith(String key, ReaderAction action) {
    final next = Map<String, ReaderAction>.from(actions);
    next[key] = action;
    return ReaderGestures(next);
  }

  String encode() => jsonEncode({
        for (final entry in actions.entries) entry.key: entry.value.name,
      });

  static ReaderGestures parse(String? raw) {
    if (raw == null || raw.isEmpty) return ReaderGestures.defaults();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return ReaderGestures.defaults();
      final actions = Map<String, ReaderAction>.from(defaultGestureActions);
      for (final entry in decoded.entries) {
        final key = entry.key.toString();
        final name = entry.value.toString();
        final action = ReaderAction.values.firstWhere(
          (value) => value.name == name,
          orElse: () => ReaderAction.none,
        );
        actions[key] = action;
      }
      return ReaderGestures(actions);
    } catch (_) {
      return ReaderGestures.defaults();
    }
  }
}

class ReaderThemePreset {
  const ReaderThemePreset({
    required this.id,
    required this.name,
    required this.background,
    required this.original,
    required this.translation,
  });

  final String id;
  final String name;
  final int background;
  final int original;
  final int translation;
}

const readerThemePresets = <ReaderThemePreset>[
  ReaderThemePreset(
    id: 'warm',
    name: '暖纸',
    background: 0xFFF6F0E4,
    original: 0xFF2B2118,
    translation: 0xFF3A4A5A,
  ),
  ReaderThemePreset(
    id: 'paper',
    name: '纸白',
    background: 0xFFFFFFFF,
    original: 0xFF1F1F1F,
    translation: 0xFF3A4A5A,
  ),
  ReaderThemePreset(
    id: 'green',
    name: '护眼绿',
    background: 0xFFE8F1E4,
    original: 0xFF1E2D24,
    translation: 0xFF335244,
  ),
  ReaderThemePreset(
    id: 'night',
    name: '夜间',
    background: 0xFF15181C,
    original: 0xFFD5D8DC,
    translation: 0xFF9EB0C2,
  ),
];
