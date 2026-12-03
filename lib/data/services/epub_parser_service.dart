import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../domain/reader/epub_document.dart';

/// Parses an EPUB into rich blocks (text, headings, quotes, lists, images)
/// plus a table of contents. The source EPUB is only read, never modified.
class EpubParserService {
  const EpubParserService();

  Future<EpubDocument> parseFile(File file) async {
    final bytes = await file.readAsBytes();
    return parseBytes(bytes);
  }

  Future<EpubDocument> parseBytes(List<int> bytes) async {
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = <String, ArchiveFile>{
      for (final f in archive.files) f.name: f,
    };

    String readText(String path) {
      final entry = files[path];
      if (entry == null) return '';
      try {
        return utf8.decode(entry.content, allowMalformed: true);
      } catch (_) {
        return '';
      }
    }

    Uint8List? readBytes(String path) {
      final entry = files[path];
      if (entry == null) return null;
      try {
        return Uint8List.fromList(entry.content);
      } catch (_) {
        return null;
      }
    }

    final container = _tryParse(readText('META-INF/container.xml'));
    if (container == null) throw const FormatException('缺少 container.xml');
    final opfPath = container
        .findAllElements('rootfile')
        .firstOrNull
        ?.getAttribute('full-path');
    if (opfPath == null || opfPath.isEmpty) {
      throw const FormatException('缺少 OPF 路径');
    }
    final opf = _tryParse(readText(opfPath));
    if (opf == null) throw const FormatException('无法解析 OPF');
    final baseDir = _dirName(opfPath);

    final manifest = <String, _ManifestItem>{};
    var navPath = '';
    var ncxPath = '';
    for (final item in opf.findAllElements('item')) {
      final id = item.getAttribute('id');
      final href = item.getAttribute('href');
      if (id == null || href == null) continue;
      final resolved = _resolve(baseDir, href);
      final props = item.getAttribute('properties') ?? '';
      final media = item.getAttribute('media-type') ?? '';
      manifest[id] = _ManifestItem(resolved, media);
      if (props.contains('nav')) navPath = resolved;
      if (media.contains('ncx')) ncxPath = resolved;
    }

    var title = '';
    var author = '';
    for (final element in opf.descendants.whereType<XmlElement>()) {
      final local = element.name.local;
      if (local == 'title' && title.isEmpty) title = _text(element);
      if (local == 'creator' && author.isEmpty) author = _text(element);
    }

    final spineIds = <String>[];
    for (final itemref in opf.findAllElements('itemref')) {
      final idref = itemref.getAttribute('idref');
      if (idref != null && manifest.containsKey(idref)) spineIds.add(idref);
    }

    // Build raw chapter blocks first, then merge illustration-only pages into
    // the following chapter (books usually put a frontispiece before each
    // chapter; they must not become separate TOC entries).
    final rawChapters = <_RawChapter>[];
    for (final id in spineIds) {
      final item = manifest[id]!;
      final raw = readText(item.path);
      if (raw.isEmpty) continue;
      final blocks = _extractBlocks(raw, item.path, readBytes)
          .where(
            (b) => b.type == EpubBlockType.image || b.text.trim().isNotEmpty,
          )
          .toList();
      if (blocks.isEmpty) continue;
      rawChapters.add(
        _RawChapter(item.path, blocks, raw, _chapterTitle(blocks, raw, rawChapters.length + 1, title)),
      );
    }

    bool hasText(List<EpubBlock> blocks) =>
        blocks.any((b) => b.text.trim().isNotEmpty);

    for (var i = 0; i < rawChapters.length; i++) {
      final chapter = rawChapters[i];
      if (hasText(chapter.blocks)) continue;
      final target = i + 1 < rawChapters.length ? i + 1 : i - 1;
      if (target < 0 || target >= rawChapters.length) continue;
      rawChapters[target].blocks.insertAll(0, chapter.blocks);
      rawChapters.removeAt(i);
      i--;
    }

    final chapters = <EpubChapter>[];
    final chapterByPath = <String, int>{};
    for (final rawChapter in rawChapters) {
      final index = chapters.length;
      var chapterTitle = rawChapter.title;
      if (chapters.isNotEmpty && chapters.last.title == chapterTitle) {
        chapterTitle = '第 ${index + 1} 章 · $chapterTitle';
      }
      chapters.add(
        EpubChapter(
          index: index,
          href: rawChapter.path,
          title: chapterTitle,
          blocks: rawChapter.blocks,
        ),
      );
      chapterByPath[rawChapter.path] = index;
    }

    final toc = <EpubTocEntry>[];
    if (navPath.isNotEmpty) {
      _parseNav(readText(navPath), navPath, chapterByPath, toc);
    }
    if (toc.isEmpty && ncxPath.isNotEmpty) {
      _parseNcx(readText(ncxPath), ncxPath, chapterByPath, toc);
    }
    final covered = toc.map((e) => e.chapter).toSet();
    for (final chapter in chapters) {
      if (!covered.contains(chapter.index)) {
        toc.add(EpubTocEntry(title: chapter.title, chapter: chapter.index));
      }
    }
    final deduped = <String, EpubTocEntry>{};
    for (final entry in toc) {
      final existing = deduped[entry.title];
      if (existing == null) {
        deduped[entry.title] = entry;
      } else {
        final existingBlocks = chapters[existing.chapter].blocks.length;
        final candidateBlocks = chapters[entry.chapter].blocks.length;
        if (candidateBlocks > existingBlocks) {
          deduped[entry.title] = entry;
        }
      }
    }
    toc
      ..clear()
      ..addAll(deduped.values);
    toc.sort((a, b) => a.chapter.compareTo(b.chapter));

    return EpubDocument(
      title: title.isEmpty ? '未命名' : title,
      author: author,
      chapters: chapters,
      toc: toc,
    );
  }

