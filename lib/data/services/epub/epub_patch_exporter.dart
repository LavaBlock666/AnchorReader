import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../../../domain/reader/epub/epub_document.dart';

/// 仅重写已修改章节的 XHTML 内容并保持未改章节、CSS、图片、目录与无压缩首项 `mimetype` 完整不变。
class EpubPatchExporter {
  const EpubPatchExporter();

  static Uint8List patchEpubBytes({
    required Uint8List originalEpubBytes,
    required EpubDocument originalDoc,
    required Map<int, List<EpubBlock>> modifiedChapters,
  }) {
    if (modifiedChapters.isEmpty) {
      return originalEpubBytes;
    }

    final archive = ZipDecoder().decodeBytes(originalEpubBytes);
    final modifiedByPath = <String, List<EpubBlock>>{};
    for (final entry in modifiedChapters.entries) {
      final chIdx = entry.key;
      if (chIdx < 0 || chIdx >= originalDoc.chapters.length) continue;
      final href = originalDoc.chapters[chIdx].href.replaceAll('\\', '/');
      modifiedByPath[href.toLowerCase()] = entry.value;
    }

    final outArchive = Archive();

    ArchiveFile? mimetypeFile;
    final otherFiles = <ArchiveFile>[];
    for (final file in archive.files) {
      if (!file.isFile) continue;
      if (file.name == 'mimetype') {
        mimetypeFile = file;
      } else {
        otherFiles.add(file);
      }
    }

    final mimeBytes = mimetypeFile != null
        ? Uint8List.fromList(mimetypeFile.content)
        : Uint8List.fromList(utf8.encode('application/epub+zip'));
    outArchive.addFile(
      ArchiveFile.noCompress('mimetype', mimeBytes.length, mimeBytes),
    );

    for (final file in otherFiles) {
      final normName = file.name.replaceAll('\\', '/').toLowerCase();
      final patchedBlocks = modifiedByPath[normName];
      if (patchedBlocks == null) {
        final raw = Uint8List.fromList(file.content);
        outArchive.addFile(ArchiveFile(file.name, raw.length, raw));
        continue;
      }

      final originalHtml = utf8.decode(file.content, allowMalformed: true);
      final patchedHtml = _rewriteChapterBodyHtml(
        originalHtml: originalHtml,
        chapterPath: file.name.replaceAll('\\', '/'),
        blocks: patchedBlocks,
      );
      final encoded = Uint8List.fromList(utf8.encode(patchedHtml));
      outArchive.addFile(ArchiveFile(file.name, encoded.length, encoded));
    }

    return Uint8List.fromList(ZipEncoder().encode(outArchive));
  }

  static String _rewriteChapterBodyHtml({
    required String originalHtml,
    required String chapterPath,
    required List<EpubBlock> blocks,
  }) {
    final bodyMatch = RegExp(
      r'(<body\b[^>]*>)([\s\S]*?)(</body>)',
      caseSensitive: false,
    ).firstMatch(originalHtml);
    final serialized = _serializeBlocks(blocks, chapterPath: chapterPath);
    if (bodyMatch == null) {
      return '<?xml version="1.0" encoding="utf-8"?>\n'
          '<html xmlns="http://www.w3.org/1999/xhtml">\n'
          '<head><title></title></head>\n'
          '<body>\n$serialized\n</body>\n</html>';
    }
    final prefix = originalHtml.substring(0, bodyMatch.start) +
        bodyMatch.group(1)!;
    final suffix = bodyMatch.group(3)! + originalHtml.substring(bodyMatch.end);
    return '$prefix\n$serialized\n$suffix';
  }

