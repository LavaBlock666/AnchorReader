import 'epub_document.dart';
import 'toc_helper.dart';

class ParagraphRepairResult {
  const ParagraphRepairResult({
    required this.chapters,
    required this.mergedCount,
    required this.mergedPerChapter,
  });

  final List<EpubChapter> chapters;
  final int mergedCount;
  final Map<int, int> mergedPerChapter;
}

List<EpubInline> _effectiveInlinesFor(EpubBlock block) {
  if (block.inlines.isNotEmpty) {
    final joined = block.inlines.map((i) => i.text).join();
    if (joined == block.text) return block.inlines;
  }
  if (block.text.isEmpty) return const <EpubInline>[];
  return <EpubInline>[EpubInline(text: block.text)];
}

void _trimBoundaryInlines(List<EpubInline> inlines) {
  while (inlines.isNotEmpty) {
    final first = inlines.first;
    final trimmed = first.text.replaceFirst(RegExp(r'^ +'), '');
    if (trimmed.isEmpty) {
      inlines.removeAt(0);
      continue;
    }
    if (trimmed != first.text) {
      inlines[0] = EpubInline(
        text: trimmed,
        href: first.href,
        bold: first.bold,
        italic: first.italic,
        underline: first.underline,
        fontScale: first.fontScale,
        isFirstLetter: first.isFirstLetter,
        firstLetterBold: first.firstLetterBold,
        firstLetterScale: first.firstLetterScale,
      );
    }
    break;
  }
  while (inlines.isNotEmpty) {
    final last = inlines.last;
    final trimmed = last.text.replaceFirst(RegExp(r' +$'), '');
    if (trimmed.isEmpty) {
      inlines.removeLast();
      continue;
    }
    if (trimmed != last.text) {
      inlines[inlines.length - 1] = EpubInline(
        text: trimmed,
        href: last.href,
        bold: last.bold,
        italic: last.italic,
        underline: last.underline,
        fontScale: last.fontScale,
        isFirstLetter: last.isFirstLetter,
        firstLetterBold: last.firstLetterBold,
        firstLetterScale: last.firstLetterScale,
      );
    }
    break;
  }
}

List<String> _mergeAnchors(EpubBlock a, EpubBlock b) {
  final out = <String>[];
  void add(String? id) {
    if (id == null || id.isEmpty || out.contains(id)) return;
    out.add(id);
  }

  add(a.anchor);
  for (final id in a.anchors) {
    add(id);
  }
  add(b.anchor);
  for (final id in b.anchors) {
    add(id);
  }
  return out;
}

