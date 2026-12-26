/// Supported template placeholders exposed to users and validated in UI/domain.
const List<String> promptTemplatePlaceholders = <String>[
  '{{worldbook}}',
  '{{context}}',
  '{{glossary}}',
  '{{guidance}}',
  '{{source}}',
  '{{tasks}}',
  '{{preferences}}',
  '{{style}}',
];

const String defaultPromptTemplate = '''{{worldbook}}

{{context}}

{{glossary}}

{{guidance}}

【待翻译文本】
{{source}}

{{tasks}}''';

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
  final bg = backgroundBlock.trim();
  final ctx = contextBlock.trim();
  final gl = glossaryBlock.trim();
  final gd = guidanceBlock.trim();
  final tag = tagClause.trim();
  final tasks = [
    for (final item in taskItems)
      if (item.trim().isNotEmpty) item.trim(),
    if (tag.isNotEmpty) tag,
  ];
  final taskList = <String>[
    ...tasks,
    '将【待翻译文本】翻译为中文，注意只需要输出翻译后的结果，不要额外解释。',
  ];
  final renderedTaskBlock = '【翻译任务】\n${[
    for (var i = 0; i < taskList.length; i++) '${i + 1}、${taskList[i]}',
  ].join('\n')}';

  if (effectiveTemplate.isEmpty) {
    // Static prefix (worldbook) stays at the very top for llamadart KV-cache
    // prefix reuse, while 【翻译任务】 sits right AFTER 【待翻译文本】 matching
    // the official Hy-MT3 Personalization template for strongest adherence.
    if (bg.isEmpty && tasks.isEmpty && ctx.isEmpty) {
      return [
        if (gl.isNotEmpty) gl,
        if (gd.isNotEmpty) gd,
        '将以下文本翻译为中文，注意只需要输出翻译后的结果，不要额外解释：\n\n$src',
      ].join('\n');
    }

    return [
      if (bg.isNotEmpty) bg,
      if (ctx.isNotEmpty) ctx,
      if (gl.isNotEmpty) gl,
      if (gd.isNotEmpty) gd,
      '【待翻译文本】\n$src',
      renderedTaskBlock,
    ].join('\n\n');
  }

  final hasTasksPlaceholder = effectiveTemplate.contains('{{tasks}}');
  final hasStylePlaceholder = effectiveTemplate.contains('{{style}}');
  final normalizedStyle = styleInstruction.trim();
  final combinedStyle = hasTasksPlaceholder
      ? normalizedStyle
      : [
          if (normalizedStyle.isNotEmpty) normalizedStyle,
          if (tag.isNotEmpty) tag,
        ].join(' ');

  final hasGuidancePlaceholder = effectiveTemplate.contains('{{guidance}}');
  final hasGlossaryPlaceholder = effectiveTemplate.contains('{{glossary}}');

  final effectiveGlossary = (!hasGuidancePlaceholder && gd.isNotEmpty)
      ? (gl.isEmpty ? gd : '$gl\n\n$gd')
      : gl;
  final effectiveSource =
      (!hasGuidancePlaceholder && !hasGlossaryPlaceholder && gd.isNotEmpty)
          ? '$gd\n\n$src'
          : src;

  final effectiveWorldbook = bg.isNotEmpty ? bg : worldbookBlock.trim();

  var rendered = effectiveTemplate
      .replaceAll('{{worldbook}}', effectiveWorldbook)
      .replaceAll('{{glossary}}', effectiveGlossary)
      .replaceAll('{{guidance}}', gd)
      .replaceAll('{{context}}', ctx)
      .replaceAll('{{preferences}}', preferencesBlock.trim())
      .replaceAll('{{style}}', combinedStyle)
      .replaceAll('{{tasks}}', renderedTaskBlock)
      .replaceAll('{{source}}', effectiveSource);

  // Safeguard: never silently drop inline format marker instructions if a
  // custom template omitted both `{{tasks}}` and `{{style}}`.
  if (tag.isNotEmpty && !hasTasksPlaceholder && !hasStylePlaceholder) {
    rendered = '$rendered\n$tag';
  }

  final cleanedLines = <String>[
    for (final line in rendered.replaceAll('\r\n', '\n').split('\n'))
      line.trim().isEmpty ? '' : line.trimRight(),
  ];
  return cleanedLines
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
