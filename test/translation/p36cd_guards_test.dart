import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/translation/inline_format_tags.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/prompt_template.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:flutter_test/flutter_test.dart';

GlossaryTerm _glossary(String id, String source, String target) {
  final now = DateTime(2026, 12, 26);
  return GlossaryTerm(
    id: id,
    bookId: 'b1',
    collectionId: null,
    source: source,
    target: target,
    typeKey: 'term',
    typeLabel: '专名',
    note: '',
    priority: 10,
    active: true,
    caseSensitive: false,
    attributes: const {},
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('P3.6-C Stage 2 inline tag & quote guards', () {
    test('#18 skips intra-word italic markers inside matched glossary term while preserving whole-term italic', () {
      final term = _glossary('t1', 'Brightcrest', '明峰');
      const partialText = 'The Brightcrest stood tall.';
      final matches = TermMatcher().match(partialText, [term]);

      final partial = injectInlineFormatTags(
        text: partialText,
        inlines: const [
          EpubInline(text: 'The Bright'),
          EpubInline(text: 'crest', italic: true),
          EpubInline(text: ' stood tall.'),
        ],
        matchedTerms: matches,
      );
      expect(partial.taggedText, 'The Brightcrest stood tall.');
      expect(partial.hasItalicTags, isFalse);

      final whole = injectInlineFormatTags(
        text: partialText,
        inlines: const [
          EpubInline(text: 'The '),
          EpubInline(text: 'Brightcrest', italic: true),
          EpubInline(text: ' stood tall.'),
        ],
        matchedTerms: matches,
      );
      expect(whole.taggedText, 'The 「Brightcrest」 stood tall.');
      expect(whole.hasItalicTags, isTrue);

      // Playground shorthand helper parity.
      expect(
        stripIntraWordWireMarkersForMatchedTerms(
          'The Bright「crest」 stood tall.',
          [term],
        ),
        'The Brightcrest stood tall.',
      );
      expect(
        stripIntraWordWireMarkersForMatchedTerms(
          'The 「Brightcrest」 stood tall.',
          [term],
        ),
        'The 「Brightcrest」 stood tall.',
      );
    });

    test('#8 recovers outer dialogue quotes from balanced 2-level nested corner brackets', () {
      final recovered = validateAndNormalizeInlineTags(
        translated: '「别再这样了」。她皱了眉。「可我已经「搞砸」过那件事了！」',
        expectItalic: true,
        expectBold: false,
        sourceText: '“Not again.” She frowned. “But I already failed!”',
      );
      expect(recovered.valid, isTrue);
      expect(
        recovered.text,
        '<i>别再这样了</i>。她皱了眉。“可我已经<i>搞砸</i>过那件事了！”',
      );

      // Depth > 2 still fails strict check and strips safely.
      final tooDeep = validateAndNormalizeInlineTags(
        translated: '「外「中「内」」」',
        expectItalic: true,
        expectBold: false,
        sourceText: '“Test.”',
      );
      expect(tooDeep.valid, isFalse);
      expect(tooDeep.text, '外中内');
    });

    test('#21 collapses trailing duplicated aspect particle after closing inline tag', () {
      final post = TranslationPostprocessor();
      final res = post.apply(
        translated: '但他<i>失败了</i>了，她<i>走着</i>着。',
        matchedTerms: const [],
        variantsByTerm: const {},
        expectItalicTags: true,
      );
      expect(res.text, '但他<i>失败了</i>，她<i>走着</i>。');
    });

    test('#6 / #16 restores dropped dialogue quotes for whole-sentence and leading-dialogue+narration only', () {
      final post = TranslationPostprocessor();
      final restored = post.apply(
        translated: '尽快',
        matchedTerms: const [],
        variantsByTerm: const {},
        sourceText: '“As soon as possible.”',
      );
      expect(restored.text, '“尽快。”');

      // Leading complete quoted sentence followed by uppercase unquoted narration.
      final leadingDialogue = post.apply(
        translated: '但你不能一直装下去。她转身离开。',
        matchedTerms: const [],
        variantsByTerm: const {},
        sourceText: '“But you cannot pretend.” She turned away.',
      );
      expect(leadingDialogue.text, '“但你不能一直装下去。”她转身离开。');

      // Attribution after comma (`“Hi,” he said.`) must NOT be wrapped.
      final attribution = post.apply(
        translated: '嗨，他说道。',
        matchedTerms: const [],
        variantsByTerm: const {},
        sourceText: '“Hi,” he said.',
      );
      expect(attribution.text, '嗨，他说道。');

      // Narration-first or already-quoted text must remain untouched.
      final alreadyQuoted = post.apply(
        translated: '“嗨。”他转身离开。',
        matchedTerms: const [],
        variantsByTerm: const {},
        sourceText: '“Hi.” He turned away.',
      );
      expect(alreadyQuoted.text, '“嗨。”他转身离开。');
    });
  });

  group('defaultPromptTemplate equivalence & TranslationOptionsConfig v2', () {
    test('filled defaultPromptTemplate matches built-in empty path character-for-character', () {
      const argsBg = '【背景信息】\n通用背景说明。';
      const argsCtx = '前文参考：\nEarlier sentence.';
      const argsGl = '参考下面的翻译：\nBrightcrest 翻译成 明峰';
      final argsGd = '${PromptBuilder.guidanceHeader}\nwatch：作名词译“怀表”，作动词译“注视”';
      const argsTag = '原文中的「」为格式分隔符，请保留等量符号。';
      const argsSrc = 'Look at 「Brightcrest」.';

      final emptyOut = renderPromptTemplate(
        template: '',
        worldbookBlock: '背景设定：\n通用背景说明。',
        backgroundBlock: argsBg,
        contextBlock: argsCtx,
        glossaryBlock: argsGl,
        guidanceBlock: argsGd,
        taskItems: const ['保持语气自然'],
        styleInstruction: '',
        tagClause: argsTag,
        sourceText: argsSrc,
      );
      final filledOut = renderPromptTemplate(
        template: defaultPromptTemplate,
        worldbookBlock: '背景设定：\n通用背景说明。',
        backgroundBlock: argsBg,
        contextBlock: argsCtx,
        glossaryBlock: argsGl,
        guidanceBlock: argsGd,
        taskItems: const ['保持语气自然'],
        styleInstruction: '',
        tagClause: argsTag,
        sourceText: argsSrc,
      );
      expect(filledOut, emptyOut);
    });

    test('appends tagClause safeguard when custom template omits both {{tasks}} and {{style}}', () {
      const tag = '原文中的「」为格式分隔符，请保留等量符号。';
      final out = renderPromptTemplate(
        template: '翻译成中文：\n{{source}}',
        worldbookBlock: '',
        glossaryBlock: '',
        contextBlock: '',
        styleInstruction: '',
        tagClause: tag,
        sourceText: '「Stop」 right there.',
      );
      expect(out, contains(tag));
    });

    test('migrates legacy v1 injectTermAttributes=true to false while keeping v2 explicit values', () {
      final legacy = TranslationOptionsConfig.parse(
        '{"injectTermAttributes": true, "injectTermNotes": true}',
      );
      expect(legacy.injectTermAttributes, isFalse);
      expect(legacy.injectTermNotes, isFalse);

      final v2 = const TranslationOptionsConfig(
        injectTermAttributes: true,
        injectTermNotes: true,
      );
      final reparsed = TranslationOptionsConfig.parse(v2.encode());
      expect(reparsed.injectTermAttributes, isTrue);
      expect(reparsed.injectTermNotes, isTrue);
    });
  });
}
