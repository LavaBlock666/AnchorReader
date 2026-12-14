/// Supported template placeholders exposed to users and validated in UI/domain.
const List<String> promptTemplatePlaceholders = <String>[
  '{{worldbook}}',
  '{{glossary}}',
  '{{context}}',
  '{{style}}',
  '{{source}}',
];

const String defaultPromptTemplate = '''{{worldbook}}

{{glossary}}

{{context}}

将以下文本翻译为中文，注意只需要输出翻译后的结果，不要额外解释：{{style}}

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
  required String contextBlock,
  required String styleInstruction,
  required String sourceText,
  String tagClause = '',
}) {
  final effectiveTemplate =
      template.trim().isEmpty ? defaultPromptTemplate : template;
  final isDefault = template.trim().isEmpty;

  final normalizedStyle = styleInstruction.trim();
  final combinedStyle = isDefault
      ? (normalizedStyle.isEmpty ? '' : ' $normalizedStyle')
      : [
          if (tagClause.trim().isNotEmpty) tagClause.trim(),
          if (normalizedStyle.isNotEmpty) normalizedStyle,
        ].join(' ');

  var rendered = effectiveTemplate;
  if (isDefault && tagClause.isNotEmpty) {
    rendered = rendered.replaceFirst(
      '将以下文本翻译为中文，注意只需要输出翻译后的结果',
      '将以下文本翻译为中文，$tagClause注意只需要输出翻译后的结果',
    );
  }

  rendered = rendered
      .replaceAll('{{worldbook}}', worldbookBlock.trim())
      .replaceAll('{{glossary}}', glossaryBlock.trim())
      .replaceAll('{{context}}', contextBlock.trim())
      .replaceAll('{{style}}', combinedStyle)
      .replaceAll('{{source}}', sourceText.trim());

  final cleanedLines = <String>[
    for (final line in rendered.replaceAll('\r\n', '\n').split('\n'))
      line.trim().isEmpty ? '' : line.trimRight(),
  ];
  return cleanedLines
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
}