/// 将两个相邻正文段落块 [a] 与 [b] 合并为一个完整段落，保留样式 `inlines` 与全部锚点 `anchors`。
EpubBlock mergeTwoParagraphBlocks(EpubBlock a, EpubBlock b) {
  final leftInlines = List<EpubInline>.of(_effectiveInlinesFor(a));
  final rightInlines = List<EpubInline>.of(_effectiveInlinesFor(b));
  _trimBoundaryInlines(leftInlines);
  _trimBoundaryInlines(rightInlines);

  if (leftInlines.isEmpty && rightInlines.isEmpty) {
    return EpubBlock(
      type: a.type,
      text: '',
      inlines: const <EpubInline>[],
      anchor: a.anchor ?? b.anchor,
      anchors: _mergeAnchors(a, b),
      centered: a.centered,
      align: a.align,
      indentEm: a.indentEm,
      hasExplicitIndent: a.hasExplicitIndent,
      marginTopEm: a.marginTopEm,
      fontScale: a.fontScale,
      lineHeight: a.lineHeight,
      fontFamily: a.fontFamily,
      colorValue: a.colorValue,
    );
  }

  final leftText = leftInlines.map((i) => i.text).join();
  final rightText = rightInlines.map((i) => i.text).join();
  final hyphenJoin = RegExp(r'[A-Za-z]-$').hasMatch(leftText) &&
      !RegExp(r'--$').hasMatch(leftText) &&
      RegExp(r'^[a-z]').hasMatch(rightText);

  final mergedInlines = <EpubInline>[];
  if (hyphenJoin && leftInlines.isNotEmpty) {
    final last = leftInlines.removeLast();
    final stripped = last.text.substring(0, last.text.length - 1);
    mergedInlines.addAll(leftInlines);
    if (stripped.isNotEmpty) {
      mergedInlines.add(
        EpubInline(
          text: stripped,
          href: last.href,
          bold: last.bold,
          italic: last.italic,
          underline: last.underline,
          fontScale: last.fontScale,
          isFirstLetter: last.isFirstLetter,
          firstLetterBold: last.firstLetterBold,
          firstLetterScale: last.firstLetterScale,
        ),
      );
    }
    mergedInlines.addAll(rightInlines);
  } else {
    mergedInlines.addAll(leftInlines);
    if (leftInlines.isNotEmpty && rightInlines.isNotEmpty) {
      final lLast = leftInlines.last;
      final rFirst = rightInlines.first;
      mergedInlines.add(
        EpubInline(
          text: ' ',
          bold: lLast.bold && rFirst.bold,
          italic: lLast.italic && rFirst.italic,
          underline: lLast.underline && rFirst.underline,
        ),
      );
    }
    mergedInlines.addAll(rightInlines);
  }

  final mergedAnchors = _mergeAnchors(a, b);
  final joinedText = mergedInlines.map((i) => i.text).join();
  return EpubBlock(
    type: a.type,
    text: joinedText,
    inlines: List<EpubInline>.unmodifiable(mergedInlines),
    level: a.level,
    anchor: a.anchor ?? (mergedAnchors.isNotEmpty ? mergedAnchors.first : null),
    anchors: List<String>.unmodifiable(mergedAnchors),
    centered: a.centered,
    align: a.align,
    indentEm: a.indentEm,
    hasExplicitIndent: a.hasExplicitIndent,
    marginTopEm: a.marginTopEm,
    fontScale: a.fontScale,
    lineHeight: a.lineHeight,
    fontFamily: a.fontFamily,
    colorValue: a.colorValue,
  );
}

/// 按字符偏移 [splitOffset] 将段落块拆分为前后两段，保留样式区间与前段锚点。
({EpubBlock first, EpubBlock second}) splitParagraphBlock(
  EpubBlock block,
  int splitOffset,
) {
  final inlines = _effectiveInlinesFor(block);
  final fullText = inlines.map((i) => i.text).join();
  if (fullText.length <= 1) {
    return (first: block, second: block);
  }
  final split = splitOffset.clamp(1, fullText.length - 1);

  final firstInlines = <EpubInline>[];
  final secondInlines = <EpubInline>[];
  var cursor = 0;
  for (final inline in inlines) {
    final start = cursor;
    final end = start + inline.text.length;
    cursor = end;
    if (end <= split) {
      firstInlines.add(inline);
    } else if (start >= split) {
      secondInlines.add(
        inline.isFirstLetter
            ? EpubInline(
                text: inline.text,
                href: inline.href,
                bold: inline.bold,
                italic: inline.italic,
                underline: inline.underline,
                fontScale: inline.fontScale,
              )
            : inline,
      );
    } else {
      final cut = split - start;
      final leftPart = inline.text.substring(0, cut);
      final rightPart = inline.text.substring(cut);
      if (leftPart.isNotEmpty) {
        firstInlines.add(
          EpubInline(
            text: leftPart,
            href: inline.href,
            bold: inline.bold,
            italic: inline.italic,
            underline: inline.underline,
            fontScale: inline.fontScale,
            isFirstLetter: inline.isFirstLetter,
            firstLetterBold: inline.firstLetterBold,
            firstLetterScale: inline.firstLetterScale,
          ),
        );
      }
      if (rightPart.isNotEmpty) {
        secondInlines.add(
          EpubInline(
            text: rightPart,
            href: inline.href,
            bold: inline.bold,
            italic: inline.italic,
            underline: inline.underline,
            fontScale: inline.fontScale,
          ),
        );
      }
    }
  }

  _trimBoundaryInlines(firstInlines);
  _trimBoundaryInlines(secondInlines);

  final firstText = firstInlines.map((i) => i.text).join();
  final secondText = secondInlines.map((i) => i.text).join();

  final first = EpubBlock(
    type: block.type,
    text: firstText,
    inlines: List<EpubInline>.unmodifiable(firstInlines),
    level: block.level,
    anchor: block.anchor,
    anchors: block.anchors,
    centered: block.centered,
    align: block.align,
    indentEm: block.indentEm,
    hasExplicitIndent: block.hasExplicitIndent,
    marginTopEm: block.marginTopEm,
    fontScale: block.fontScale,
    lineHeight: block.lineHeight,
    fontFamily: block.fontFamily,
    colorValue: block.colorValue,
  );
  final second = EpubBlock(
    type: block.type,
    text: secondText,
    inlines: List<EpubInline>.unmodifiable(secondInlines),
    level: block.level,
    centered: block.centered,
    align: block.align,
    indentEm: block.indentEm,
    hasExplicitIndent: block.hasExplicitIndent,
    marginTopEm: 0.0,
    fontScale: block.fontScale,
    lineHeight: block.lineHeight,
    fontFamily: block.fontFamily,
    colorValue: block.colorValue,
  );
  return (first: first, second: second);
}

