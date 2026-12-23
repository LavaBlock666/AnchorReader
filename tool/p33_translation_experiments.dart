import 'dart:io';

import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/translation/prompt_builder.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:llamadart/llamadart.dart';

GlossaryTerm _term(
  String id,
  String source,
  String target, {
  GlossaryTermMode mode = GlossaryTermMode.fixed,
  String typeKey = 'character',
  String typeLabel = '角色',
  String note = '',
  Map<String, String> attrs = const <String, String>{},
}) {
  final now = DateTime(2026, 12, 23);
  return GlossaryTerm(
    id: id,
    bookId: 'p33',
    collectionId: null,
    source: source,
    target: target,
    typeKey: typeKey,
    typeLabel: typeLabel,
    mode: mode,
    note: note,
    priority: 10,
    active: true,
    caseSensitive: false,
    attributes: attrs,
    createdAt: now,
    updatedAt: now,
  );
}

Future<({String out, int ms, int? promptTokens, int? cachedTokens, int? outTokens})>
    _infer(
  LlamaEngine engine,
  String prompt, {
  double temp = 0.0,
  int maxTokens = 256,
}) async {
  final sw = Stopwatch()..start();
  final completion = await engine
      .create(
        <LlamaChatMessage>[
          LlamaChatMessage.fromText(role: LlamaChatRole.user, text: prompt),
        ],
        params: GenerationParams(
          temp: temp,
          topP: 0.6,
          topK: 20,
          penalty: 1.05,
          maxTokens: maxTokens,
          stopSequences: const <String>['<｜hy_place▁holder▁no▁2｜>'],
        ),
      )
      .collect();
  sw.stop();
  final usage = completion.usage;
  return (
    out: completion.text.trim().replaceAll('\n', ' '),
    ms: sw.elapsedMilliseconds,
    promptTokens: usage?.promptTokens,
    cachedTokens: usage?.cachedPromptTokens,
    outTokens: usage?.completionTokens,
  );
}

