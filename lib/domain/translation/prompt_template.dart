/// Supported template placeholders exposed to users and validated in UI/domain.
const List<String> promptTemplatePlaceholders = <String>[
  '{{worldbook}}',
  '{{glossary}}',
  '{{guidance}}',
  '{{context}}',
  '{{preferences}}',
  '{{style}}',
  '{{source}}',
];

const String defaultPromptTemplate = '''【背景信息】
{{worldbook}}

【翻译要求】
{{style}}
{{preferences}}

{{context}}

{{glossary}}

{{guidance}}

【待翻译文本】
{{source}}''';

class PromptTemplateValidation {
  const PromptTemplateValidation({
    required this.isValid,
    this.errorMessage,
    this.warnings = const <String>[],
  });

  final bool isValid;
  final String? errorMessage;
  final List<String> warnings;
}

final RegExp _placeholderPattern = RegExp(r'\{\{([^{}]+)\}\}');

PromptTemplateValidation validatePromptTemplate(String rawTemplate) {
  final trimmed = rawTemplate.trim();
  if (trimmed.isEmpty) {
    return const PromptTemplateValidation(isValid: true);
  }
  if (!trimmed.contains('{{source}}')) {
    return const PromptTemplateValidation(
      isValid: false,
      errorMessage: '模板必须包含 {{source}} 占位符',
    );
  }
  final warnings = <String>[];
  for (final match in _placeholderPattern.allMatches(trimmed)) {
    final token = '{{${match.group(1)}}}';
    if (!promptTemplatePlaceholders.contains(token) &&
        !warnings.contains('未识别占位符：$token')) {
      warnings.add('未识别占位符：$token');
    }
  }
  return PromptTemplateValidation(isValid: true, warnings: warnings);
}

String renderPromptTemplate({
  required String template,
  required String worldbookBlock,
  required String glossaryBlock,
  String guidanceBlock = '',
  required String contextBlock,
  required String styleInstruction,
  required String sourceText,
  String preferencesBlock = '',
  String backgroundBlock = '',
  List<String> taskItems = const <String>[],
  String tagClause = '',
}) {
  final effectiveTemplate = template.trim();
  final src = sourceText.trim();

  if (effectiveTemplate.isEmpty) {
    final bg = backgroundBlock.trim();
    final ctx = contextBlock.trim();
    final gl = glossaryBlock.trim();
    final gd = guidanceBlock.trim();
    final tag = tagClause.trim();
    final tasks = [
      for (final item in taskItems)
        if (item.trim().isNotEmpty) item.trim(),
    ];
    final taskBlock = tasks.isEmpty
        ? ''
        : '【翻译要求】\n${[
            for (var i = 0; i < tasks.length; i++) '${i + 1}、${tasks[i]}',
          ].join('\n')}';

    // Static prefix (worldbook + style + preferences) comes BEFORE dynamic
    // per-sentence sections (context + glossary + guidance + tagClause + source)
    // so llamadart KV-cache prefix reuse hits across consecutive sentences.
    if (bg.isEmpty && taskBlock.isEmpty && ctx.isEmpty && tag.isEmpty) {
      return [
        if (gl.isNotEmpty) gl,
        if (gd.isNotEmpty) gd,
        '将以下文本翻译为中文，注意只需要输出翻译后的结果，不要额外解释：\n\n$src',
      ].join('\n');
    }

    return [
      if (bg.isNotEmpty) bg,
      if (taskBlock.isNotEmpty) taskBlock,
      if (ctx.isNotEmpty) ctx,
      if (gl.isNotEmpty) gl,
      if (gd.isNotEmpty) gd,
      if (tag.isNotEmpty) '【格式要求】\n$tag',
      '请将【待翻译文本】翻译为中文，注意只需要输出翻译后的结果，不要额外解释。\n\n【待翻译文本】\n$src',
    ].join('\n\n');
  }

  final normalizedStyle = styleInstruction.trim();
  final combinedStyle = [
    if (normalizedStyle.isNotEmpty) normalizedStyle,
    if (tagClause.trim().isNotEmpty) tagClause.trim(),
  ].join(' ');

  final gd = guidanceBlock.trim();
  final gl = glossaryBlock.trim();
  final hasGuidancePlaceholder = effectiveTemplate.contains('{{guidance}}');
  final hasGlossaryPlaceholder = effectiveTemplate.contains('{{glossary}}');

  final effectiveGlossary = (!hasGuidancePlaceholder && gd.isNotEmpty)
      ? (gl.isEmpty ? gd : '$gl\n\n$gd')
      : gl;
  final effectiveSource =
      (!hasGuidancePlaceholder && !hasGlossaryPlaceholder && gd.isNotEmpty)
          ? '$gd\n\n$src'
          : src;

  final rendered = effectiveTemplate
      .replaceAll('{{worldbook}}', worldbookBlock.trim())
      .replaceAll('{{glossary}}', effectiveGlossary)
      .replaceAll('{{guidance}}', gd)
      .replaceAll('{{context}}', contextBlock.trim())
      .replaceAll('{{preferences}}', preferencesBlock.trim())
      .replaceAll('{{style}}', combinedStyle)
      .replaceAll('{{source}}', effectiveSource);

  final cleanedLines = <String>[
    for (final line in rendered.replaceAll('\r\n', '\n').split('\n'))
      line.trim().isEmpty ? '' : line.trimRight(),
  ];
  return cleanedLines
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