/// 返回段落内推荐的句子断点字符偏移，用于编辑模式一键按句拆分。
List<int> findRecommendedSplitOffsets(String text) {
  final offsets = <int>[];
  final n = text.length;
  final abbrevRe = RegExp(
    r'\b(?:Mr|Mrs|Ms|Dr|St|Prof|Sr|Jr|vs|etc|e\.g|i\.e)\.$',
    caseSensitive: false,
  );
  for (var i = 0; i < n - 1; i++) {
    final code = text.codeUnitAt(i);
    if (code != 0x2E && code != 0x21 && code != 0x3F && code != 0x2026) {
      continue;
    }
    if (code == 0x2E) {
      if (i > 0 && text.codeUnitAt(i - 1) == 0x2E) continue;
      if (i + 1 < n && text.codeUnitAt(i + 1) == 0x2E) continue;
      final prevSub = text.substring(0, i + 1);
      if (abbrevRe.hasMatch(prevSub)) continue;
      if (i > 0 &&
          i + 1 < n &&
          text.codeUnitAt(i - 1) >= 0x30 &&
          text.codeUnitAt(i - 1) <= 0x39 &&
          text.codeUnitAt(i + 1) >= 0x30 &&
          text.codeUnitAt(i + 1) <= 0x39) {
        continue;
      }
    }
    var end = i + 1;
    while (end < n &&
        (text[end] == '”' ||
            text[end] == '"' ||
            text[end] == '’' ||
            text[end] == "'" ||
            text[end] == ')' ||
            text[end] == ']')) {
      end++;
    }
    if (end < n && text[end] == ' ') {
      offsets.add(end);
    }
  }
  return offsets;
}

/// 手动文本纠错：更新段落文字内容并保留整体块级样式与锚点。
EpubBlock editParagraphBlockText(EpubBlock block, String newText) {
  final cleaned = newText.trim();
  final nonEmpty = block.inlines.where((i) => i.text.trim().isNotEmpty).toList();
  final allBold = nonEmpty.isNotEmpty && nonEmpty.every((i) => i.bold);
  final allItalic = nonEmpty.isNotEmpty && nonEmpty.every((i) => i.italic);
  final allUnderline =
      nonEmpty.isNotEmpty && nonEmpty.every((i) => i.underline);
  final inlines = cleaned.isEmpty
      ? const <EpubInline>[]
      : <EpubInline>[
          EpubInline(
            text: cleaned,
            bold: allBold,
            italic: allItalic,
            underline: allUnderline,
          ),
        ];
  return EpubBlock(
    type: block.type,
    text: cleaned,
    inlines: inlines,
    level: block.level,
    anchor: block.anchor,
    anchors: block.anchors,
    centered: block.centered,
    align: block.align,
    indentEm: block.indentEm,
    hasExplicitIndent: block.hasExplicitIndent,
    marginTopEm: block.marginTopEm,
    fontScale: block.fontScale,
    lineHeight: block.lineHeight,
    fontFamily: block.fontFamily,
    colorValue: block.colorValue,
  );
}

