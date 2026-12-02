import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../domain/reader/epub_document.dart';

/// Parses an EPUB into plain chapters/paragraphs for the custom renderer.
///
/// Only text content is extracted; the original EPUB file is never modified.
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

    final container = _tryParse(readText('META-INF/container.xml'));
    if (container == null) throw const FormatException('缺少 container.xml');
    final rootfile = container.findAllElements('rootfile').firstOrNull;
    final opfPath = rootfile?.getAttribute('full-path');
    if (opfPath == null || opfPath.isEmpty) {
      throw const FormatException('缺少 OPF 路径');
    }
    final opf = _tryParse(readText(opfPath));
    if (opf == null) throw const FormatException('无法解析 OPF');
    final baseDir = _dirName(opfPath);

    final manifest = <String, String>{};
    for (final item in opf.findAllElements('item')) {
      final id = item.getAttribute('id');
      final href = item.getAttribute('href');
      if (id != null && href != null) {
        manifest[id] = _resolve(baseDir, href);
      }
    }

    var title = '';
    var author = '';
    for (final node in opf.findAllElements('title').take(1)) {
      title = _text(node);
    }
    for (final node in opf.findAllElements('creator').take(1)) {
      author = _text(node);
    }

    final chapters = <EpubChapter>[];
    final spine = opf.findAllElements('itemref').toList();
    for (var i = 0; i < spine.length; i++) {
      final idref = spine[i].getAttribute('idref');
      final href = idref == null ? null : manifest[idref];
      if (href == null) continue;
      final raw = readText(href);
      if (raw.isEmpty) continue;
      final paragraphs = _extractParagraphs(raw);
      if (paragraphs.isEmpty) continue;
      chapters.add(
        EpubChapter(
          index: chapters.length,
          href: href,
          title: _chapterTitle(raw, chapters.length + 1),
          paragraphs: paragraphs,
        ),
      );
    }

    return EpubDocument(
      title: title.isEmpty ? '未命名' : title,
      author: author,
      chapters: chapters,
    );
  }

  XmlDocument? _tryParse(String raw) {
    if (raw.isEmpty) return null;
    try {
      return XmlDocument.parse(raw);
    } catch (_) {
      return null;
    }
  }

  List<String> _extractParagraphs(String raw) {
    final doc = _tryParse(raw);
    if (doc == null) return _fallbackParagraphs(raw);
    final bodies = doc.findAllElements('body').toList();
    final body = bodies.isEmpty ? doc.rootElement : bodies.first;
    final out = <String>[];
    _walk(body, out);
    return out;
  }

  void _walk(XmlElement node, List<String> out) {
    for (final child in node.children.whereType<XmlElement>()) {
      final tag = child.name.local.toLowerCase();
      if (tag == 'script' || tag == 'style' || tag == 'img') continue;
      if (const {'p', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'blockquote', 'li'}
          .contains(tag)) {
        final text = _text(child);
        if (text.isNotEmpty) out.add(text);
        continue;
      }
      _walk(child, out);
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

  List<String> _fallbackParagraphs(String raw) {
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
        .toList();
  }

  String _chapterTitle(String raw, int fallback) {
    final doc = _tryParse(raw);
    if (doc != null) {
      for (final tag in const ['h1', 'h2', 'h3', 'title']) {
        final nodes = doc.findAllElements(tag).toList();
        if (nodes.isNotEmpty) {
          final text = _text(nodes.first);
          if (text.isNotEmpty) return text;
        }
      }
    }
    return '第 $fallback 章';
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