  List<EpubBlock> _extractBlocks(
    String raw,
    String chapterPath,
    Uint8List? Function(String) readBytes,
  ) {
    final doc = _tryParse(raw);
    if (doc == null) return _fallbackBlocks(raw);
    final bodies = doc.findAllElements('body').toList();
    final body = bodies.isEmpty ? doc.rootElement : bodies.first;
    final out = <EpubBlock>[];
    _walk(body, chapterPath, readBytes, out);
    return out;
  }

  void _walk(
    XmlElement node,
    String chapterPath,
    Uint8List? Function(String) readBytes,
    List<EpubBlock> out,
  ) {
    for (final child in node.children.whereType<XmlElement>()) {
      final tag = child.name.local.toLowerCase();
      if (tag == 'script' || tag == 'style') continue;
      if (tag == 'img' || tag == 'image') {
        final src = child.getAttribute('src') ??
            child.getAttribute('xlink:href') ??
            child.getAttribute('href');
        if (src == null || src.isEmpty) continue;
        final resolved = _resolve(_dirName(chapterPath), src);
        final data = readBytes(resolved);
        if (data != null && data.isNotEmpty) {
          out.add(EpubBlock(type: EpubBlockType.image, image: data));
        }
        continue;
      }
      if (tag == 'p') {
        _appendImages(child, chapterPath, readBytes, out);
        if (_hasText(child)) {
          out.add(_block(EpubBlockType.paragraph, child));
        }
        continue;
      }
      if (RegExp(r'^h[1-6]$').hasMatch(tag)) {
        out.add(
          _block(
            EpubBlockType.heading,
            child,
            level: int.parse(tag.substring(1)),
          ),
        );
        continue;
      }
      if (tag == 'blockquote') {
        _appendImages(child, chapterPath, readBytes, out);
        if (_hasText(child)) out.add(_block(EpubBlockType.quote, child));
        continue;
      }
      if (tag == 'li') {
        out.add(_block(EpubBlockType.listItem, child));
        continue;
      }
      if (tag == 'pre') {
        _appendImages(child, chapterPath, readBytes, out);
        if (_hasText(child)) out.add(_block(EpubBlockType.pre, child));
        continue;
      }
      final before = out.length;
      _walk(child, chapterPath, readBytes, out);
      if (out.length == before) {
        final text = _text(child);
        if (text.trim().isNotEmpty) {
          out.add(
            EpubBlock(
              type: EpubBlockType.paragraph,
              text: text.trim(),
              inlines: [EpubInline(text: text.trim())],
              centered: (child.getAttribute('style') ?? '')
                  .toLowerCase()
                  .contains('center'),
            ),
          );
        }
      }
    }
  }

