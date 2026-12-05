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
        final content = entry.content;
        return content is Uint8List ? content : Uint8List.fromList(content);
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

    final cssRules = <String, Map<String, String>>{};
    for (final item in manifest.values) {
      if (!item.path.toLowerCase().endsWith('.css')) continue;
      _loadCss(readText(item.path), cssRules);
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
      final blocks = _extractBlocks(raw, item.path, readBytes, cssRules)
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

    final mergedAliases = <String, String>{};
    for (var i = 0; i < rawChapters.length; i++) {
      final chapter = rawChapters[i];
      if (hasText(chapter.blocks)) continue;
      final target = i + 1 < rawChapters.length ? i + 1 : i - 1;
      if (target < 0 || target >= rawChapters.length) continue;
      rawChapters[target].blocks.insertAll(0, chapter.blocks);
      mergedAliases[chapter.path] = rawChapters[target].path;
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

    final aliases = <String, int>{};
    for (final entry in mergedAliases.entries) {
      final index = chapters.indexWhere((ch) => ch.href == entry.value);
      if (index >= 0) aliases[entry.key] = index;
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
      aliases: aliases,
    );
  }

  List<EpubBlock> _extractBlocks(
    String raw,
    String chapterPath,
    Uint8List? Function(String) readBytes,
    Map<String, Map<String, String>> css,
  ) {
    final doc = _tryParse(raw);
    if (doc == null) return _fallbackBlocks(raw);
    final bodies = doc.findAllElements('body').toList();
    final body = bodies.isEmpty ? doc.rootElement : bodies.first;
    final out = <EpubBlock>[];
    _walk(body, chapterPath, readBytes, out, css);
    return out;
  }

  void _walk(
    XmlElement node,
    String chapterPath,
    Uint8List? Function(String) readBytes,
    List<EpubBlock> out,
    Map<String, Map<String, String>> css,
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
          final size = _imageSize(data);
          out.add(
            EpubBlock(
              type: EpubBlockType.image,
              imageHref: resolved,
              imageWidth: size.width,
              imageHeight: size.height,
              centered: true,
            ),
          );
        }
        continue;
      }
      if (tag == 'table') {
        for (final row in child.findAllElements('tr')) {
          final cells = <List<EpubInline>>[];
          for (final cell in row.children.whereType<XmlElement>()) {
            final name = cell.name.local.toLowerCase();
            if (name != 'td' && name != 'th') continue;
            final runs = <EpubInline>[];
            _collectInlines(cell, runs, css);
            cells.add(runs);
          }
          if (cells.isEmpty) continue;
          out.add(
            EpubBlock(
              type: EpubBlockType.tableRow,
              text: cells
                  .map((runs) => runs.map((r) => r.text).join().trim())
                  .join('  '),
              cells: cells,
            ),
          );
        }
        continue;
      }
      if (tag == 'p') {
        _appendImages(child, chapterPath, readBytes, out);
        if (_hasText(child)) {
          out.add(_block(EpubBlockType.paragraph, child, css));
        }
        continue;
      }
      if (RegExp(r'^h[1-6]$').hasMatch(tag)) {
        out.add(
          _block(
            EpubBlockType.heading,
            child,
            css,
            level: int.parse(tag.substring(1)),
          ),
        );
        continue;
      }
      if (tag == 'blockquote') {
        _appendImages(child, chapterPath, readBytes, out);
        if (_hasText(child)) out.add(_block(EpubBlockType.quote, child, css));
        continue;
      }
      if (tag == 'li') {
        out.add(_block(EpubBlockType.listItem, child, css));
        continue;
      }
      if (tag == 'pre') {
        _appendImages(child, chapterPath, readBytes, out);
        if (_hasText(child)) out.add(_block(EpubBlockType.pre, child, css));
        continue;
      }
      final before = out.length;
      _walk(child, chapterPath, readBytes, out, css);
      if (out.length == before) {
        final text = _text(child);
        if (text.trim().isNotEmpty) {
          out.add(_block(EpubBlockType.paragraph, child, css));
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
      final resolvedSrc = _resolve(_dirName(chapterPath), src);
      final data = readBytes(resolvedSrc);
      if (data != null && data.isNotEmpty) {
        final size = _imageSize(data);
        out.add(
          EpubBlock(
            type: EpubBlockType.image,
            imageHref: resolvedSrc,
            imageWidth: size.width,
            imageHeight: size.height,
            centered: true,
          ),
        );
      }
    }
    for (final img in element.findAllElements('image')) {
      final src = img.getAttribute('xlink:href') ?? img.getAttribute('href');
      if (src == null || src.isEmpty) continue;
      final resolvedSrc = _resolve(_dirName(chapterPath), src);
      final data = readBytes(resolvedSrc);
      if (data != null && data.isNotEmpty) {
        final size = _imageSize(data);
        out.add(
          EpubBlock(
            type: EpubBlockType.image,
            imageHref: resolvedSrc,
            imageWidth: size.width,
            imageHeight: size.height,
          ),
        );
      }
    }
  }

  bool _hasText(XmlElement element) {
    final inlines = <EpubInline>[];
    _collectInlines(element, inlines, const {});
    return inlines.map((i) => i.text).join().trim().isNotEmpty;
  }

  EpubBlock _block(
    EpubBlockType type,
    XmlElement element,
    Map<String, Map<String, String>> css, {
    int level = 0,
  }) {
    final inlines = <EpubInline>[];
    _collectInlines(element, inlines, css);
    final text = inlines.map((i) => i.text).join().trim();
    final style = _styleOf(element, css);
    final align = (style['text-align'] ?? element.getAttribute('align') ?? '')
        .toLowerCase();
    final indent = style['text-indent'];
    final margin = style['margin'] ?? style['margin-top'];
    final fontSize = style['font-size'];
    return EpubBlock(
      type: type,
      text: text,
      level: level,
      inlines: inlines,
      anchor: element.getAttribute('id'),
      centered: align == 'center',
      align: align.isEmpty ? null : align,
      indentEm: _toEm(indent),
      marginTopEm: _toEm(margin?.split(' ').first),
      fontScale: _fontScale(fontSize),
      lineHeight: _lineHeight(style['line-height']),
      fontFamily: _fontFamily(style['font-family']),
      colorValue: _colorValue(style['color']),
    );
  }

  void _collectInlines(
    XmlNode node,
    List<EpubInline> out,
    Map<String, Map<String, String>> css, {
    bool bold = false,
    bool italic = false,
    bool underline = false,
    double scale = 1,
  }) {
    for (final child in node.children) {
      if (child is XmlText) {
        out.add(
          EpubInline(
            text: child.value,
            bold: bold,
            italic: italic,
            underline: underline,
            fontScale: scale,
          ),
        );
      } else if (child is XmlElement) {
        final tag = child.name.local.toLowerCase();
        if (tag == 'br') {
          out.add(const EpubInline(text: ' '));
          continue;
        }
        if (tag == 'img' || tag == 'image') continue;
        final style = _styleOf(child, css);
        final weight = style['font-weight'] ?? '';
        final decoration = style['text-decoration'] ?? '';
        final childBold = bold ||
            tag == 'b' ||
            tag == 'strong' ||
            weight == 'bold' ||
            (int.tryParse(weight) ?? 400) >= 600;
        final childItalic =
            italic || tag == 'i' || tag == 'em' || style['font-style'] == 'italic';
        final childUnderline = underline ||
            tag == 'u' ||
            decoration.contains('underline');
        final childScale = scale * _fontScale(style['font-size']);
        final before = out.length;
        _collectInlines(
          child,
          out,
          css,
          bold: childBold,
          italic: childItalic,
          underline: childUnderline,
          scale: childScale,
        );
        final href = child.getAttribute('href');
        if (href != null) {
          for (var i = before; i < out.length; i++) {
            final run = out[i];
            out[i] = EpubInline(
              text: run.text,
              href: href,
              bold: run.bold,
              italic: run.italic,
              underline: run.underline,
              fontScale: run.fontScale,
            );
          }
        }
      }
    }
  }

  double? _lineHeight(String? raw) {
    if (raw == null) return null;
    final value = raw.trim().toLowerCase();
    if (value.endsWith('em')) return _toEm(value);
    if (value.endsWith('%')) {
      return (double.tryParse(value.replaceAll('%', '')) ?? 0) / 100;
    }
    if (value.endsWith('px') || value.endsWith('pt')) {
      return _toEm(value) / 1.0;
    }
    final parsed = double.tryParse(value);
    if (parsed == null) return null;
    return parsed > 5 ? parsed / 16 : parsed;
  }

  String? _fontFamily(String? raw) {
    if (raw == null) return null;
    var value = raw.split(',').first.trim().toLowerCase();
    value = value.replaceAll('"', '').replaceAll("'", '');
    if (value.isEmpty ||
        value == 'serif' ||
        value == 'sans-serif' ||
        value == 'inherit' ||
        value == 'initial') {
      return null;
    }
    if (value == 'monospace') return 'monospace';
    return value;
  }

  int? _colorValue(String? raw) {
    if (raw == null) return null;
    final value = raw.trim().toLowerCase();
    if (value.isEmpty || value == 'inherit' || value == 'initial') return null;
    if (value.startsWith('#')) {
      var hex = value.substring(1);
      if (hex.length == 3) {
        hex = hex.split('').map((c) => '$c$c').join();
      }
      if (hex.length == 6) return 0xFF000000 | int.parse(hex, radix: 16);
      if (hex.length == 8) return int.parse(hex, radix: 16);
      return null;
    }
    final rgb = RegExp(r'rgba?\(([^)]+)\)').firstMatch(value);
    if (rgb != null) {
      final parts = rgb.group(1)!.split(',').map((v) => v.trim()).toList();
      if (parts.length >= 3) {
        final r = int.tryParse(parts[0]);
        final g = int.tryParse(parts[1]);
        final b = int.tryParse(parts[2]);
        if (r != null && g != null && b != null) {
          return 0xFF000000 | (r << 16) | (g << 8) | b;
        }
      }
    }
    const named = <String, int>{
      'black': 0xFF000000,
      'white': 0xFFFFFFFF,
      'gray': 0xFF808080,
      'grey': 0xFF808080,
      'red': 0xFFFF0000,
      'green': 0xFF008000,
      'blue': 0xFF0000FF,
      'silver': 0xFFC0C0C0,
      'maroon': 0xFF800000,
      'navy': 0xFF000080,
    };
    return named[value];
  }

  void _loadCss(String raw, Map<String, Map<String, String>> rules) {
    final cleaned = raw
        .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), ' ')
        .replaceAll(RegExp(r'@[^{}]+\{[^{}]*\}'), ' ');
    for (final match in RegExp(r'([^{}]+)\{([^{}]*)\}').allMatches(cleaned)) {
      final selectors = match.group(1)!;
      final declarations = _parseDeclarations(match.group(2)!);
      if (declarations.isEmpty) continue;
      for (final rawSelector in selectors.split(',')) {
        final selector = rawSelector.trim();
        if (selector.isEmpty || selector.startsWith('@')) continue;
        rules.putIfAbsent(selector, () => {}).addAll(declarations);
      }
    }
  }

  Map<String, String> _parseDeclarations(String raw) {
    final out = <String, String>{};
    for (final part in raw.split(';')) {
      final index = part.indexOf(':');
      if (index <= 0) continue;
      final key = part.substring(0, index).trim().toLowerCase();
      final value = part.substring(index + 1).trim().toLowerCase();
      if (key.isNotEmpty && value.isNotEmpty) out[key] = value;
    }
    return out;
  }

  Map<String, String> _styleOf(
    XmlElement element,
    Map<String, Map<String, String>> css,
  ) {
    final out = <String, String>{};
    void apply(String selector) {
      final rule = css[selector];
      if (rule != null) out.addAll(rule);
    }

    final tag = element.name.local.toLowerCase();
    apply(tag);
    final classes = (element.getAttribute('class') ?? '')
        .split(RegExp(r'\s+'))
        .where((value) => value.isNotEmpty);
    for (final klass in classes) {
      apply('.$klass');
      apply('$tag.$klass');
    }
    final id = element.getAttribute('id');
    if (id != null && id.isNotEmpty) apply('#$id');
    final inline = element.getAttribute('style');
    if (inline != null) out.addAll(_parseDeclarations(inline));
    return out;
  }

  double _toEm(String? raw) {
    if (raw == null) return 0;
    final value = raw.trim().toLowerCase();
    if (value.isEmpty) return 0;
    if (value.endsWith('em')) return double.tryParse(value.substring(0, value.length - 2)) ?? 0;
    if (value.endsWith('rem')) return double.tryParse(value.substring(0, value.length - 3)) ?? 0;
    if (value.endsWith('px')) return (double.tryParse(value.substring(0, value.length - 2)) ?? 0) / 16;
    if (value.endsWith('pt')) return (double.tryParse(value.substring(0, value.length - 2)) ?? 0) / 12;
    return double.tryParse(value) ?? 0;
  }

  double _fontScale(String? raw) {
    if (raw == null) return 1;
    final value = raw.trim().toLowerCase();
    if (value.endsWith('em')) return double.tryParse(value.substring(0, value.length - 2)) ?? 1;
    if (value.endsWith('%')) return (double.tryParse(value.substring(0, value.length - 1)) ?? 100) / 100;
    if (value.endsWith('pt')) return (double.tryParse(value.substring(0, value.length - 2)) ?? 12) / 12;
    if (value.endsWith('px')) return (double.tryParse(value.substring(0, value.length - 2)) ?? 16) / 16;
    return 1;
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

  ({int width, int height}) _imageSize(Uint8List bytes) {
    try {
      if (bytes.length > 24 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47) {
        final w = (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
        final h = (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23];
        return (width: w, height: h);
      }
      if (bytes.length > 10 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
        var i = 2;
        while (i + 9 < bytes.length) {
          if (bytes[i] != 0xFF) { i++; continue; }
          final marker = bytes[i + 1];
          final len = (bytes[i + 2] << 8) | bytes[i + 3];
          if (marker >= 0xC0 && marker <= 0xC3) {
            final h = (bytes[i + 5] << 8) | bytes[i + 6];
            final w = (bytes[i + 7] << 8) | bytes[i + 8];
            return (width: w, height: h);
          }
          i += 2 + len;
        }
      }
    } catch (_) {}
    return (width: 0, height: 0);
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


/// 按需读取 EPUB 内图片，LRU 缓存最近使用的少量图片，避免整本图片常驻内存。
class EpubImageSource {
  EpubImageSource(this._archive);

  factory EpubImageSource.fromBytes(List<int> bytes) =>
      EpubImageSource(ZipDecoder().decodeBytes(bytes));

  final Archive _archive;
  final Map<String, Uint8List?> _cache = <String, Uint8List?>{};
  final List<String> _order = <String>[];
  static const int _maxEntries = 8;

  Uint8List? read(String? path) {
    if (path == null || path.isEmpty) return null;
    if (_cache.containsKey(path)) {
      _order
        ..remove(path)
        ..add(path);
      return _cache[path];
    }
    Uint8List? bytes;
    final entry = _archive.findFile(path);
    if (entry != null) {
      try {
        bytes = Uint8List.fromList(entry.content);
      } catch (_) {
        bytes = null;
      }
    }
    _cache[path] = bytes;
    _order.add(path);
    while (_order.length > _maxEntries) {
      _cache.remove(_order.removeAt(0));
    }
    return bytes;
  }
}