  static String _serializeBlocks(
    List<EpubBlock> blocks, {
    required String chapterPath,
  }) {
    final buf = StringBuffer();
    final chapterDir = p.posix.dirname(chapterPath);
    var inList = false;

    void closeListIfOpen() {
      if (inList) {
        buf.writeln('</ul>');
        inList = false;
      }
    }

    for (final block in blocks) {
      if (block.type == EpubBlockType.listItem && !inList) {
        buf.writeln('<ul>');
        inList = true;
      } else if (block.type != EpubBlockType.listItem) {
        closeListIfOpen();
      }

      final extraAnchors = <String>[
        for (final id in block.anchors)
          if (id.isNotEmpty && id != block.anchor) id,
      ];
      final leadingAnchorSpans = extraAnchors
          .map((id) => '<a id="${_xmlEscape(id)}"></a>')
          .join();
      final idAttr = block.anchor != null && block.anchor!.isNotEmpty
          ? ' id="${_xmlEscape(block.anchor!)}"'
          : '';
      final styleAttr = _inlineStyleAttr(block);

      switch (block.type) {
        case EpubBlockType.image:
          final href = block.imageHref;
          if (href != null && href.isNotEmpty) {
            final rel = (chapterDir == '.' || chapterDir.isEmpty)
                ? href
                : p.posix.relative(href, from: chapterDir);
            buf.writeln(
              '<p$idAttr style="text-align: center;">'
              '$leadingAnchorSpans<img src="${_xmlEscape(rel)}" alt=""/></p>',
            );
          }
          break;
        case EpubBlockType.heading:
          final lvl = block.level.clamp(1, 6);
          buf.writeln(
            '<h$lvl$idAttr$styleAttr>'
            '$leadingAnchorSpans${_serializeInlines(block.inlines, block.text)}'
            '</h$lvl>',
          );
          break;
        case EpubBlockType.quote:
          buf.writeln(
            '<blockquote$idAttr$styleAttr>'
            '$leadingAnchorSpans${_serializeInlines(block.inlines, block.text)}'
            '</blockquote>',
          );
          break;
        case EpubBlockType.listItem:
          buf.writeln(
            '<li$idAttr$styleAttr>'
            '$leadingAnchorSpans${_serializeInlines(block.inlines, block.text)}'
            '</li>',
          );
          break;
        case EpubBlockType.pre:
          buf.writeln(
            '<pre$idAttr$styleAttr>$leadingAnchorSpans${_xmlEscape(block.text)}</pre>',
          );
          break;
        case EpubBlockType.tableRow:
          buf.write('<table$idAttr><tr>');
          for (var c = 0; c < block.cells.length; c++) {
            final cellRuns = block.cells[c];
            final cellPrefix = c == 0 ? leadingAnchorSpans : '';
            buf.write('<td>$cellPrefix${_serializeInlines(cellRuns, '')}</td>');
          }
          buf.writeln('</tr></table>');
          break;
        case EpubBlockType.paragraph:
          buf.writeln(
            '<p$idAttr$styleAttr>'
            '$leadingAnchorSpans${_serializeInlines(block.inlines, block.text)}'
            '</p>',
          );
          break;
      }
    }
    closeListIfOpen();
    return buf.toString();
  }

  static String _inlineStyleAttr(EpubBlock block) {
    final styles = <String>[];
    if (block.align != null && block.align!.isNotEmpty) {
      styles.add('text-align: ${block.align}');
    } else if (block.centered) {
      styles.add('text-align: center');
    }
    if (block.hasExplicitIndent) {
      styles.add('text-indent: ${block.indentEm.toStringAsFixed(2)}em');
    }
    if (block.marginTopEm > 0) {
      styles.add('margin-top: ${block.marginTopEm.toStringAsFixed(2)}em');
    }
    if ((block.fontScale - 1.0).abs() > 1e-3 &&
        block.type != EpubBlockType.heading) {
      styles.add('font-size: ${block.fontScale.toStringAsFixed(2)}em');
    }
    if (styles.isEmpty) return '';
    return ' style="${_xmlEscape(styles.join('; '))}"';
  }

  static String _serializeInlines(
    List<EpubInline> inlines,
    String fallbackText,
  ) {
    if (inlines.isEmpty) return _xmlEscape(fallbackText);
    final buf = StringBuffer();
    for (final run in inlines) {
      var piece = _xmlEscape(run.text);
      if (run.underline) piece = '<u>$piece</u>';
      if (run.italic) piece = '<i>$piece</i>';
      if (run.bold) piece = '<b>$piece</b>';
      if (run.firstLetterBold || (run.firstLetterScale - 1.0).abs() > 1e-3) {
        final styles = <String>[
          if ((run.firstLetterScale - 1.0).abs() > 1e-3)
            'font-size: ${run.firstLetterScale.toStringAsFixed(2)}em',
          if (run.firstLetterBold) 'font-weight: bold',
        ];
        piece =
            '<span class="stickupcap" style="${_xmlEscape(styles.join('; '))}">$piece</span>';
      } else if ((run.fontScale - 1.0).abs() > 1e-3) {
        piece =
            '<span style="font-size: ${run.fontScale.toStringAsFixed(2)}em">$piece</span>';
      }
      if (run.href != null && run.href!.isNotEmpty) {
        piece = '<a href="${_xmlEscape(run.href!)}">$piece</a>';
      }
      buf.write(piece);
    }
    return buf.toString();
  }

  static String _xmlEscape(String input) => input
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}