  void _appendImages(
    XmlElement element,
    String chapterPath,
    Uint8List? Function(String) readBytes,
    List<EpubBlock> out,
  ) {
    for (final img in element.findAllElements('img')) {
      final src = img.getAttribute('src');
      if (src == null || src.isEmpty) continue;
      final data = readBytes(_resolve(_dirName(chapterPath), src));
      if (data != null && data.isNotEmpty) {
        out.add(EpubBlock(type: EpubBlockType.image, image: data));
      }
    }
    for (final img in element.findAllElements('image')) {
      final src = img.getAttribute('xlink:href') ?? img.getAttribute('href');
      if (src == null || src.isEmpty) continue;
      final data = readBytes(_resolve(_dirName(chapterPath), src));
      if (data != null && data.isNotEmpty) {
        out.add(EpubBlock(type: EpubBlockType.image, image: data));
      }
    }
  }

  bool _hasText(XmlElement element) {
    final inlines = <EpubInline>[];
    _collectInlines(element, inlines);
    return inlines.map((i) => i.text).join().trim().isNotEmpty;
  }

  EpubBlock _block(EpubBlockType type, XmlElement element, {int level = 0}) {
    final inlines = <EpubInline>[];
    _collectInlines(element, inlines);
    final text = inlines.map((i) => i.text).join().trim();
    final style = (element.getAttribute('style') ?? '').toLowerCase();
    final align = (element.getAttribute('align') ?? '').toLowerCase();
    final klass = (element.getAttribute('class') ?? '').toLowerCase();
    final centered = style.contains('text-align:center') ||
        style.contains('text-align: center') ||
        align == 'center' ||
        klass.contains('center') ||
        klass.contains('title');
    return EpubBlock(
      type: type,
      text: text,
      level: level,
      inlines: inlines,
      anchor: element.getAttribute('id'),
      centered: centered,
    );
  }

  void _collectInlines(XmlNode node, List<EpubInline> out) {
    for (final child in node.children) {
      if (child is XmlText) {
        out.add(EpubInline(text: child.value));
      } else if (child is XmlElement) {
        final tag = child.name.local.toLowerCase();
        if (tag == 'br') {
          out.add(const EpubInline(text: ' '));
        } else if (tag == 'img' || tag == 'image') {
          continue;
        } else {
          final bold = tag == 'b' || tag == 'strong';
          final italic = tag == 'i' || tag == 'em';
          final before = out.length;
          _collectInlines(child, out);
          if (tag == 'a') {
            final href = child.getAttribute('href');
            for (var i = before; i < out.length; i++) {
              final run = out[i];
              out[i] = EpubInline(
                text: run.text,
                href: href ?? run.href,
                bold: run.bold,
                italic: run.italic,
              );
            }
          }
          if (bold || italic) {
            for (var i = before; i < out.length; i++) {
              final run = out[i];
              out[i] = EpubInline(
                text: run.text,
                href: run.href,
                bold: run.bold || bold,
                italic: run.italic || italic,
              );
            }
          }

        }
      }
    }
  }

