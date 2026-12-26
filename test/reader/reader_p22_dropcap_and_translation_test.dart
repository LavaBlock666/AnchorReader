import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:anchor_reader/app/palette.dart';
import 'package:anchor_reader/data/services/epub/epub_parser_service.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/epub/toc_helper.dart';
import 'package:anchor_reader/domain/reader/translation/translation_rich_text.dart';
import 'package:anchor_reader/domain/reader/translation/translation_typography.dart';
import 'package:anchor_reader/domain/reader/typography/typography_settings.dart';
import 'package:anchor_reader/features/settings/reader_settings_widgets.dart';
import 'package:anchor_reader/features/settings/typography_controls.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Uint8List _buildMinimalEpub({
  required List<({String href, String title, String body, String bodyClass, String css})>
      files,
  Map<String, List<int>> extraBinaries = const {},
}) {
  final archive = Archive();
  void addText(String path, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  addText('mimetype', 'application/epub+zip');
  addText(
    'META-INF/container.xml',
    '<?xml version="1.0"?>'
    '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
    '<rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>'
    '</container>',
  );

  final manifest = StringBuffer();
  final spine = StringBuffer();
  for (var i = 0; i < files.length; i++) {
    final f = files[i];
    manifest.writeln(
      '<item id="ch$i" href="${f.href}" media-type="application/xhtml+xml"/>',
    );
    spine.writeln('<itemref idref="ch$i"/>');
    final bodyAttr =
        f.bodyClass.isEmpty ? '' : ' class="${f.bodyClass}"';
    addText(
      'OEBPS/${f.href}',
      '<?xml version="1.0" encoding="utf-8"?>'
      '<html xmlns="http://www.w3.org/1999/xhtml">'
      '<head><title>${f.title}</title>'
      '${f.css.isEmpty ? '' : '<style>${f.css}</style>'}'
      '</head><body$bodyAttr>${f.body}</body></html>',
    );
  }
  for (final entry in extraBinaries.entries) {
    manifest.writeln(
      '<item id="img_${entry.key.hashCode}" href="${entry.key}" media-type="image/png"/>',
    );
    archive.addFile(
      ArchiveFile('OEBPS/${entry.key}', entry.value.length, entry.value),
    );
  }
  addText(
    'OEBPS/content.opf',
    '<?xml version="1.0" encoding="utf-8"?>'
    '<package xmlns="http://www.idpf.org/2007/opf" version="3.0">'
    '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>P2.2 Spec</dc:title></metadata>'
    '<manifest>$manifest</manifest>'
    '<spine>$spine</spine>'
    '</package>',
  );
  return Uint8List.fromList(ZipEncoder().encode(archive));
}

Uint8List _fakePng(int width, int height) {
  final out = Uint8List(32);
  out[0] = 0x89;
  out[1] = 0x50;
  out[2] = 0x4E;
  out[3] = 0x47;
  out[4] = 0x0D;
  out[5] = 0x0A;
  out[6] = 0x1A;
  out[7] = 0x0A;
  out[16] = (width >> 24) & 0xFF;
  out[17] = (width >> 16) & 0xFF;
  out[18] = (width >> 8) & 0xFF;
  out[19] = width & 0xFF;
  out[20] = (height >> 24) & 0xFF;
  out[21] = (height >> 16) & 0xFF;
  out[22] = (height >> 8) & 0xFF;
  out[23] = height & 0xFF;
  return out;
}

GlossaryTerm _term({
  required String id,
  required String source,
  required String target,
  int priority = 0,
  bool active = true,
  bool caseSensitive = false,
  List<String> aliases = const [],
}) {
  final now = DateTime.utc(2026, 12, 14);
  return GlossaryTerm(
    id: id,
    bookId: 'book-1',
    collectionId: null,
    source: source,
    target: target,
    typeKey: 'character',
    typeLabel: '角色',
    note: '测试注释',
    priority: priority,
    active: active,
    caseSensitive: caseSensitive,
    attributes: const {'gender': '女'},
    createdAt: now,
    updatedAt: now,
    sourceAliases: aliases,
  );
}

void main() {
  const parser = EpubParserService();

  group('P2.2 CSS ::first-letter & inline dropcap parsing', () {
    test('parses header + p::first-letter, copyright reset override, leading quote, and inline stickupcap span while leaving images untouched', () async {
      const css = '''
header + p::first-letter { font-size: 1.50em; font-weight: bold; }
body.copyright_page_epub header + p::first-letter { font-size: inherit; font-weight: inherit; }
.stickupcap { font-size: 1.50em; font-weight: bold; }
''';
      final bytes = _buildMinimalEpub(
        extraBinaries: {'ornament.png': _fakePng(120, 48)},
        files: [
          (
            href: 'ch1.xhtml',
            title: 'Chapter 1',
            bodyClass: '',
            css: css,
            body: '''
<section>
  <header><h1>Chapter 1</h1></header>
  <p>Beneath the trees, mist rolled past.</p>
  <p>Normal second paragraph.</p>
</section>
<section>
  <header><h1>Quote Start</h1></header>
  <p>“Silence!” she whispered.</p>
</section>
<p><span class="stickupcap">A</span>t dawn, <img src="ornament.png" alt="orn"/>they walked on.</p>
''',
          ),
          (
            href: 'copy.xhtml',
            title: 'Copyright',
            bodyClass: 'copyright_page_epub',
            css: css,
            body: '''
<header><h1>Copyright</h1></header>
<p>All rights reserved worldwide.</p>
''',
          ),
        ],
      );

      final doc = await parser.parseBytes(bytes);
      final ch1 = doc.chapters[0];
      // Block 0: heading, Block 1: Beneath..., Block 2: Normal..., Block 3: heading, Block 4: “Silence!”...
      final firstPara = ch1.blocks[1];
      expect(firstPara.text, 'Beneath the trees, mist rolled past.');
      expect(firstPara.inlines.map((i) => i.text).join(), firstPara.text);
      expect(firstPara.inlines.first.isFirstLetter, isTrue);
      expect(firstPara.inlines.first.text, 'B');
      expect(firstPara.inlines.first.firstLetterBold, isTrue);
      expect(firstPara.inlines.first.firstLetterScale, 1.5);
      expect(firstPara.inlines.first.effectiveBold(preserveFirstLetter: false), isFalse);
      expect(firstPara.inlines.first.effectiveFontScale(preserveFirstLetter: false), 1.0);
      // Whole-block style detector must NOT treat enlarged first letter as whole-block bold.
      expect(detectWholeBlockStyle(firstPara).bold, isFalse);

      final secondPara = ch1.blocks[2];
      expect(secondPara.inlines.first.isFirstLetter, isFalse);

      final quotePara = ch1.blocks[4];
      expect(quotePara.inlines.first.isFirstLetter, isTrue);
      expect(quotePara.inlines.first.text, '“S');
      expect(quotePara.inlines.map((i) => i.text).join(), quotePara.text);

      // Inline stickupcap + image inside <p>: image still extracted as image block, text preserves stickupcap
      final imgIdx = ch1.blocks.indexWhere((b) => b.type == EpubBlockType.image);
      expect(imgIdx, greaterThan(4));
      final stickPara = ch1.blocks.last;
      expect(stickPara.inlines.first.isFirstLetter, isTrue);
      expect(stickPara.inlines.first.text, 'A');
      expect(stickPara.inlines.first.firstLetterBold, isTrue);
      expect(stickPara.inlines.first.firstLetterScale, 1.5);

      // Copyright negative override removes enlarged bold first letter.
      final copyPara = doc.chapters[1].blocks[1];
      expect(copyPara.inlines.first.isFirstLetter, isFalse);
    });

    test('real StormClan\'s Folly extracts CSS ::first-letter on Chapter_1.xhtml', () async {
      final file = File(
        r"D:\lib\~Warriors\Special Edition\SE-18 StormClan's Folly.epub",
      );
      if (!file.existsSync()) return;

      final doc = await parser.parseFileInIsolate(file.path);
      final ch1 = doc.chapters.firstWhere(
        (c) => c.href.toLowerCase().contains('chapter_1'),
      );
      final firstBody = ch1.blocks.firstWhere(
        (b) => b.type == EpubBlockType.paragraph && b.text.startsWith('Beneath'),
      );
      expect(firstBody.inlines.map((i) => i.text).join(), firstBody.text);
      expect(firstBody.inlines.first.isFirstLetter, isTrue);
      expect(firstBody.inlines.first.text, 'B');
      expect(firstBody.inlines.first.firstLetterBold, isTrue);
      expect(firstBody.inlines.first.firstLetterScale, 1.5);
    });

    test('real Thunder keeps ornament images intact & promotes TOC Prologue/Chapter 1 to heading', () async {
      final file = File(
        r'D:\lib\~Warriors\Main Edition\M-8 A Starless Clan\8-4 Thunder.epub',
      );
      if (!file.existsSync()) return;

      final doc = await parser.parseFileInIsolate(file.path);
      final split0 = doc.chapters.firstWhere(
        (c) => c.href.endsWith('index_split_000.html'),
      );
      final p16 = resolveTocBlockIndex(split0, 'p16');
      final p19 = resolveTocBlockIndex(split0, 'p19');
      expect(split0.blocks[p16].type, EpubBlockType.image);

      EpubBlock nextTextBlock(EpubChapter ch, int startIdx) {
        var idx = startIdx;
        while (idx < ch.blocks.length &&
            ch.blocks[idx].type == EpubBlockType.image) {
          idx++;
        }
        return ch.blocks[idx];
      }

      final prologue = nextTextBlock(split0, p16);
      final ch1 = nextTextBlock(split0, p19);
      expect(prologue.text.trim(), 'Prologue');
      expect(prologue.type, EpubBlockType.heading);
      expect(prologue.inlines.any((i) => i.href != null), isTrue);

      expect(ch1.text.trim(), 'Chapter 1');
      expect(ch1.type, EpubBlockType.heading);
    });

    test('real Shadow promotes linked TOC chapter heading paragraph to EpubBlockType.heading', () async {
      final file = File(
        r'D:\lib\~Warriors\Main Edition\M-8 A Starless Clan\8-3 Shadow.epub',
      );
      if (!file.existsSync()) return;

      final doc = await parser.parseFileInIsolate(file.path);
      final contentsChapter = doc.chapters.firstWhere(
        (c) => c.href.endsWith('index_split_002.html'),
      );
      final contentsPrologue = contentsChapter.blocks.firstWhere(
        (b) => b.text.trim() == 'Prologue',
      );
      expect(contentsPrologue.type, EpubBlockType.paragraph);

      final prologueChapter = doc.chapters.firstWhere(
        (c) => c.href.endsWith('index_split_006.html'),
      );
      final prologueBlock = prologueChapter.blocks.firstWhere(
        (b) => b.type != EpubBlockType.image,
      );
      expect(prologueBlock.text.trim(), 'Prologue');
      expect(prologueBlock.type, EpubBlockType.heading);
      expect(prologueBlock.inlines.any((i) => i.href != null), isTrue);
    });
  });

  group('P2.2 TranslationTypographyConfig, FirstLetterMode & rich-text helpers', () {
    test('TypographySettings.firstLetterMode persists and compares cleanly', () {
      const defaults = TypographySettings.defaults;
      expect(defaults.firstLetterMode, FirstLetterMode.followBook);

      final updated = defaults.copyWith(firstLetterMode: FirstLetterMode.normal);
      expect(updated.firstLetterMode, FirstLetterMode.normal);
      expect(updated == defaults, isFalse);

      final decoded = TypographySettings.parse(updated.encode());
      expect(decoded, updated);
    });

    test('TranslationTypographyConfig persists, clamps, resolves metrics and formats box padding', () {
      const cfg = TranslationTypographyConfig.defaults;
      expect(cfg.fontFamily, TranslationFontFamily.followBody);
      expect(cfg.fontSizeScale, 0.90);
      expect(cfg.lineHeight, 1.6);
      expect(cfg.indentMode, TranslationIndentMode.followBody);
      expect(cfg.paddingPreset, TranslationPaddingPreset.standard);
      expect(cfg.inheritSourceFormat, isTrue);
      expect(cfg.glossaryHighlightStyle, GlossaryHighlightStyle.tint);

      final edited = cfg.copyWith(
        fontFamily: TranslationFontFamily.serif,
        fontSizeScale: 1.15,
        lineHeight: 1.85,
        indentMode: TranslationIndentMode.followBody,
        paddingPreset: TranslationPaddingPreset.loose,
        inheritSourceFormat: false,
        glossaryHighlightStyle: GlossaryHighlightStyle.accent,
      );
      final roundTrip = TranslationTypographyConfig.parse(edited.encode());
      expect(roundTrip, edited);
      expect(roundTrip.resolveFontSize(20.0), closeTo(23.0, 1e-6));
      expect(roundTrip.resolveFontFamily('sans-serif'), 'serif');
      expect(roundTrip.resolveIndentEm(1.5), 1.5);
      expect(roundTrip.boxPadding().horizontal, 32.0);

      final clamped = TranslationTypographyConfig.parse(
        jsonEncode({'fontSizeScale': 9.0, 'lineHeight': 0.2}),
      );
      expect(clamped.fontSizeScale, 1.20);
      expect(clamped.lineHeight, 1.2);
    });

    test('detectWholeBlockStyle inherits whole-paragraph italic/bold/underline accurately', () {
      const wholeItalic = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'No, she reminded herself.',
        inlines: [
          EpubInline(text: 'No,', italic: true),
          EpubInline(text: ' ', italic: false),
          EpubInline(text: 'she reminded herself.', italic: true),
        ],
      );
      final resItalic = detectWholeBlockStyle(wholeItalic);
      expect(resItalic.italic, isTrue);
      expect(resItalic.bold, isFalse);

      const partialItalic = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'She paused. No, never.',
        inlines: [
          EpubInline(text: 'She paused. '),
          EpubInline(text: 'No, never.', italic: true),
        ],
      );
      expect(detectWholeBlockStyle(partialItalic).italic, isFalse);

      const wholeBoldUnderline = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'IMPORTANT NOTICE',
        inlines: [
          EpubInline(text: 'IMPORTANT NOTICE', bold: true, underline: true),
        ],
      );
      final resBU = detectWholeBlockStyle(wholeBoldUnderline);
      expect(resBU.bold, isTrue);
      expect(resBU.underline, isTrue);
    });

    test('findTranslationTermMatches filters by source/aliases, prevents overlaps, and respects active/caseSensitive', () {
      final terms = [
        _term(id: '1', source: 'StarClan', target: '星族'),
        _term(id: '2', source: 'StarClan\'s Folly', target: '星族的愚行', priority: 10),
        _term(id: '3', source: 'Galepaw', target: '风爪', aliases: ['Gale']),
        _term(id: '4', source: 'Wind', target: '风', caseSensitive: true),
        _term(id: '5', source: 'Shadow', target: '影', active: false),
      ];

      final matches = findTranslationTermMatches(
        translationText: '在星族的愚行之后，风爪再次仰望星族。',
        sourceText: "After StarClan's Folly, Gale looked up to StarClan with wind.",
        activeTerms: terms,
      );
      expect(matches.length, 3);
      expect(matches[0].term.id, '2'); // longest target wins over '星族'
      expect(matches[1].term.id, '3'); // matched alias 'Gale'
      expect(matches[2].term.id, '1'); // '星族' matched second occurrence
      // 'Wind' caseSensitive missed lowercase 'wind'; 'Shadow' inactive.

      // Preview mode with empty sourceText highlights active target directly.
      final preview = findTranslationTermMatches(
        translationText: '星族守护着风爪。',
        sourceText: '',
        activeTerms: terms,
      );
      expect(preview.map((m) => m.term.id).toList(), ['1', '3']);
    });

    test('resolveTranslationFormatSpans aligns sentence, ellipsis, and attribution clauses cleanly', () {
      // 1. StormClan-style sentence with spaced ellipsis `. . .` inside italic interior monologue
      const stormBlock = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'Galepaw shrank back. Is every Gathering so . . . angry? She was excited.',
        inlines: [
          EpubInline(text: 'Galepaw shrank back. '),
          EpubInline(
            text: 'Is every Gathering so . . . angry?',
            italic: true,
          ),
          EpubInline(text: ' She was excited.'),
        ],
      );
      const stormZh = '风爪往后缩了缩。每次大集会都这么……剑拔弩张吗？她原本很兴奋。';
      final stormSpans = resolveTranslationFormatSpans(
        sourceBlock: stormBlock,
        translationText: stormZh,
      );
      expect(stormSpans.length, 1);
      expect(
        stormZh.substring(stormSpans.single.start, stormSpans.single.end),
        '每次大集会都这么……剑拔弩张吗？',
      );
      expect(stormSpans.single.flags.italic, isTrue);

      // 2. Two-clause attribution: `<i>No,</i> she reminded herself. <i>Not every Clan.</i>`
      const twoClauseBlock = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'The hollow was full. No, she reminded herself. Not every Clan.',
        inlines: [
          EpubInline(text: 'The hollow was full. '),
          EpubInline(text: 'No,', italic: true),
          EpubInline(text: ' she reminded herself. '),
          EpubInline(text: 'Not every Clan.', italic: true),
        ],
      );
      const twoClauseZh = '谷地里挤满了猫。不，她提醒自己。并非所有族群。';
      final twoClauseSpans = resolveTranslationFormatSpans(
        sourceBlock: twoClauseBlock,
        translationText: twoClauseZh,
      );
      expect(
        [
          for (final s in twoClauseSpans)
            twoClauseZh.substring(s.start, s.end),
        ],
        ['不，', '并非所有族群。'],
      );

      // 3. Multi-clause attribution tail: 2 italic English clauses -> 3 Chinese clauses, short attribution tail excluded
      const tailAttrBlock = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'She warned him that StarClan frowned, Galepaw remembered.',
        inlines: [
          EpubInline(
            text: 'She warned him that StarClan frowned,',
            italic: true,
          ),
          EpubInline(text: ' Galepaw remembered.'),
        ],
      );
      const tailAttrZh = '她曾警告过他，星族并不赞成，风爪记得。';
      final tailAttrSpans = resolveTranslationFormatSpans(
        sourceBlock: tailAttrBlock,
        translationText: tailAttrZh,
      );
      expect(tailAttrSpans.length, 1);
      expect(
        tailAttrZh.substring(tailAttrSpans.single.start, tailAttrSpans.single.end),
        '她曾警告过他，星族并不赞成，',
      );

      // 4. Three-clause `italic, normal, italic`:
      const midSplitBlock = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'She’s trying to sound brave, Galepaw understood, even if she doesn’t feel it.',
        inlines: [
          EpubInline(text: 'She’s trying to sound brave,', italic: true),
          EpubInline(text: ' Galepaw understood, '),
          EpubInline(text: 'even if she doesn’t feel it.', italic: true),
        ],
      );
      const midSplitZh = '她试图表现得勇敢，风爪明白，即使她内心并非如此。';
      final midSplitSpans = resolveTranslationFormatSpans(
        sourceBlock: midSplitBlock,
        translationText: midSplitZh,
      );
      expect(
        [
          for (final s in midSplitSpans) midSplitZh.substring(s.start, s.end),
        ],
        ['她试图表现得勇敢，', '即使她内心并非如此。'],
      );
    });

    test('resolveTranslationFormatSpans back-looks up styled glossary terms, handles conservative count mismatch, ignores firstLetterBold, and merges cleanly', () {
      final galepaw = _term(id: 'g1', source: 'Galepaw', target: '风爪');
      const termBlock = EpubBlock(
        type: EpubBlockType.paragraph,
        text: '“He called me Galepaw. It’s a good name.”',
        inlines: [
          EpubInline(text: '“He called me '),
          EpubInline(text: 'Galepaw', italic: true),
          EpubInline(text: '. It’s a good name.”'),
        ],
      );
      const termZh = '“他叫我风爪。这是个好名字。”';
      final spans = resolveTranslationFormatSpans(
        sourceBlock: termBlock,
        translationText: termZh,
        activeTerms: [galepaw],
      );
      expect(spans.length, 1);
      expect(termZh.substring(spans.single.start, spans.single.end), '风爪');
      expect(spans.single.flags.italic, isTrue);

      final matches = findTranslationTermMatches(
        translationText: termZh,
        sourceText: termBlock.text,
        activeTerms: [galepaw],
      );
      final segments = mergeTranslationSegments(
        translationText: termZh,
        formatSpans: spans,
        termMatches: matches,
      );
      expect(segments.length, 3);
      expect(termZh.substring(segments[0].start, segments[0].end), '“他叫我');
      expect(segments[0].flags.isEmpty, isTrue);
      expect(segments[0].term, isNull);
      expect(termZh.substring(segments[1].start, segments[1].end), '风爪');
      expect(segments[1].flags.italic, isTrue);
      expect(segments[1].term?.id, 'g1');
      expect(termZh.substring(segments[2].start, segments[2].end), '。这是个好名字。”');

      // Mismatched sentence count conservative fallback: only >= 60% covered Chinese sentence inherits italic
      const mismatchBlock = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'She nodded softly. Run far away right now before dawn breaks.',
        inlines: [
          EpubInline(text: 'She nodded softly. '),
          EpubInline(
            text: 'Run far away right now before dawn breaks.',
            italic: true,
          ),
        ],
      );
      const mismatchZh = '她轻轻点头！快逃吧。趁黎明还没降临。';
      final mismatchSpans = resolveTranslationFormatSpans(
        sourceBlock: mismatchBlock,
        translationText: mismatchZh,
      );
      expect(
        mismatchSpans.every((s) => s.start >= '她轻轻点头！'.length),
        isTrue,
      );

      // Enlarged bold chapter first-letter (`firstLetterBold: true`, `bold: false`) must NOT bold translation
      const firstLetterBlock = EpubBlock(
        type: EpubBlockType.paragraph,
        text: 'Beneath the oak trees.',
        inlines: [
          EpubInline(
            text: 'B',
            isFirstLetter: true,
            firstLetterBold: true,
            firstLetterScale: 1.5,
          ),
          EpubInline(text: 'eneath the oak trees.'),
        ],
      );
      expect(
        resolveTranslationFormatSpans(
          sourceBlock: firstLetterBlock,
          translationText: '在橡树之下。',
        ),
        isEmpty,
      );
    });
  });

  group('P2.2 Settings widgets', () {
    testWidgets('TypographyControls exposes 章首首字母样式 & ReaderTranslationSettingsSection exposes 译文排版/译文增强', (tester) async {
      TypographySettings? latestTypography;
      TranslationTypographyConfig? latestTransTypo;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light().copyWith(
            extensions: [AnchorColors.light],
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  TypographyControls(
                    settings: TypographySettings.defaults,
                    onChanged: (next) => latestTypography = next,
                  ),
                  ReaderTranslationSettingsSection(
                    showDisplayAndFormat: true,
                    translationMode: true,
                    onTranslationModeChanged: (_) {},
                    hideTranslations: false,
                    onHideTranslationsChanged: (_) {},
                    doubleTapAction: 'translate',
                    onDoubleTapActionChanged: (_) {},
                    translationTypography: TranslationTypographyConfig.defaults,
                    onTranslationTypographyChanged: (next) =>
                        latestTransTypo = next,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.text('章首首字母样式'), findsOneWidget);
      expect(find.text('译文样式'), findsOneWidget);
      expect(find.text('通用'), findsOneWidget);
      expect(find.text('模式与范围'), findsNothing);
      expect(find.text('继承原文样式'), findsOneWidget);
      expect(find.text('译文术语高亮'), findsOneWidget);

      await tester.ensureVisible(find.text('主题强调色'));
      await tester.tap(find.text('主题强调色'));
      await tester.pumpAndSettle();
      expect(
        latestTransTypo?.glossaryHighlightStyle,
        GlossaryHighlightStyle.accent,
      );

      await tester.ensureVisible(find.text('章首首字母样式'));
      await tester.tap(find.text('跟随原书').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('还原普通首字').last);
      await tester.pumpAndSettle();
      expect(latestTypography?.firstLetterMode, FirstLetterMode.normal);
    });
  });
}