/// 针对《Thunder》等缺陷 EPUB 的启发式断段自动修复。
class EpubParagraphRepairPass {
  static final RegExp _terminalEndRe =
      RegExp(r'[.!?\u2026:]["\u201d\u2019\x27)\]]*$');
  static final RegExp _interruptedDashEndRe =
      RegExp(r'[\u2014\u2013\-]["\u201d\u2019\x27)\]]$');
  static final RegExp _pureDividerRe =
      RegExp(r'^[\s*•·\-—–~#=_]+$');
  static final RegExp _hyphenBrokenEndRe = RegExp(r'[A-Za-z]-$');
  static final RegExp _lowercaseOrContinuationRe =
      RegExp(r'^(?:[a-z]|[,;)\]])');
  static final RegExp _trailingWordRe = RegExp(r'([A-Za-z]+)$');

  static const Set<String> _danglingEndWords = <String>{
    'the',
    'a',
    'an',
    'of',
    'to',
    'in',
    'on',
    'at',
    'for',
    'and',
    'but',
    'or',
    'with',
    'that',
    'which',
    'who',
    'whom',
    'whose',
    'into',
    'from',
    'by',
    'as',
    'about',
    'after',
    'before',
    'between',
    'through',
    'under',
    'over',
    'was',
    'were',
    'is',
    'are',
    'be',
    'been',
    'being',
    'had',
    'have',
    'has',
    'would',
    'could',
    'should',
    'will',
    'shall',
    'may',
    'might',
    'must',
    'not',
    'my',
    'your',
    'his',
    'her',
    'its',
    'our',
    'their',
    'this',
    'these',
    'those',
    'than',
    'if',
    'when',
    'while',
    'where',
    'because',
    'until',
    'unless',
  };

  static bool _isShortAllCapsOrRoster(String text) {
    if (text.length > 80) return false;
    final hasAsciiLower = RegExp(r'[a-z]').hasMatch(text);
    final hasAsciiUpper = RegExp(r'[A-Z]').hasMatch(text);
    return hasAsciiUpper && !hasAsciiLower;
  }

  static double baselineMarginForBlocks(List<EpubBlock> blocks) =>
      _baselineParagraphMargin(blocks);

  static double _baselineParagraphMargin(List<EpubBlock> blocks) {
    final margins = <double>[
      for (final b in blocks)
        if (b.type == EpubBlockType.paragraph) b.marginTopEm,
    ]..sort();
    if (margins.isEmpty) return 0.0;
    return margins[margins.length ~/ 2];
  }

  static bool _passesCommonGuardrails(
    EpubBlock prev,
    EpubBlock next,
    int nextIndex,
    Set<int> protectedLocalBlocks,
    double baselineMarginEm,
  ) {
    if (prev.type != EpubBlockType.paragraph ||
        next.type != EpubBlockType.paragraph) {
      return false;
    }
    if (protectedLocalBlocks.contains(nextIndex)) return false;
    if (prev.centered || next.centered) return false;
    if (prev.align == 'center' ||
        prev.align == 'right' ||
        next.align == 'center' ||
        next.align == 'right') {
      return false;
    }
    if (next.marginTopEm - baselineMarginEm >= 0.6) return false;

    final prevText = prev.text.trim();
    final nextText = next.text.trim();
    if (prevText.isEmpty || nextText.isEmpty) return false;
    if (_pureDividerRe.hasMatch(prevText) || _pureDividerRe.hasMatch(nextText)) {
      return false;
    }
    if (_isShortAllCapsOrRoster(prevText) || _isShortAllCapsOrRoster(nextText)) {
      return false;
    }
    return true;
  }

