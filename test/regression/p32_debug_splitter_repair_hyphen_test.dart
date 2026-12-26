import 'dart:convert';
import 'dart:io';

import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/glossary_repository.dart';
import 'package:anchor_reader/data/repositories/note_repository.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/data/services/translation/llama_translation_engine.dart';
import 'package:anchor_reader/data/services/translation/model_manager.dart';
import 'package:anchor_reader/data/services/translation/translation_service.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/glossary/term_matcher.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/typography/hyphenator.dart';
import 'package:anchor_reader/domain/reader/epub/paragraph_repair.dart';
import 'package:anchor_reader/domain/reader/typography/visible_hyphenation.dart';
import 'package:anchor_reader/domain/translation/model_runtime_config.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
import 'package:anchor_reader/domain/translation/translation_debug_log.dart';
import 'package:anchor_reader/domain/translation/translation_options_config.dart';
import 'package:anchor_reader/domain/translation/translation_postprocessor.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FakeModelManager extends ModelManager {
  _FakeModelManager(super.db, this._file);

  final File _file;

  @override
  Future<File?> resolveModelFile() async => _file;

  @override
  Future<File> expectedModelFile() async => _file;
}

class _FakeEngine extends LlamaTranslationEngine {
  _FakeEngine(this.handler);

  final Future<String> Function(String user, double temp) handler;
  bool loaded = true;

  @override
  bool get isLoaded => loaded;

  @override
  Future<void> load(
    File file, {
    ModelRuntimeConfig config = ModelRuntimeConfig.defaults,
    void Function(double? fraction)? onProgress,
  }) async {
    loaded = true;
  }

  @override
  Future<String> translate({required String user, double temp = 0.0}) =>
      handler(user, temp);

  @override
  void cancelGeneration() {}

  @override
  Future<void> dispose() async {
    loaded = false;
  }
}