  String _text(XmlNode node) {
    final buffer = StringBuffer();
    for (final child in node.children) {
      if (child is XmlText) {
        buffer.write(child.value);
      } else if (child is XmlElement) {
        if (child.name.local == 'br') {
          buffer.write(' ');
        } else {
          buffer.write(_text(child));
        }
      }
    }
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  List<EpubBlock> _fallbackBlocks(String raw) {
    final stripped = raw
        .replaceAll(
          RegExp(r'<(script|style)[^>]*>[\s\S]*?</\1>', caseSensitive: false),
          ' ',
        )
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<[^>]+>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
    return stripped
        .split(RegExp(r'\n+'))
        .map((line) => line.replaceAll(RegExp(r'\s+'), ' ').trim())
        .where((line) => line.isNotEmpty)
        .map((line) => EpubBlock(type: EpubBlockType.paragraph, text: line))
        .toList();
  }

  String _chapterTitle(
    List<EpubBlock> blocks,
    String raw,
    int fallback,
    String bookTitle,
  ) {
    for (final block in blocks) {
      if (block.text.trim().isEmpty) continue;
      if (block.type == EpubBlockType.heading) return block.text.trim();
      if (block.text.length <= 80) return block.text.trim();
      break;
    }
    final doc = _tryParse(raw);
    if (doc != null) {
      final titleNodes = doc.findAllElements('title').toList();
      if (titleNodes.isNotEmpty) {
        final text = _text(titleNodes.first);
        if (text.isNotEmpty && text != bookTitle) return text;
      }
    }
    return '第 $fallback 章';
  }

  void _parseNav(
    String raw,
    String navPath,
    Map<String, int> chapterByPath,
    List<EpubTocEntry> out,
  ) {
    final doc = _tryParse(raw);
    if (doc == null) return;
    for (final nav in doc.findAllElements('nav')) {
      final type = nav.getAttribute('epub:type') ?? nav.getAttribute('type');
      if (type != null && !type.contains('toc')) continue;
      for (final link in nav.findAllElements('a')) {
        final href = link.getAttribute('href');
        final text = _text(link);
        if (href == null || text.isEmpty) continue;
        _addTocEntry(href, text, navPath, chapterByPath, out);
      }
    }
  }

  void _parseNcx(
    String raw,
    String ncxPath,
    Map<String, int> chapterByPath,
    List<EpubTocEntry> out,
  ) {
    final doc = _tryParse(raw);
    if (doc == null) return;
    for (final navPoint in doc.findAllElements('navPoint')) {
      final label = navPoint.findAllElements('text').firstOrNull;
      final content = navPoint.findAllElements('content').firstOrNull;
      final src = content?.getAttribute('src');
      final text = label == null ? '' : _text(label);
      if (src == null || text.isEmpty) continue;
      _addTocEntry(src, text, ncxPath, chapterByPath, out);
    }
  }

  void _addTocEntry(
    String href,
    String text,
    String basePath,
    Map<String, int> chapterByPath,
    List<EpubTocEntry> out,
  ) {
    final parts = href.split('#');
    final file = parts.first;
    final anchor = parts.length > 1 ? parts[1] : null;
    final resolved = file.isEmpty ? basePath : _resolve(_dirName(basePath), file);
    final chapter = chapterByPath[resolved];
    if (chapter == null) return;
    out.add(EpubTocEntry(title: text, chapter: chapter, anchor: anchor));
  }

  XmlDocument? _tryParse(String raw) {
    if (raw.isEmpty) return null;
    try {
      return XmlDocument.parse(raw);
    } catch (_) {
      return null;
    }
  }

  String _dirName(String path) {
    final index = path.lastIndexOf('/');
    return index <= 0 ? '' : path.substring(0, index);
  }

  String _resolve(String base, String href) {
    final parts = <String>[
      if (base.isNotEmpty) ...base.split('/'),
    ];
    for (final part in href.split('/')) {
      if (part == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else if (part != '.' && part.isNotEmpty) {
        parts.add(part);
      }
    }
    return parts.join('/');
  }
}

class _RawChapter {
  _RawChapter(this.path, this.blocks, this.raw, this.title);

  final String path;
  final List<EpubBlock> blocks;
  final String raw;
  final String title;
}

class _ManifestItem {
  const _ManifestItem(this.path, this.mediaType);

  final String path;
  final String mediaType;
}