  static int _countChar(String text, int codeUnit) {
    var count = 0;
    for (var i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == codeUnit) count++;
    }
    return count;
  }

  static String? _extractWholeQuotedInner(String text) {
    if (text.length < 2) return null;
    final open = text.codeUnitAt(0);
    final close = text.codeUnitAt(text.length - 1);
    if (open == 0x201C && close == 0x201D) {
      var depth = 1;
      for (var i = 1; i < text.length - 1; i++) {
        final code = text.codeUnitAt(i);
        if (code == 0x201C) {
          depth++;
        } else if (code == 0x201D) {
          depth--;
          if (depth <= 0) return null;
        }
      }
      return depth == 1 ? text.substring(1, text.length - 1).trim() : null;
    }
    if (open == 0x22 && close == 0x22) {
      if (text.indexOf('"', 1) != text.length - 1) return null;
      return text.substring(1, text.length - 1).trim();
    }
    return null;
  }

  static final RegExp _quoteInnerTerminalOrDashRe = RegExp(
    r'[.!?…\u2014\u2013\-][\x27\u2019)\]]*$',
  );

  static bool shouldMergePair(
    EpubBlock prev,
    EpubBlock next, {
    required int nextIndex,
    Set<int> protectedLocalBlocks = const <int>{},
    double baselineMarginEm = 0.0,
  }) {
    if (!_passesCommonGuardrails(
      prev,
      next,
      nextIndex,
      protectedLocalBlocks,
      baselineMarginEm,
    )) {
      return false;
    }
    final prevText = prev.text.trim();
    final nextText = next.text.trim();
    final nextStartsWithQuote =
        nextText.startsWith('\u201C') || nextText.startsWith('"');

    // 对话末尾破折号打断（如 `“I didn't—”`）：仅当下段非新开引号且小写开头（如 `she began.`）时合并
    if (_interruptedDashEndRe.hasMatch(prevText)) {
      return !nextStartsWithQuote && RegExp(r'^[a-z]').hasMatch(nextText);
    }

    // 整段为完整引号包裹且引号内最后一个字符非终结标点（`. ! ? …`）或破折号，且下段不是新开引号时合并
    final quotedInner = _extractWholeQuotedInner(prevText);
    if (quotedInner != null &&
        quotedInner.isNotEmpty &&
        !nextStartsWithQuote &&
        !_quoteInnerTerminalOrDashRe.hasMatch(quotedInner)) {
      return true;
    }

    // 信号 1：跨段连字符或非终结标点断尾 + 小写/续接标点开头
    if (!_terminalEndRe.hasMatch(prevText)) {
      if (_hyphenBrokenEndRe.hasMatch(prevText) &&
          !RegExp(r'--$').hasMatch(prevText) &&
          RegExp(r'^[a-z]').hasMatch(nextText)) {
        return true;
      }
      if ((prevText.length >= 20 ||
              (prevText.length >= 8 &&
                  prevText.contains(' ') &&
                  RegExp(r'[a-z,;]$').hasMatch(prevText))) &&
          _lowercaseOrContinuationRe.hasMatch(nextText)) {
        return true;
      }
      // 信号 1b（P3.2 #18）：上段无终结标点且以 `,`/`;` 或悬空虚词结尾，下段首字母大写续接（如人名/地名）
      if (!nextStartsWithQuote &&
          prevText.length >= 12 &&
          prevText.contains(' ') &&
          RegExp(r'^[A-Z]').hasMatch(nextText)) {
        if (prevText.endsWith(',') || prevText.endsWith(';')) {
          return true;
        }
        final trailingWordMatch = _trailingWordRe.firstMatch(prevText);
        if (trailingWordMatch != null &&
            _danglingEndWords.contains(
              trailingWordMatch.group(1)!.toLowerCase(),
            )) {
          return true;
        }
      }
    }

    // 信号 2：未闭合对话引号续接（排除标准跨段独白 `“...` 后紧跟 `“...`）
    final openQuotes = _countChar(prevText, 0x201C); // “
    final closeQuotes = _countChar(prevText, 0x201D); // ”
    if (prevText.length >= 10 &&
        openQuotes > closeQuotes &&
        !nextText.startsWith('\u201C') &&
        nextText.contains('\u201D')) {
      return true;
    }

    return false;
  }

  static ({List<EpubBlock> blocks, int mergedCount}) repairChapterBlocks(
    List<EpubBlock> blocks, {
    Set<int> protectedLocalBlocks = const <int>{},
    double? baselineMarginEm,
  }) {
    if (blocks.length < 2) {
      return (blocks: blocks, mergedCount: 0);
    }
    final effectiveBaselineMarginEm =
        baselineMarginEm ?? _baselineParagraphMargin(blocks);
    var currentBlocks = List<EpubBlock>.of(blocks);
    var currentProtected = Set<int>.of(protectedLocalBlocks);
    var totalMerged = 0;

    // 递归收敛至不动点，防止连续被拆成 3 段及以上的断段一次未合完。
    for (var pass = 0; pass < 16 && currentBlocks.length >= 2; pass++) {
      final nextBlocks = <EpubBlock>[currentBlocks.first];
      final nextProtected = <int>{if (currentProtected.contains(0)) 0};
      var passMerged = 0;
      for (var i = 1; i < currentBlocks.length; i++) {
        final candidate = currentBlocks[i];
        if (shouldMergePair(
          nextBlocks.last,
          candidate,
          nextIndex: i,
          protectedLocalBlocks: currentProtected,
          baselineMarginEm: effectiveBaselineMarginEm,
        )) {
          nextBlocks[nextBlocks.length - 1] = mergeTwoParagraphBlocks(
            nextBlocks.last,
            candidate,
          );
          passMerged++;
        } else {
          final newIndex = nextBlocks.length;
          nextBlocks.add(candidate);
          if (currentProtected.contains(i)) {
            nextProtected.add(newIndex);
          }
        }
      }
      totalMerged += passMerged;
      currentBlocks = nextBlocks;
      currentProtected = nextProtected;
      if (passMerged == 0) break;
    }

    return (
      blocks: totalMerged == 0 ? blocks : List<EpubBlock>.unmodifiable(currentBlocks),
      mergedCount: totalMerged,
    );
  }

  static ParagraphRepairResult repairDocument(EpubDocument doc) {
    if (doc.chapters.isEmpty) {
      return ParagraphRepairResult(
        chapters: doc.chapters,
        mergedCount: 0,
        mergedPerChapter: const <int, int>{},
      );
    }

    final protectedByChapter = <int, Set<int>>{};
    for (final entry in doc.toc) {
      if (entry.chapter < 0 || entry.chapter >= doc.chapters.length) continue;
      final localIdx = resolveTocBlockIndex(
        doc.chapters[entry.chapter],
        entry.anchor,
      );
      (protectedByChapter[entry.chapter] ??= <int>{}).add(localIdx);
    }

    final repairedChapters = List<EpubChapter>.of(doc.chapters);
    final mergedPerChapter = <int, int>{};
    var totalMerged = 0;

    for (var i = 0; i < doc.chapters.length; i++) {
      final chapter = doc.chapters[i];
      final res = repairChapterBlocks(
        chapter.blocks,
        protectedLocalBlocks: protectedByChapter[i] ?? const <int>{},
      );
      if (res.mergedCount > 0) {
        totalMerged += res.mergedCount;
        mergedPerChapter[i] = res.mergedCount;
        repairedChapters[i] = EpubChapter(
          index: chapter.index,
          href: chapter.href,
          title: chapter.title,
          blocks: res.blocks,
        );
      }
    }

    return ParagraphRepairResult(
      chapters: totalMerged == 0
          ? doc.chapters
          : List<EpubChapter>.unmodifiable(repairedChapters),
      mergedCount: totalMerged,
      mergedPerChapter: Map<int, int>.unmodifiable(mergedPerChapter),
    );
  }
}