GlossaryTerm _term(
  String id,
  String source,
  String target, {
  GlossaryTermMode mode = GlossaryTermMode.fixed,
}) {
  final now = DateTime(2026, 12, 23);
  return GlossaryTerm(
    id: id,
    bookId: 'b1',
    collectionId: null,
    source: source,
    target: target,
    typeKey: 'character',
    typeLabel: '角色',
    note: '',
    priority: 10,
    active: true,
    caseSensitive: false,
    attributes: const <String, String>{},
    mode: mode,
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('P3.2 #19 TranslationDebugLog & TranslationService recording', () {
    test('ring buffer caps at 50, evicts oldest, filters by block, exports JSON', () {
      final log = TranslationDebugLog(maxRecords: 50);
      addTearDown(log.dispose);

      for (var i = 1; i <= 60; i++) {
        log.add(
          TranslationDebugRecord(
            id: log.allocateId(),
            timestamp: DateTime(2026, 12, 23, 12, 0, i),
            bookId: 'book-1',
            blockKey: i.isEven ? 'canvas:0:2' : 'canvas:0:1',
            sentenceIndex: 0,
            sentenceTotal: 1,
            sourceText: 'Source $i',
            taggedSourceText: 'Source $i',
            promptUser: 'Prompt $i',
            matchedFixedTerms: const ['Hero -> 英雄'],
            matchedGuidanceTerms: const [],
            contextEntries: const [],
            styleId: 'literary',
            temperature: 0.0,
            topP: 0.6,
            topK: 20,
            penalty: 1.05,
            maxTokens: 1024,
            contextSize: 2048,
            elapsedMs: 120,
            rawOutput: 'Out $i',
            finalOutput: 'Out $i',
          ),
        );
      }

      expect(log.length, 50);
      expect(log.records.first.id, 60);
      expect(log.records.last.id, 11);
      expect(log.hasRecordsForBlock('canvas:0:2'), isTrue);
      expect(log.hasRecordsForBlock('canvas:0:99'), isFalse);
      expect(log.recordsForBlock('canvas:0:2').length, 25);

      final decoded = jsonDecode(log.exportAllJson(blockKey: 'canvas:0:2')) as List;
      expect(decoded.length, 25);
      expect((decoded.first as Map)['id'], 60);
      expect((decoded.first as Map)['topK'], 20);

      log.clear();
      expect(log.isEmpty, isTrue);
    });

    test('TranslationService captures normal & foreign-script retry calls into debugLog', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final tmp = Directory.systemTemp.createTempSync('anchor_p32_dbg_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final modelFile = File('${tmp.path}/Hy-MT3-1.8B-Q8_0.gguf')
        ..writeAsBytesSync([1]);
      await db.insertBook(
        BooksCompanion.insert(
          id: 'book-dbg',
          title: 'Debug Book',
          filePath: '/tmp/dbg.epub',
          fileSha256: 'sha-dbg',
          fileSize: 10,
          addedAt: DateTime(2026, 12, 23),
        ),
      );

      final notes = NoteRepository(db);
      final glossary = GlossaryRepository(db, notes);
      await glossary.upsert(
        bookId: 'book-dbg',
        draft: const GlossaryTermDraft(
          source: 'Alder',
          target: '奥尔德',
          typeKey: 'character',
          typeLabel: '角色',
          scope: GlossaryScope.book,
        ),
      );
      var calls = 0;
      final engine = _FakeEngine((user, temp) async {
        calls++;
        if (calls == 1) return '奥尔德 こんにちは';
        return '奥尔德走了过去。';
      });
      final service = TranslationService(
        modelManager: _FakeModelManager(db, modelFile),
        glossary: glossary,
        translations: TranslationRepository(db),
        engine: engine,
        initialOptionsConfig: TranslationOptionsConfig.defaults.copyWith(
          sentenceSplitEnabled: false,
        ),
      );
      addTearDown(service.debugLog.dispose);

      final results = await service.translateBlocks(
        bookId: 'book-dbg',
        blocks: const ['Alder walked past the gate.'],
        cfiStart: 'canvas:0:0',
        manual: true,
      );
      expect(results.single.targetText, '奥尔德走了过去。');
      expect(service.debugLog.length, 1);
      final rec = service.debugLog.records.single;
      expect(rec.blockKey, 'canvas:0:0');
      expect(rec.foreignScriptRetried, isTrue);
      expect(rec.retryPromptUser, isNotNull);
      expect(rec.matchedFixedTerms, ['Alder -> 奥尔德']);
      expect(rec.finalOutput, '奥尔德走了过去。');
      expect(rec.promptUser, contains('奥尔德'));
    });
  });

  group('P3.2 / P3.6-A SentenceSplitter unified DP & Postprocessor', () {
    test('#1 unified DP balanced grouping splits 5x60-char sentences into 2+3/3+2 and merges short paragraphs toward target', () {
      // 5 x ~60 chars (~304 total) -> splits cleanly as 2+3 or 3+2 near target 180.
      const s1 = 'The cold morning wind swept rapidly down the rocky hillside.';
      const s2 = 'Dry pine needles drifted quietly across the winding pathway.';
      const s3 = 'Dark heavy clouds gathered far above the distant mountain ridge.';
      const s4 = 'Small birds hurried silently back into the shelter of trees.';
      const s5 = 'Quiet shadows lengthened slowly near the wooden garden door.';
      const paragraph = '$s1 $s2 $s3 $s4 $s5';

      final slices = SentenceSplitter.split(
        paragraph,
        mergeMode: SentenceMergeMode.balanced,
      );
      expect(slices.length, 2);
      final lens = slices.map((s) => s.text.length).toList();
      expect(lens.every((l) => l >= 110 && l <= 200), isTrue, reason: 'Actual lengths: $lens');
      for (final s in slices) {
        expect(paragraph.substring(s.start, s.end), s.text);
      }

      // Shorter 209-char paragraph merges into 1 chunk (closer to target 180 than 83+125).
      const shortPara =
          'The cold morning wind swept down the hill. '
          'Dry pine needles drifted across the path. '
          'Dark clouds gathered far above the ridge. '
          'Birds hurried silently back to the trees. '
          'Quiet shadows lengthened near the doorway.';
      final shortSlices = SentenceSplitter.split(
        shortPara,
        mergeMode: SentenceMergeMode.balanced,
      );
      expect(shortSlices.length, 1);
    });

    test('#16 Chinese-ambiguous pronouns (it/they/them) merge upward; unambiguous he/she do not trigger penalty', () {
      // Exact ~255-char (80 + 80 + 92) apples-to-apples comparison:
      // - Cutting before s3 pays +12000 for leading `They` or +4500 for interior `it`,
      //   so unified DP shifts the cut earlier to [s1] | [s2 + s3] (174 chars, near target 180)
      //   keeping the ambiguous-pronoun sentence attached to s2!
      // - For unambiguous `She` (+0 penalty), DP keeps [s1 + s2] | [She...] (161 + 92).
      const s12 =
          'Rain fell steadily across the wide stone courtyard while the lanterns burned dim. '
          'Cold shadows stretched along the damp garden wall beside the narrow wooden gate. ';

      final ambSlices = SentenceSplitter.split(
        '${s12}They waited silently behind the heavy oak door for a signal coming from the upper balcony.',
        mergeMode: SentenceMergeMode.balanced,
      );
      expect(ambSlices.length, 2);
      expect(ambSlices[1].text, contains('Cold shadows'));
      expect(ambSlices[1].text, contains('They waited'));
      expect(ambSlices[1].text.startsWith('They '), isFalse);

      final interiorSlices = SentenceSplitter.split(
        '${s12}Without warning, the fierce wind shook it wildly against the rusted iron gate latch again.',
        mergeMode: SentenceMergeMode.balanced,
      );
      expect(interiorSlices.length, 2);
      expect(interiorSlices[1].text, contains('Cold shadows'));
      expect(interiorSlices[1].text, contains('shook it'));

      final genderedSlices = SentenceSplitter.split(
        '${s12}She waited silently behind the heavy oak door for a signal coming from the upper balcony.',
        mergeMode: SentenceMergeMode.balanced,
      );
      expect(genderedSlices.length, 2);
      expect(genderedSlices[1].text.startsWith('She '), isTrue);
    });

    test('#4 deduplicated safe fixed-term cap (default 6) allows merging short blocks and splits on 7+ distinct terms', () {
      // Repeated occurrences of the SAME term.id count as 1, so short chunks merge to 1.
      const pRepeated =
          'Alder stopped by the gate. Alder checked the lock. '
          'Alder waited quietly. Sunlight warmed the stone wall.';
      final repeatedTerms = [
        _term('1', 'Alder', '奥尔德', mode: GlossaryTermMode.fixed),
        _term('2', 'wall', '石墙', mode: GlossaryTermMode.guidance),
      ];
      final repeatedSlices = SentenceSplitter.split(
        pRepeated,
        mergeMode: SentenceMergeMode.balanced,
        fixedTermOccurrences: fixedTermOccurrencesForText(pRepeated, repeatedTerms),
      );
      expect(repeatedSlices.length, 1);

      // 8 distinct fixed terms (with 1-2 per sentence) must split so every chunk has <= 6 distinct fixed terms.
      const pEight =
          'Alder met Bram. '
          'Cora greeted Dain. '
          'Elin called Finn. '
          'Gwen saw Hale.';
      final eightTerms = [
        _term('1', 'Alder', '奥尔德'),
        _term('2', 'Bram', '布拉姆'),
        _term('3', 'Cora', '科拉'),
        _term('4', 'Dain', '戴恩'),
        _term('5', 'Elin', '艾琳'),
        _term('6', 'Finn', '芬恩'),
        _term('7', 'Gwen', '格温'),
        _term('8', 'Hale', '黑尔'),
      ];
      final occs = fixedTermOccurrencesForText(pEight, eightTerms);
      final eightSlices = SentenceSplitter.split(
        pEight,
        mergeMode: SentenceMergeMode.balanced,
        fixedTermOccurrences: occs,
        maxTermsPerChunk: SentenceSplitter.defaultSafeTermsPerChunk,
      );
      expect(eightSlices.length, 2);
      for (final slice in eightSlices) {
        final distinct = <String>{
          for (final o in occs)
            if (o.end > slice.start && o.start < slice.end) o.termId,
        };
        expect(distinct.length, lessThanOrEqualTo(6));
      }

      // Guidance-only terms never force a split.
      final guidanceOnly = [
        for (var k = 0; k < 8; k++)
          _term('g$k', eightTerms[k].source, eightTerms[k].target, mode: GlossaryTermMode.guidance),
      ];
      final guidanceSlices = SentenceSplitter.split(
        pEight,
        mergeMode: SentenceMergeMode.balanced,
        fixedTermOccurrences: fixedTermOccurrencesForText(pEight, guidanceOnly),
      );
      expect(guidanceSlices.length, 1);
    });

    test('#15 #5 protects ellipsis/comma dialogue attribution even inside unclosed/long quotes', () {
      const sample1 = '“Who was watching us…,” she began to ask softly before stopping.';
      expect(
        SentenceSplitter.split(sample1, mergeMode: SentenceMergeMode.fine).length,
        1,
      );

      const sample2 = '“Who...,she began to ask…” he whispered under his breath.';
      expect(
        SentenceSplitter.split(sample2, mergeMode: SentenceMergeMode.fine).length,
        1,
      );

      // Unclosed quote spanning paragraph with ellipsis continuation
      const sample3 = '“We waited by the river… and nobody came before nightfall.';
      expect(
        SentenceSplitter.split(sample3, mergeMode: SentenceMergeMode.fine).length,
        1,
      );
    });

    test('#5 continuation quote postprocessor handles ASCII & curly middleInside cleanly', () {
      final post = TranslationPostprocessor();

      final asciiMid = post.apply(
        translated: '"我们必须尽快离开这里。"',
        matchedTerms: const [],
        variantsByTerm: const {},
        quotePosition: QuoteContinuationPosition.middleInside,
      );
      expect(asciiMid.text, '我们必须尽快离开这里。');

      final curlyMid = post.apply(
        translated: '“我们必须尽快离开这里。”',
        matchedTerms: const [],
        variantsByTerm: const {},
        quotePosition: QuoteContinuationPosition.middleInside,
      );
      expect(curlyMid.text, '我们必须尽快离开这里。');

      final opensBalancedInner = post.apply(
        translated: '“等等，”她说道，“我马上就来。”',
        matchedTerms: const [],
        variantsByTerm: const {},
        quotePosition: QuoteContinuationPosition.opensUnclosed,
      );
      // Last quote closes an inner balanced pair; ensure we don't corrupt
      // unmatched quotes unexpectedly.
      expect(opensBalancedInner.text, startsWith('“'));
    });
  });

  group('P3.2 #18 ParagraphRepair relaxation', () {
    test('merges semicolon tail & dangling function word with uppercase continuation', () {
      final blocks = const [
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'The scouts waited near the hill;',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'Alder signaled them forward.',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'He stepped quietly onto the path toward the',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'Northern Gate before dusk.',
        ),
      ];
      final res = EpubParagraphRepairPass.repairChapterBlocks(blocks);
      expect(res.mergedCount, 2);
      expect(res.blocks.length, 2);
      expect(res.blocks[0].text, contains('; Alder'));
      expect(res.blocks[1].text, contains('the Northern Gate'));
    });

    test('does not merge normal terminal sentences or colon endings or all-caps rosters', () {
      final blocks = const [
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'The storm passed before morning.',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'Everyone stepped outside.',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'She whispered one rule:',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'Never cross the bridge alone.',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'NORTHERN GUARD',
        ),
        EpubBlock(
          type: EpubBlockType.paragraph,
          text: 'John — captain of the watch.',
        ),
      ];
      final res = EpubParagraphRepairPass.repairChapterBlocks(blocks);
      expect(res.mergedCount, 0);
      expect(res.blocks.length, blocks.length);
    });
  });

  group('P3.2 #25 Visible hyphenation width alignment & orphan-hyphen guardrail', () {
    test('never inserts orphan leading hyphen under tight width and non-1.0 textScaler', () {
      const style = TextStyle(fontSize: 18, height: 1.4);
      const orig = 'She examined the extraordinary architecture carefully.';
      const candidate =
          'She examined the ex${softHyphen}tra${softHyphen}or${softHyphen}di${softHyphen}nary '
          'ar${softHyphen}chi${softHyphen}tec${softHyphen}ture carefully.';

      for (final width in [110.0, 125.0, 140.0, 155.0, 170.0, 185.0, 200.0]) {
        for (final scale in [1.0, 1.15, 1.3]) {
          final scaler = TextScaler.linear(scale);
          final display = materializeVisibleHyphens(
            origText: orig,
            candidateText: candidate,
            style: style,
            maxWidth: width,
            textScaler: scaler,
          );
          final p = TextPainter(
            text: TextSpan(text: display, style: style),
            textDirection: TextDirection.ltr,
            textScaler: scaler,
          )..layout(maxWidth: width);
          try {
            final metrics = p.computeLineMetrics();
            var y = 0.0;
            for (var i = 0; i < metrics.length; i++) {
              final pos = p.getPositionForOffset(
                Offset(0, y + metrics[i].height / 2),
              );
              final r = p.getLineBoundary(pos);
              final line = display.substring(r.start, r.end);
              expect(
                line.trimLeft().startsWith('-'),
                isFalse,
                reason:
                    'Orphan leading hyphen at width=$width scale=$scale line="$line" full="$display"',
              );
              y += metrics[i].height;
            }
          } finally {
            p.dispose();
          }
          expect(display.contains(softHyphen), isFalse);
          expect(
            display.replaceAll(syntheticHyphenMarker, ''),
            orig,
          );
        }
      }
    });
  });
}