Future<void> main() async {
  const modelPath = 'models/Hy-MT3-1.8B-Q8_0.gguf';
  final file = File(modelPath);
  if (!file.existsSync()) {
    stderr.writeln('Model not found: ${file.absolute.path}');
    exitCode = 2;
    return;
  }

  final builder = PromptBuilder();
  final matcher = TermMatcher();

  LlamaEngine? engine;
  Future<void> loadWithCtx(int ctx) async {
    await engine?.dispose();
    engine = await LlamaEngine.load(
      LlamaModel(ModelSource.path(file.absolute.path)),
      params: ModelParams(
        contextSize: ctx,
        device: ComputeDevice.cpu,
        numberOfThreads: 4,
        numberOfThreadsBatch: 5,
        batchSize: 256,
        microBatchSize: 128,
        useMmap: true,
        flashAttention: FlashAttention.enabled,
        cacheTypeK: KvCacheType.q8_0,
        cacheTypeV: KvCacheType.q8_0,
      ),
    );
  }

  try {
    await loadWithCtx(2048);

    // === EXP 1 (#2/#12/#17): sourceOnly vs sourceAndTarget (accurate & poisoned) ===
    stdout.writeln('\n=== EXP1: Context Strategy (ctx=2048) ===');
    final exp1Terms = <GlossaryTerm>[
      _term('1', 'Cedar', '雪松'),
      _term('2', 'RiverClan', '河族', typeKey: 'organization', typeLabel: '组织'),
    ];
    const p1Src = 'Cedar crossed the frozen creek at dawn while the mist drifted low over the reeds.';
    const p1GoodTgt = '黎明时分，雪松穿过结冰的小溪，薄雾在芦苇丛上低低飘荡。';
    const p1BadTgt = '黎明时分，雪松跨过燃烧的沙漠，热浪在沙丘上翻滚。';
    const p2Src = 'He paused beneath the willow to listen for the RiverClan patrol across the icy water.';

    for (final mode in [
      ('off', const <ContextSentenceEntry>[]),
      ('sourceOnly', const [ContextSentenceEntry(source: p1Src)]),
      (
        'sourceAndTarget_good',
        const [ContextSentenceEntry(source: p1Src, target: p1GoodTgt)],
      ),
      (
        'sourceAndTarget_poisoned',
        const [ContextSentenceEntry(source: p1Src, target: p1BadTgt)],
      ),
    ]) {
      final res = builder.build(
        sourceText: p2Src,
        matches: matcher.match(p2Src, exp1Terms),
        style: TranslationStyle.literary,
        contextEntries: mode.$2,
        contextSize: 2048,
      );
      final r = await _infer(engine!, res.user);
      stdout.writeln(
        'EXP1_${mode.$1}: ms=${r.ms} in=${r.promptTokens} cache=${r.cachedTokens} out=${r.outTokens} text="${r.out}"',
      );
    }

    // === EXP 2 (#3/#11/#13): Custom prefs & non-human attributes on pronouns ===
    stdout.writeln('\n=== EXP2: Pronoun & Non-human Attributes ===');
    const exp2Src =
        'Linden glanced at the two rivals and wondered whether each would trust the other. '
        'She warned them that if they broke the oath, no one would shelter them.';
    final exp2BaseTerms = <GlossaryTerm>[
      _term('l1', 'Linden', '林登', attrs: const {}),
    ];
    final exp2GenderCat = <GlossaryTerm>[
      _term('l2', 'Linden', '林登', attrs: const {'gender': '母猫'}),
    ];
    final exp2SpeciesGender = <GlossaryTerm>[
      _term(
        'l3',
        'Linden',
        '林登',
        attrs: const {'species': '猫', 'gender': '雌性'},
      ),
    ];
    for (final caseItem in [
      ('noAttr_noPref', exp2BaseTerms, const <String>[]),
      ('genderCat_noPref', exp2GenderCat, const <String>[]),
      ('speciesGender_noPref', exp2SpeciesGender, const <String>[]),
      (
        'genderCat_withPref',
        exp2GenderCat,
        const ['人物对话自然流畅，避免书面语翻译腔，代词保持准确一致。'],
      ),
      (
        'noAttr_withCatRule',
        exp2BaseTerms,
        const ['本文主角均为猫，请避免使用“人/别人/对方”等人类专称。'],
      ),
    ]) {
      final res = builder.build(
        sourceText: exp2Src,
        matches: matcher.match(exp2Src, caseItem.$2),
        style: TranslationStyle.literary,
        injectTermAttributes: true,
        preferences: caseItem.$3,
        contextSize: 2048,
      );
      final r = await _infer(engine!, res.user);
      final renCount = '人'.allMatches(r.out).length;
      stdout.writeln(
        'EXP2_${caseItem.$1}: ms=${r.ms} renCount=$renCount text="${r.out}"',
      );
    }

    // === EXP 3 (#20/#26): Polysemous moon & Clan ===
    stdout.writeln('\n=== EXP3: Polysemy (moon & Clan) ===');
    const moonTimeSrc = 'Three moons had passed since the winter frost first settled on the hills.';
    const moonSkySrc = 'The bright silver moon hung peacefully above the silent pine forest.';
    const clanGroupSrc = 'Every cat in the Clan gathered nervously near the center rock.';
    const clanOrgSrc = 'The rival Clan had crossed the stream without permission before sunrise.';

    final moonFixed = [_term('m1', 'moon', '个月', typeKey: 'term', typeLabel: '术语')];
    final moonGuidance = [
      _term(
        'm2',
        'moon',
        '表示时间周期时译作“个月/月”，指天上月体时译作“月亮”',
        mode: GlossaryTermMode.guidance,
        typeKey: 'term',
        typeLabel: '术语',
      ),
    ];
    final clanFixed = [_term('c1', 'Clan', '部族', typeKey: 'organization', typeLabel: '组织')];
    final clanGuidance = [
      _term(
        'c2',
        'Clan',
        '指全体成员群体时可译“全族/族猫”，指政体组织时译“族群/部族”',
        mode: GlossaryTermMode.guidance,
        typeKey: 'organization',
        typeLabel: '组织',
      ),
    ];

    for (final item in [
      ('moon_time_none', moonTimeSrc, const <GlossaryTerm>[]),
      ('moon_time_fixed', moonTimeSrc, moonFixed),
      ('moon_time_guidance', moonTimeSrc, moonGuidance),
      ('moon_sky_none', moonSkySrc, const <GlossaryTerm>[]),
      ('moon_sky_fixed', moonSkySrc, moonFixed),
      ('moon_sky_guidance', moonSkySrc, moonGuidance),
      ('clan_group_none', clanGroupSrc, const <GlossaryTerm>[]),
      ('clan_group_fixed', clanGroupSrc, clanFixed),
      ('clan_group_guidance', clanGroupSrc, clanGuidance),
      ('clan_org_none', clanOrgSrc, const <GlossaryTerm>[]),
      ('clan_org_fixed', clanOrgSrc, clanFixed),
      ('clan_org_guidance', clanOrgSrc, clanGuidance),
    ]) {
      final res = builder.build(
        sourceText: item.$2,
        matches: matcher.match(item.$2, item.$3),
        style: TranslationStyle.literary,
        contextSize: 2048,
      );
      final r = await _infer(engine!, res.user);
      stdout.writeln('EXP3_${item.$1}: ms=${r.ms} text="${r.out}"');
    }

    // === EXP 4 (#21): Inline italic verb trailing particle duplication ===
    stdout.writeln('\n=== EXP4: Inline <i> verb trailing particle duplication ===');
    const exp4Sents = [
      'I <i>failed</i> to keep my promise yesterday.',
      'She <i>knew</i> the ice would crack beneath them.',
      'He <i>ran</i> across the meadow before the storm hit.',
      'You <i>lied</i> about the secret trail.',
      'They <i>never</i> listened to the warning.',
    ];
    final dupRe = RegExp(r'<i>[^<]*?([了着过])</i>\1');
    for (final temp in [0.0, 0.3, 0.7]) {
      var dupCount = 0;
      for (final src in exp4Sents) {
        final res = builder.build(
          sourceText: src,
          matches: const <TermMatch>[],
          style: TranslationStyle.literary,
          hasItalicTags: true,
          contextSize: 2048,
        );
        final r = await _infer(engine!, res.user, temp: temp);
        final isDup = dupRe.hasMatch(r.out);
        if (isDup) dupCount++;
        stdout.writeln('EXP4_t${temp}_${isDup ? "DUP" : "OK"}: "${r.out}"');
      }
      stdout.writeln('EXP4_SUMMARY temp=$temp dupCount=$dupCount/${exp4Sents.length}');
    }

    // === EXP 1b (#17): ctx=4096 long 4-paragraph context latency ===
    stdout.writeln('\n=== EXP1b: ctx=4096 vs 2048 long context latency ===');
    const longCtx = [
      ContextSentenceEntry(
        source:
            'Earlier in the hollow, Moss and Reed argued about whether to leave the camp before snowfall.',
      ),
      ContextSentenceEntry(
        source:
            'Moss insisted the herbs near the ravine would spoil, while Reed feared an ambush by the northern patrol.',
      ),
      ContextSentenceEntry(
        source:
            'After a tense silence, the elder nodded toward the narrow tunnel and told them to scout quietly.',
      ),
    ];
    const farRefSrc = 'She returned alone at dusk, shivering as she remembered what he had warned.';
    final longPrompt2k = builder.build(
      sourceText: farRefSrc,
      matches: const [],
      contextEntries: longCtx,
      contextSize: 2048,
    );
    final r2k = await _infer(engine!, longPrompt2k.user);
    stdout.writeln(
      'EXP1B_ctx2048: ms=${r2k.ms} in=${r2k.promptTokens} out=${r2k.outTokens} trimmed=${longPrompt2k.report.trimmedSections} text="${r2k.out}"',
    );

    await loadWithCtx(4096);
    final longPrompt4k = builder.build(
      sourceText: farRefSrc,
      matches: const [],
      contextEntries: longCtx,
      contextSize: 4096,
    );
    final r4k = await _infer(engine!, longPrompt4k.user);
    stdout.writeln(
      'EXP1B_ctx4096: ms=${r4k.ms} in=${r4k.promptTokens} out=${r4k.outTokens} trimmed=${longPrompt4k.report.trimmedSections} text="${r4k.out}"',
    );
  } finally {
    await engine?.dispose();
  }
}
