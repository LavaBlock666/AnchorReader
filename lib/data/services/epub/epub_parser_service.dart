import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../../../domain/reader/epub/epub_document.dart';
import '../../../domain/reader/navigation/scroll_chapter_progress.dart';

final RegExp _epubInvisibleCharsRegex = RegExp(
  r'(?![\n\r\t])[\p{Cc}\p{Cf}\u007F-\u009F\u00AD\u034F\u061C\u115F\u1160\u180E\u200B-\u200F\u202A-\u202E\u2060-\u206F\u2800\u3164\uFE00-\uFE0F\uFEFF\uFFA0\uFFFC\uFFFD]',
  unicode: true,
);
final RegExp _epubUnicodeSpacesRegex = RegExp(
  r'[\p{Z}\u00A0\u1680\u2000-\u200A\u2028\u2029\u202F\u205F\u3000\u000B\u000C]',
  unicode: true,
);
final RegExp _epubPrivateOrUnusualSymbolRegex = RegExp(
  r'[\p{Co}\p{Cs}]|[^\p{L}\p{M}\p{N}\p{P}\n\r\t $€£¥%°×÷±+=<>~|^©®™§¶†‡•·…—–]',
  unicode: true,
);

/// Sanitizes EPUB extracted text by normalizing Unicode spaces to regular ASCII
/// space `' '`, stripping invisible/control/directional/replacement characters
/// and stray non-editorial symbols, and collapsing whitespace when
/// [preserveWhitespace] is false.
String sanitizeEpubText(
  String raw, {
  required bool preserveWhitespace,
}) {
  if (raw.isEmpty) return '';
  var cleaned = raw
      .replaceAll('\r\n', preserveWhitespace ? '\n' : ' ')
      .replaceAll('\r', preserveWhitespace ? '\n' : ' ')
      .replaceAll('\n', preserveWhitespace ? '\n' : ' ')
      .replaceAll('\t', preserveWhitespace ? '\t' : ' ')
      .replaceAll('\u2028', preserveWhitespace ? '\n' : ' ')
      .replaceAll('\u2029', preserveWhitespace ? '\n' : ' ')
      .replaceAll(_epubUnicodeSpacesRegex, ' ')
      .replaceAll(_epubInvisibleCharsRegex, '')
      .replaceAll(_epubPrivateOrUnusualSymbolRegex, '');
  if (preserveWhitespace) {
    return cleaned;
  }
  return cleaned.replaceAll(RegExp(r' +'), ' ');
}

/// Sanitizes and coalesces a list of [EpubInline] runs, unifying boundary spaces
/// and propagating identical surrounding styles onto isolated whitespace-only runs.
List<EpubInline> normalizeAndCoalesceEpubInlines(
  List<EpubInline> raw, {
  required bool preserveWhitespace,
}) {
  final out = <EpubInline>[
    for (final run in raw)
      if (run.text.isNotEmpty)
        EpubInline(
          text: sanitizeEpubText(
            run.text,
            preserveWhitespace: preserveWhitespace,
          ),
          href: run.href,
          bold: run.bold,
          italic: run.italic,
          underline: run.underline,
          fontScale: run.fontScale,
          isFirstLetter: run.isFirstLetter,
          firstLetterBold: run.firstLetterBold,
          firstLetterScale: run.firstLetterScale,
        ),
  ]..removeWhere((r) => r.text.isEmpty);
  _coalesceInlineListInPlace(out, preserveWhitespace: preserveWhitespace);
  return out;
}

void _coalesceInlineListInPlace(
  List<EpubInline> inlines, {
  required bool preserveWhitespace,
}) {
  if (preserveWhitespace || inlines.isEmpty) return;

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

  for (var i = 1; i < inlines.length; i++) {
    final prev = inlines[i - 1];
    final cur = inlines[i];
    if (prev.text.endsWith(' ') && cur.text.startsWith(' ')) {
      final stripped = cur.text.replaceFirst(RegExp(r'^ +'), '');
      if (stripped.isEmpty) {
        inlines.removeAt(i);
        i--;
        continue;
      }
      inlines[i] = EpubInline(
        text: stripped,
        href: cur.href,
        bold: cur.bold,
        italic: cur.italic,
        underline: cur.underline,
        fontScale: cur.fontScale,
        isFirstLetter: cur.isFirstLetter,
        firstLetterBold: cur.firstLetterBold,
        firstLetterScale: cur.firstLetterScale,
      );
    }
  }

  for (var i = 1; i + 1 < inlines.length; i++) {
    final mid = inlines[i];
    if (mid.text.trim().isNotEmpty ||
        mid.isFirstLetter ||
        mid.href != null ||
        mid.bold ||
        mid.italic ||
        mid.underline) {
      continue;
    }
    final prev = inlines[i - 1];
    final next = inlines[i + 1];
    if (!prev.isFirstLetter &&
        !next.isFirstLetter &&
        prev.bold == next.bold &&
        prev.italic == next.italic &&
        prev.underline == next.underline &&
        prev.fontScale == next.fontScale &&
        prev.href == next.href &&
        (prev.bold || prev.italic || prev.underline)) {
      inlines[i] = EpubInline(
        text: mid.text,
        href: prev.href,
        bold: prev.bold,
        italic: prev.italic,
        underline: prev.underline,
        fontScale: prev.fontScale,
      );
    }
  }

  for (var i = 1; i < inlines.length; i++) {
    final prev = inlines[i - 1];
    final cur = inlines[i];
    if (!prev.isFirstLetter &&
        !cur.isFirstLetter &&
        prev.bold == cur.bold &&
        prev.italic == cur.italic &&
        prev.underline == cur.underline &&
        prev.fontScale == cur.fontScale &&
        prev.href == cur.href) {
      inlines[i - 1] = EpubInline(
        text: prev.text + cur.text,
        href: prev.href,
        bold: prev.bold,
        italic: prev.italic,
        underline: prev.underline,
        fontScale: prev.fontScale,
      );
      inlines.removeAt(i);
      i--;
    }
  }
}

class EpubMetadata {
  const EpubMetadata({required this.title, required this.author});

  final String title;
  final String author;
}

class EpubExtractedImage {
  const EpubExtractedImage({
    required this.path,
    required this.bytes,
    required this.width,
    required this.height,
    this.isCoverHint = false,
  });

  final String path;
  final Uint8List bytes;
  final int width;
  final int height;
  final bool isCoverHint;

  String get extension {
    final dot = path.lastIndexOf('.');
    if (dot >= 0 && dot < path.length - 1) {
      final ext = path.substring(dot + 1).toLowerCase();
      if (const {'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp'}.contains(ext)) {
        return ext == 'jpeg' ? 'jpg' : ext;
      }
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return 'gif';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46) {
      return 'webp';
    }
    return 'jpg';
  }
}

/// Parses an EPUB into rich blocks (text, headings, quotes, lists, images)
/// plus a table of contents. The source EPUB is only read, never modified.
class EpubParserService {
  const EpubParserService();

  static String _decodePath(String path) {
    try {
      return Uri.decodeFull(path);
    } catch (_) {
      return path;
    }
  }

  static Map<String, ArchiveFile> _indexArchive(Archive archive) {
    final files = <String, ArchiveFile>{};
    for (final f in archive.files) {
      files[f.name] = f;
      final decoded = _decodePath(f.name);
      files.putIfAbsent(decoded, () => f);
    }
    return files;
  }

  static EpubMetadata _extractMetadataFromOpf(XmlDocument opf) {
    final mainTitleIds = <String>{};
    final authorCreatorIds = <String>{};
    for (final meta in opf.findAllElements('meta')) {
      final prop = (meta.getAttribute('property') ?? '').trim().toLowerCase();
      final refines = (meta.getAttribute('refines') ?? '').trim();
      final val = meta.innerText.trim().toLowerCase();
      if (refines.startsWith('#') && refines.length > 1) {
        final targetId = refines.substring(1);
        if (prop == 'title-type' && val == 'main') {
          mainTitleIds.add(targetId);
        } else if (prop == 'role' && val == 'aut') {
          authorCreatorIds.add(targetId);
        }
      }
    }

    var fallbackTitle = '';
    var mainTitle = '';
    final explicitAuthors = <String>[];
    final allCreators = <String>[];
    final seenExplicit = <String>{};
    final seenAll = <String>{};

    for (final element in opf.descendants.whereType<XmlElement>()) {
      final local = element.name.local.toLowerCase();
      if (local == 'title') {
        final text = _extractFlatText(element);
        if (text.isEmpty) continue;
        if (fallbackTitle.isEmpty) fallbackTitle = text;
        final id = element.getAttribute('id');
        if (id != null && mainTitleIds.contains(id) && mainTitle.isEmpty) {
          mainTitle = text;
        }
      } else if (local == 'creator') {
        final text = _extractFlatText(element);
        if (text.isEmpty) continue;
        final id = element.getAttribute('id');
        final role = (element.getAttribute('opf:role') ??
                element.getAttribute('role') ??
                '')
            .trim()
            .toLowerCase();
        final isAut = role == 'aut' || (id != null && authorCreatorIds.contains(id));
        if (isAut && seenExplicit.add(text)) {
          explicitAuthors.add(text);
        }
        if (seenAll.add(text)) {
          allCreators.add(text);
        }
      }
    }

    final title = mainTitle.isNotEmpty ? mainTitle : fallbackTitle;
    final authors = explicitAuthors.isNotEmpty ? explicitAuthors : allCreators;
    return EpubMetadata(title: title, author: authors.join(' / '));
  }

  static String _extractFlatText(XmlNode node) {
    final buffer = StringBuffer();
    for (final child in node.children) {
      if (child is XmlText) {
        buffer.write(child.value);
      } else if (child is XmlElement) {
        if (child.name.local == 'br') {
          buffer.write(' ');
        } else {
          buffer.write(_extractFlatText(child));
        }
      }
    }
    return buffer.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Fast OPF-only metadata extraction for book import and silent shelf backfill.
  static EpubMetadata parseMetadataBytes(List<int> bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final files = _indexArchive(archive);
      String readText(String path) {
        final entry = files[path] ?? files[_decodePath(path)];
        if (entry == null) return '';
        try {
          return utf8.decode(entry.content, allowMalformed: true);
        } catch (_) {
          return '';
        }
      }

      final containerRaw = readText('META-INF/container.xml');
      if (containerRaw.isEmpty) {
        return const EpubMetadata(title: '', author: '');
      }
      final container = XmlDocument.parse(containerRaw);
      final opfPath = container
          .findAllElements('rootfile')
          .firstOrNull
          ?.getAttribute('full-path');
      if (opfPath == null || opfPath.isEmpty) {
        return const EpubMetadata(title: '', author: '');
      }
      final opfRaw = readText(opfPath);
      if (opfRaw.isEmpty) return const EpubMetadata(title: '', author: '');
      return _extractMetadataFromOpf(XmlDocument.parse(opfRaw));
    } catch (_) {
      return const EpubMetadata(title: '', author: '');
    }
  }

  /// Extracts default cover bytes (OPF cover hint -> first valid spine image -> manifest raster image).
  static EpubExtractedImage? extractDefaultCoverBytes(List<int> epubBytes) {
    final images = _collectEpubRasterImages(epubBytes);
    if (images.isEmpty) return null;
    for (final img in images) {
      if (img.isCoverHint) return img;
    }
    for (final img in images) {
      if (math.max(img.width, img.height) >= 32 ||
          (img.width == 0 && img.height == 0)) {
        return img;
      }
    }
    return images.first;
  }

  /// Lists all deduplicated raster images in an EPUB in reading order.
  static List<EpubExtractedImage> listImagesFromBytes(List<int> epubBytes) {
    return _collectEpubRasterImages(epubBytes);
  }

  static List<EpubExtractedImage> _collectEpubRasterImages(
    List<int> epubBytes,
  ) {
    try {
      final archive = ZipDecoder().decodeBytes(epubBytes);
      final files = _indexArchive(archive);
      final lowerFiles = <String, ArchiveFile>{
        for (final entry in files.entries) entry.key.toLowerCase(): entry.value,
      };

      ArchiveFile? findEntry(String path) =>
          files[path] ??
          files[_decodePath(path)] ??
          lowerFiles[path.toLowerCase()] ??
          lowerFiles[_decodePath(path).toLowerCase()];

      String readText(String path) {
        final entry = findEntry(path);
        if (entry == null) return '';
        try {
          return utf8.decode(entry.content, allowMalformed: true);
        } catch (_) {
          return '';
        }
      }

      Uint8List? readBytes(String path) {
        final entry = findEntry(path);
        if (entry == null) return null;
        try {
          return Uint8List.fromList(entry.content);
        } catch (_) {
          return null;
        }
      }

      final containerRaw = readText('META-INF/container.xml');
      if (containerRaw.isEmpty) return const <EpubExtractedImage>[];
      final container = XmlDocument.parse(containerRaw);
      final opfPath = container
          .findAllElements('rootfile')
          .firstOrNull
          ?.getAttribute('full-path');
      if (opfPath == null || opfPath.isEmpty) {
        return const <EpubExtractedImage>[];
      }
      final opfRaw = readText(opfPath);
      if (opfRaw.isEmpty) return const <EpubExtractedImage>[];
      final opf = XmlDocument.parse(opfRaw);
      final baseDir = _dirNameStatic(opfPath);

      final manifest = <String, _ManifestItem>{};
      final manifestByLowerPath = <String, _ManifestItem>{};
      String? coverImageHintPath;
      final coverMetaIds = <String>{};
      for (final meta in opf.findAllElements('meta')) {
        if ((meta.getAttribute('name') ?? '').trim().toLowerCase() == 'cover') {
          final contentId = (meta.getAttribute('content') ?? '').trim();
          if (contentId.isNotEmpty) coverMetaIds.add(contentId);
        }
      }

      for (final item in opf.findAllElements('item')) {
        final id = item.getAttribute('id') ?? '';
        final href = item.getAttribute('href');
        if (href == null || href.isEmpty) continue;
        final resolved = _resolveStatic(baseDir, _decodePath(href));
        final props = (item.getAttribute('properties') ?? '').toLowerCase();
        final media = (item.getAttribute('media-type') ?? '').toLowerCase();
        final entry = _ManifestItem(resolved, media);
        if (id.isNotEmpty) manifest[id] = entry;
        manifestByLowerPath[resolved.toLowerCase()] = entry;
        if (coverImageHintPath == null &&
            (props.split(RegExp(r'\s+')).contains('cover-image') ||
                (id.isNotEmpty && coverMetaIds.contains(id)))) {
          coverImageHintPath = resolved;
        }
      }

      List<String> extractImageRefsFromHtml(String htmlPath, String htmlRaw) {
        final refs = <String>[];
        final dir = _dirNameStatic(htmlPath);
        try {
          final doc = XmlDocument.parse(htmlRaw);
          for (final img in doc.findAllElements('img')) {
            final src = img.getAttribute('src');
            if (src != null && src.isNotEmpty) {
              refs.add(_resolveStatic(dir, _decodePath(src)));
            }
          }
          for (final img in doc.findAllElements('image')) {
            final src = img.getAttribute('xlink:href') ?? img.getAttribute('href');
            if (src != null && src.isNotEmpty) {
              refs.add(_resolveStatic(dir, _decodePath(src)));
            }
          }
        } catch (_) {
          final regex = RegExp(
            r'''(?:src|xlink:href|href)\s*=\s*["']([^"']+\.(?:jpe?g|png|gif|webp|bmp))["']''',
            caseSensitive: false,
          );
          for (final m in regex.allMatches(htmlRaw)) {
            final src = m.group(1);
            if (src != null && src.isNotEmpty) {
              refs.add(_resolveStatic(dir, _decodePath(src)));
            }
          }
        }
        return refs;
      }

      if (coverImageHintPath == null) {
        for (final reference in opf.findAllElements('reference')) {
          final type = (reference.getAttribute('type') ?? '').trim().toLowerCase();
          final href = reference.getAttribute('href');
          if (type != 'cover' || href == null || href.isEmpty) continue;
          final rawHref = href.split('#').first;
          final resolved = _resolveStatic(baseDir, _decodePath(rawHref));
          final media = manifestByLowerPath[resolved.toLowerCase()]?.mediaType ?? '';
          final bytes = readBytes(resolved);
          if (bytes != null && _isSupportedRasterImage(resolved, media, bytes)) {
            coverImageHintPath = resolved;
            break;
          }
          final html = readText(resolved);
          if (html.isNotEmpty) {
            final refs = extractImageRefsFromHtml(resolved, html);
            for (final ref in refs) {
              final refBytes = readBytes(ref);
              final refMedia = manifestByLowerPath[ref.toLowerCase()]?.mediaType ?? '';
              if (refBytes != null &&
                  _isSupportedRasterImage(ref, refMedia, refBytes)) {
                coverImageHintPath = ref;
                break;
              }
            }
          }
          if (coverImageHintPath != null) break;
        }
      }

      final out = <EpubExtractedImage>[];
      final seenPaths = <String>{};

      void tryAddImage(String resolvedPath, {bool isCoverHint = false}) {
        final key = resolvedPath.toLowerCase();
        if (!seenPaths.add(key)) return;
        final bytes = readBytes(resolvedPath);
        if (bytes == null || bytes.isEmpty) return;
        final media = manifestByLowerPath[key]?.mediaType ?? '';
        if (!_isSupportedRasterImage(resolvedPath, media, bytes)) return;
        final size = parseImageSize(bytes);
        out.add(
          EpubExtractedImage(
            path: resolvedPath,
            bytes: bytes,
            width: size.width,
            height: size.height,
            isCoverHint: isCoverHint,
          ),
        );
      }

      if (coverImageHintPath != null) {
        tryAddImage(coverImageHintPath, isCoverHint: true);
      }

      for (final itemref in opf.findAllElements('itemref')) {
        final idref = itemref.getAttribute('idref');
        if (idref == null) continue;
        final item = manifest[idref];
        if (item == null) continue;
        if (item.mediaType.startsWith('image/')) {
          tryAddImage(item.path);
          continue;
        }
        final html = readText(item.path);
        if (html.isEmpty) continue;
        for (final ref in extractImageRefsFromHtml(item.path, html)) {
          tryAddImage(ref);
        }
      }

      for (final item in manifest.values) {
        if (item.mediaType.startsWith('image/') ||
            _hasRasterExtension(item.path)) {
          tryAddImage(item.path);
        }
      }

      return out;
    } catch (_) {
      return const <EpubExtractedImage>[];
    }
  }

  static bool _hasRasterExtension(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.bmp');
  }

  static bool _isSupportedRasterImage(
    String path,
    String mediaType,
    Uint8List bytes,
  ) {
    final lowerPath = path.toLowerCase();
    final lowerMedia = mediaType.toLowerCase();
    if (lowerMedia.contains('svg') ||
        lowerPath.endsWith('.svg') ||
        lowerPath.endsWith('.svgz')) {
      return false;
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return true;
    }
    if (bytes.length >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
      return true;
    }
    if (bytes.length >= 6 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x38 &&
        (bytes[4] == 0x37 || bytes[4] == 0x39) &&
        bytes[5] == 0x61) {
      return true;
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return true;
    }
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return true;
    }
    return lowerMedia.startsWith('image/') || _hasRasterExtension(lowerPath);
  }

  static String _dirNameStatic(String path) {
    final index = path.lastIndexOf('/');
    return index <= 0 ? '' : path.substring(0, index);
  }

  static String _resolveStatic(String base, String href) {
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

  Future<EpubDocument> parseFile(File file) async {
    final bytes = await file.readAsBytes();
    return parseBytes(bytes);
  }

  Future<EpubDocument> parseFileInIsolate(String filePath) {
    return Isolate.run(() {
      final bytes = File(filePath).readAsBytesSync();
      return const EpubParserService()._parseBytesSync(bytes);
    });
  }

  Future<({EpubDocument document, Uint8List bytes})> parseFileWithBytesInIsolate(
    String filePath,
  ) {
    return Isolate.run(() {
      final bytes = File(filePath).readAsBytesSync();
      final doc = const EpubParserService()._parseBytesSync(bytes);
      return (document: doc, bytes: bytes);
    });
  }

  Future<EpubDocument> parseBytesInIsolate(Uint8List bytes) {
    return Isolate.run(() => const EpubParserService()._parseBytesSync(bytes));
  }

  Future<EpubDocument> parseBytes(List<int> bytes) async {
    return _parseBytesSync(bytes);
  }

  EpubDocument parseBytesSync(List<int> bytes) => _parseBytesSync(bytes);

  EpubDocument _parseBytesSync(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = _indexArchive(archive);

    String readText(String path) {
      final entry = files[path] ?? files[_decodePath(path)];
      if (entry == null) return '';
      try {
        return utf8.decode(entry.content, allowMalformed: true);
      } catch (_) {
        return '';
      }
    }

    Uint8List? readBytes(String path) {
      final entry = files[path] ?? files[_decodePath(path)];
      if (entry == null) return null;
      try {
        return entry.content;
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
      final resolved = _resolve(baseDir, _decodePath(href));
      final props = item.getAttribute('properties') ?? '';
      final media = item.getAttribute('media-type') ?? '';
      manifest[id] = _ManifestItem(resolved, media);
      if (props.contains('nav')) navPath = resolved;
      if (media.contains('ncx')) ncxPath = resolved;
    }

    final spineEl = opf.findAllElements('spine').firstOrNull;
    final spineTocId = spineEl?.getAttribute('toc');
    if (ncxPath.isEmpty && spineTocId != null) {
      ncxPath = manifest[spineTocId]?.path ?? '';
    }

    final meta = _extractMetadataFromOpf(opf);
    final title = meta.title;
    final author = meta.author;

    final cssRules = <_CssRule>[];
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

    final tocReferencedPaths = <String>{};
    if (navPath.isNotEmpty) {
      tocReferencedPaths.addAll(
        _collectTocReferencedPaths(readText(navPath), navPath, isNav: true),
      );
    } else if (ncxPath.isNotEmpty) {
      tocReferencedPaths.addAll(
        _collectTocReferencedPaths(readText(ncxPath), ncxPath, isNav: false),
      );
    }
    String? coverGuidePath;
    for (final reference in opf.findAllElements('reference')) {
      final refType = (reference.getAttribute('type') ?? '').toLowerCase();
      final refHref = reference.getAttribute('href');
      if (refHref == null || refHref.isEmpty) continue;
      if (refType == 'cover' ||
          refType == 'title-page' ||
          refType == 'titlepage') {
        final hashIdx = refHref.indexOf('#');
        final file = hashIdx >= 0 ? refHref.substring(0, hashIdx) : refHref;
        final resolved = _resolve(baseDir, _decodePath(file));
        tocReferencedPaths.add(resolved);
        tocReferencedPaths.add(_decodePath(resolved));
        if (refType == 'cover') {
          coverGuidePath ??= resolved;
        }
      }
    }

    final mergedAliases = <String, String>{};
    var seenTextChapter = false;
    for (var i = 0; i < rawChapters.length; i++) {
      final chapter = rawChapters[i];
      if (hasText(chapter.blocks)) {
        seenTextChapter = true;
        continue;
      }
      final isTocReferenced =
          tocReferencedPaths.contains(chapter.path) ||
          tocReferencedPaths.contains(_decodePath(chapter.path));
      // Keep front-matter image pages (cover / title page) before the first
      // text chapter when explicitly referenced in TOC/guide; merge all other
      // image-only pages (especially mid-book decorative chapter openers even
      // when TOC points to them) into the adjacent body chapter.
      if (!seenTextChapter && isTocReferenced) {
        continue;
      }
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
      var dest = entry.value;
      final visited = <String>{entry.key};
      while (mergedAliases.containsKey(dest) && visited.add(dest)) {
        dest = mergedAliases[dest]!;
      }
      final index = chapterByPath[dest];
      if (index != null) aliases[entry.key] = index;
    }

    final toc = <EpubTocEntry>[];
    if (navPath.isNotEmpty) {
      _parseNav(readText(navPath), navPath, chapterByPath, aliases, toc);
    }
    if (toc.isEmpty && ncxPath.isNotEmpty) {
      _parseNcx(readText(ncxPath), ncxPath, chapterByPath, aliases, toc);
    }
    final hasExplicitToc = toc.isNotEmpty;
    if (!hasExplicitToc) {
      for (final chapter in chapters) {
        toc.add(EpubTocEntry(title: chapter.title, chapter: chapter.index));
      }
    }

    // Resolve true cover chapter index from OPF <guide type="cover"> or
    // Calibre cover meta/title so broken NCX cover entries (e.g. pointing to a
    // removed cover XHTML inside Title Page) resolve back to the real Cover.
    int? coverChapterIndex;
    if (coverGuidePath != null) {
      final lower = coverGuidePath.toLowerCase();
      coverChapterIndex =
          chapterByPath[coverGuidePath] ??
          aliases[coverGuidePath] ??
          chapterByPath.entries
              .where((e) => e.key.toLowerCase() == lower)
              .map((e) => e.value)
              .firstOrNull ??
          aliases.entries
              .where((e) => e.key.toLowerCase() == lower)
              .map((e) => e.value)
              .firstOrNull;
    }
    coverChapterIndex ??= () {
      for (var i = 0; i < rawChapters.length; i++) {
        if (hasText(rawChapters[i].blocks)) break;
        final rawLower = rawChapters[i].raw.toLowerCase();
        if (rawLower.contains('calibre:cover') ||
            RegExp(r'<title>\s*cover\s*</title>').hasMatch(rawLower)) {
          return i;
        }
      }
      return null;
    }();
    if (coverChapterIndex != null &&
        coverChapterIndex >= 0 &&
        coverChapterIndex < chapters.length) {
      for (var i = 0; i < toc.length; i++) {
        final entry = toc[i];
        final tLower = entry.title.trim().toLowerCase();
        if (tLower != 'cover' && entry.title.trim() != '封面') continue;
        if (entry.chapter == coverChapterIndex) break;
        final anchorMissing =
            entry.anchor != null &&
            !chapters[entry.chapter].blocks.any(
              (b) => b.hasAnchor(entry.anchor!),
            );
        final sharesChapterWithAnotherToc = toc.asMap().entries.any(
          (other) => other.key != i && other.value.chapter == entry.chapter,
        );
        if (anchorMissing || sharesChapterWithAnotherToc) {
          toc[i] = EpubTocEntry(
            title: entry.title,
            chapter: coverChapterIndex,
            anchor: null,
            depth: entry.depth,
          );
        }
        break;
      }
    }
    final collapsed = <EpubTocEntry>[];
    for (final entry in toc) {
      if (collapsed.isNotEmpty &&
          collapsed.last.title == entry.title &&
          collapsed.last.chapter == entry.chapter &&
          collapsed.last.anchor == entry.anchor) {
        continue;
      }
      collapsed.add(entry);
    }
    toc
      ..clear()
      ..addAll(collapsed);

    final rawDoc = EpubDocument(
      title: title.isEmpty ? '未命名' : title,
      author: author,
      chapters: chapters,
      toc: toc,
      aliases: aliases,
    );
    final promotedChapters =
        hasExplicitToc ? promoteTocHeadingBlocks(rawDoc) : chapters;
    return identical(promotedChapters, chapters)
        ? rawDoc
        : EpubDocument(
            title: rawDoc.title,
            author: rawDoc.author,
            chapters: promotedChapters,
            toc: rawDoc.toc,
            aliases: rawDoc.aliases,
          );
  }

  List<EpubBlock> _extractBlocks(
    String raw,
    String chapterPath,
    Uint8List? Function(String) readBytes,
    List<_CssRule> css,
  ) {
    final doc = _tryParse(raw);
    if (doc == null) return _fallbackBlocks(raw);
    final styleTags = doc.findAllElements('style').toList();
    final effectiveCss = styleTags.isEmpty
        ? css
        : <_CssRule>[
            ...css,
            for (final styleEl in styleTags)
              ..._parseCssRules(styleEl.innerText, startOrder: css.length),
          ];
    final cssDefinesIndent = effectiveCss.any(
      (rule) => rule.declarations.containsKey('text-indent'),
    );
    final bodies = doc.findAllElements('body').toList();
    final body = bodies.isEmpty ? doc.rootElement : bodies.first;
    final out = <EpubBlock>[];
    final pendingAnchors = <String>[];
    _collectElementIds(body, pendingAnchors);
    _walk(
      body,
      chapterPath,
      readBytes,
      out,
      effectiveCss,
      pendingAnchors,
      cssDefinesIndent: cssDefinesIndent,
    );
    return out;
  }

  void _collectElementIds(XmlNode node, List<String> into) {
    if (node is! XmlElement) return;
    final id = node.getAttribute('id');
    if (id != null && id.isNotEmpty && !into.contains(id)) {
      into.add(id);
    }
    if (node.name.local.toLowerCase() == 'a') {
      final name = node.getAttribute('name');
      if (name != null && name.isNotEmpty && !into.contains(name)) {
        into.add(name);
      }
    }
  }

  void _collectSubtreeAnchors(XmlElement element, List<String> into) {
    _collectElementIds(element, into);
    for (final desc in element.descendants.whereType<XmlElement>()) {
      _collectElementIds(desc, into);
    }
  }

  EpubBlock _attachPendingAnchors(
    EpubBlock block,
    List<String> pendingAnchors, [
    XmlElement? sourceElement,
  ]) {
    final merged = <String>[];
    void addId(String? value) {
      if (value != null && value.isNotEmpty && !merged.contains(value)) {
        merged.add(value);
      }
    }

    for (final id in pendingAnchors) {
      addId(id);
    }
    pendingAnchors.clear();
    if (sourceElement != null) {
      final sub = <String>[];
      _collectSubtreeAnchors(sourceElement, sub);
      for (final id in sub) {
        addId(id);
      }
    }
    addId(block.anchor);
    for (final id in block.anchors) {
      addId(id);
    }
    if (merged.isEmpty) return block;
    return EpubBlock(
      type: block.type,
      text: block.text,
      inlines: block.inlines,
      level: block.level,
      anchor: merged.first,
      anchors: merged,
      image: block.image,
      imageHref: block.imageHref,
      imageWidth: block.imageWidth,
      imageHeight: block.imageHeight,
      centered: block.centered,
      align: block.align,
      indentEm: block.indentEm,
      hasExplicitIndent: block.hasExplicitIndent,
      marginTopEm: block.marginTopEm,
      fontScale: block.fontScale,
      cells: block.cells,
      lineHeight: block.lineHeight,
      fontFamily: block.fontFamily,
      colorValue: block.colorValue,
    );
  }

  void _walk(
    XmlElement node,
    String chapterPath,
    Uint8List? Function(String) readBytes,
    List<EpubBlock> out,
    List<_CssRule> css,
    List<String> pendingAnchors, {
    bool cssDefinesIndent = false,
  }) {
    for (final child in node.children.whereType<XmlElement>()) {
      final tag = child.name.local.toLowerCase();
      if (tag == 'script' || tag == 'style') continue;
      if (_isHiddenElement(child, css)) {
        _collectSubtreeAnchors(child, pendingAnchors);
        continue;
      }
      if (tag == 'img' || tag == 'image') {
        final src = child.getAttribute('src') ??
            child.getAttribute('xlink:href') ??
            child.getAttribute('href');
        if (src == null || src.isEmpty) {
          _collectSubtreeAnchors(child, pendingAnchors);
          continue;
        }
        final resolved = _resolve(_dirName(chapterPath), _decodePath(src));
        final data = readBytes(resolved);
        if (data != null && data.isNotEmpty) {
          final size = parseImageSize(data);
          out.add(
            _attachPendingAnchors(
              EpubBlock(
                type: EpubBlockType.image,
                imageHref: resolved,
                imageWidth: size.width,
                imageHeight: size.height,
                centered: true,
              ),
              pendingAnchors,
              child,
            ),
          );
        } else {
          _collectSubtreeAnchors(child, pendingAnchors);
        }
        continue;
      }
      if (tag == 'table') {
        _collectElementIds(child, pendingAnchors);
        for (final row in child.findAllElements('tr')) {
          if (_isHiddenElement(row, css)) {
            _collectSubtreeAnchors(row, pendingAnchors);
            continue;
          }
          final cells = <List<EpubInline>>[];
          for (final cell in row.children.whereType<XmlElement>()) {
            final name = cell.name.local.toLowerCase();
            if (name != 'td' && name != 'th') continue;
            if (_isHiddenElement(cell, css)) continue;
            final runs = <EpubInline>[];
            _collectInlines(cell, runs, css);
            _normalizeBlockInlines(runs, preserveWhitespace: false);
            cells.add(runs);
          }
          if (cells.isEmpty ||
              cells.every((c) => c.map((r) => r.text).join().trim().isEmpty)) {
            _collectSubtreeAnchors(row, pendingAnchors);
            continue;
          }
          out.add(
            _attachPendingAnchors(
              EpubBlock(
                type: EpubBlockType.tableRow,
                text: cells
                    .map((runs) => runs.map((r) => r.text).join().trim())
                    .join('  '),
                cells: cells,
              ),
              pendingAnchors,
              row,
            ),
          );
        }
        continue;
      }
      if (tag == 'p') {
        _collectElementIds(child, pendingAnchors);
        _appendImages(child, chapterPath, readBytes, out, pendingAnchors, css);
        if (_hasText(child, css)) {
          out.add(
            _attachPendingAnchors(
              _block(
                EpubBlockType.paragraph,
                child,
                css,
                cssDefinesIndent: cssDefinesIndent,
              ),
              pendingAnchors,
              child,
            ),
          );
        } else {
          _collectSubtreeAnchors(child, pendingAnchors);
        }
        continue;
      }
      if (RegExp(r'^h[1-6]$').hasMatch(tag)) {
        if (!_hasText(child, css)) {
          _appendImages(child, chapterPath, readBytes, out, pendingAnchors, css);
          _collectSubtreeAnchors(child, pendingAnchors);
          continue;
        }
        out.add(
          _attachPendingAnchors(
            _block(
              EpubBlockType.heading,
              child,
              css,
              level: int.parse(tag.substring(1)),
              cssDefinesIndent: cssDefinesIndent,
            ),
            pendingAnchors,
            child,
          ),
        );
        continue;
      }
      if (tag == 'blockquote') {
        _collectElementIds(child, pendingAnchors);
        _appendImages(child, chapterPath, readBytes, out, pendingAnchors, css);
        if (_hasText(child, css)) {
          out.add(
            _attachPendingAnchors(
              _block(
                EpubBlockType.quote,
                child,
                css,
                cssDefinesIndent: cssDefinesIndent,
              ),
              pendingAnchors,
              child,
            ),
          );
        } else {
          _collectSubtreeAnchors(child, pendingAnchors);
        }
        continue;
      }
      if (tag == 'li') {
        _collectElementIds(child, pendingAnchors);
        _appendImages(child, chapterPath, readBytes, out, pendingAnchors, css);
        if (_hasText(child, css)) {
          out.add(
            _attachPendingAnchors(
              _block(
                EpubBlockType.listItem,
                child,
                css,
                cssDefinesIndent: cssDefinesIndent,
              ),
              pendingAnchors,
              child,
            ),
          );
        } else {
          _collectSubtreeAnchors(child, pendingAnchors);
        }
        continue;
      }
      if (tag == 'pre') {
        _collectElementIds(child, pendingAnchors);
        _appendImages(child, chapterPath, readBytes, out, pendingAnchors, css);
        if (_hasText(child, css)) {
          out.add(
            _attachPendingAnchors(
              _block(
                EpubBlockType.pre,
                child,
                css,
                cssDefinesIndent: cssDefinesIndent,
              ),
              pendingAnchors,
              child,
            ),
          );
        } else {
          _collectSubtreeAnchors(child, pendingAnchors);
        }
        continue;
      }
      _collectElementIds(child, pendingAnchors);
      final before = out.length;
      _walk(
        child,
        chapterPath,
        readBytes,
        out,
        css,
        pendingAnchors,
        cssDefinesIndent: cssDefinesIndent,
      );
      if (out.length == before) {
        final text = _text(child);
        if (text.trim().isNotEmpty && _hasText(child, css)) {
          out.add(
            _attachPendingAnchors(
              _block(
                EpubBlockType.paragraph,
                child,
                css,
                cssDefinesIndent: cssDefinesIndent,
              ),
              pendingAnchors,
              child,
            ),
          );
        } else {
          _collectSubtreeAnchors(child, pendingAnchors);
        }
      }
    }
  }

  void _appendImages(
    XmlElement element,
    String chapterPath,
    Uint8List? Function(String) readBytes,
    List<EpubBlock> out, [
    List<String>? pendingAnchors,
    List<_CssRule> css = const [],
  ]) {
    final mutablePending = pendingAnchors ?? <String>[];
    void visit(XmlElement node) {
      for (final child in node.children.whereType<XmlElement>()) {
        final tag = child.name.local.toLowerCase();
        if (tag == 'script' || tag == 'style') continue;
        if (_isHiddenElement(child, css)) {
          _collectSubtreeAnchors(child, mutablePending);
          continue;
        }
        if (tag == 'img' || tag == 'image') {
          final src = child.getAttribute('src') ??
              child.getAttribute('xlink:href') ??
              child.getAttribute('href');
          if (src == null || src.isEmpty) {
            _collectSubtreeAnchors(child, mutablePending);
            continue;
          }
          final resolvedSrc = _resolve(_dirName(chapterPath), _decodePath(src));
          final data = readBytes(resolvedSrc);
          if (data != null && data.isNotEmpty) {
            final size = parseImageSize(data);
            out.add(
              _attachPendingAnchors(
                EpubBlock(
                  type: EpubBlockType.image,
                  imageHref: resolvedSrc,
                  imageWidth: size.width,
                  imageHeight: size.height,
                  centered: tag == 'img',
                ),
                mutablePending,
                child,
              ),
            );
          } else {
            _collectSubtreeAnchors(child, mutablePending);
          }
          continue;
        }
        _collectElementIds(child, mutablePending);
        visit(child);
      }
    }

    visit(element);
  }

  bool _isHiddenElement(XmlElement element, List<_CssRule> css) {
    if (element.getAttribute('hidden') != null) return true;
    final role = (element.getAttribute('role') ?? '').trim().toLowerCase();
    if (role == 'doc-pagebreak') return true;
    final epubType = (element.getAttribute('epub:type') ??
            element.getAttribute('type') ??
            '')
        .trim()
        .toLowerCase();
    if (epubType.isNotEmpty) {
      for (final token in epubType.split(RegExp(r'\s+'))) {
        if (token == 'pagebreak' ||
            token == 'page-list' ||
            token == 'landmarks') {
          return true;
        }
      }
    }
    final ownStyle = _ownStyleOf(element, css);
    final display = (ownStyle['display'] ?? '').trim().toLowerCase();
    final visibility = (ownStyle['visibility'] ?? '').trim().toLowerCase();
    if (display == 'none' || visibility == 'hidden') return true;
    final fontSize = (ownStyle['font-size'] ?? '').trim().toLowerCase();
    if (fontSize == '0' ||
        fontSize == '0px' ||
        fontSize == '0em' ||
        fontSize == '0rem' ||
        fontSize == '0pt' ||
        fontSize == '0%') {
      return true;
    }
    final cls = (element.getAttribute('class') ?? '').trim().toLowerCase();
    if (cls.isNotEmpty) {
      final tokens = cls.split(RegExp(r'\s+'));
      final hasPagebreakClass = tokens.any(
        (t) =>
            t == 'pagebreak' ||
            t == 'pagenum' ||
            t == 'page-number' ||
            t == 'page_number',
      );
      if (hasPagebreakClass &&
          element.findAllElements('img').isEmpty &&
          element.findAllElements('image').isEmpty) {
        final inner = element.innerText.trim();
        if (inner.isEmpty ||
            RegExp(r'^(?:\d+|[ivxlcdmIVXLCDM]{1,7})$').hasMatch(inner)) {
          return true;
        }
      }
    }
    return false;
  }

  bool _isPreserveWhitespace(Map<String, String> style, String tag) {
    if (tag == 'pre') return true;
    final ws = (style['white-space'] ?? '').trim().toLowerCase();
    return ws == 'pre' || ws == 'pre-wrap' || ws == 'pre-line';
  }

  bool _hasText(XmlElement element, [List<_CssRule> css = const []]) {
    final inlines = <EpubInline>[];
    _collectInlines(element, inlines, css);
    return inlines.map((i) => i.text).join().trim().isNotEmpty;
  }

  EpubBlock _block(
    EpubBlockType type,
    XmlElement element,
    List<_CssRule> css, {
    int level = 0,
    bool cssDefinesIndent = false,
  }) {
    final style = _styleOf(element, css);
    final preserveWhitespace = _isPreserveWhitespace(
      style,
      element.name.local.toLowerCase(),
    );
    final inlines = <EpubInline>[];
    _collectInlines(
      element,
      inlines,
      css,
      preserveWhitespace: preserveWhitespace,
    );
    _normalizeBlockInlines(
      inlines,
      preserveWhitespace: preserveWhitespace,
    );
    if (type == EpubBlockType.paragraph &&
        !preserveWhitespace &&
        inlines.isNotEmpty) {
      _applyFirstLetterStyle(element, inlines, css);
    }
    final text = inlines.map((i) => i.text).join();
    final align = (style['text-align'] ?? element.getAttribute('align') ?? '')
        .toLowerCase();
    final hasOwnOrCssIndent = style.containsKey('text-indent');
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
      indentEm: hasOwnOrCssIndent ? _toEm(indent) : 0.0,
      hasExplicitIndent: hasOwnOrCssIndent || cssDefinesIndent,
      marginTopEm: _toEm(margin?.split(' ').first),
      fontScale: _fontScale(fontSize),
      lineHeight: _lineHeight(style['line-height']),
      fontFamily: _fontFamily(style['font-family']),
      colorValue: _colorValue(style['color']),
    );
  }

  void _normalizeBlockInlines(
    List<EpubInline> inlines, {
    required bool preserveWhitespace,
  }) =>
      _coalesceInlineListInPlace(
        inlines,
        preserveWhitespace: preserveWhitespace,
      );

  static const Set<String> _firstLetterSpanClasses = {
    'dropcap',
    'drop-cap',
    'drop_cap',
    'stickupcap',
    'stickup-cap',
    'first-letter',
    'first_letter',
    'firstletter',
    'initial',
    'lettrine',
    'cap',
  };

  bool _hasFirstLetterClass(XmlElement element) {
    final cls = (element.getAttribute('class') ?? '').trim().toLowerCase();
    if (cls.isEmpty) return false;
    for (final token in cls.split(RegExp(r'\s+'))) {
      if (_firstLetterSpanClasses.contains(token)) return true;
    }
    return false;
  }

  static const Set<int> _openingQuoteCodePoints = {
    0x22, // "
    0x27, // '
    0x28, // (
    0x5B, // [
    0xAB, // «
    0xA1, // ¡
    0xBF, // ¿
    0x2018, // ‘
    0x201C, // “
    0x300A, // 《
    0x300C, // 「
    0x300E, // 『
  };

  int _firstLetterClusterLength(String text) {
    if (text.isEmpty) return 0;
    var index = 0;
    while (index < text.length) {
      final code = text.codeUnitAt(index);
      final isHigh = code >= 0xD800 && code <= 0xDBFF && index + 1 < text.length;
      final step = isHigh ? 2 : 1;
      final cp = isHigh ? text.substring(index, index + 2).runes.first : code;
      if (_openingQuoteCodePoints.contains(cp)) {
        index += step;
        continue;
      }
      // Include one main character (surrogate-pair aware).
      return (index + step).clamp(1, text.length);
    }
    return text.length;
  }

  void _applyFirstLetterStyle(
    XmlElement element,
    List<EpubInline> inlines,
    List<_CssRule> css,
  ) {
    if (inlines.isEmpty) return;

    final fl = _firstLetterStyleOf(element, css);
    if (fl.isNotEmpty) {
      final rawSize = fl['font-size']?.trim().toLowerCase();
      final double scale;
      if (rawSize == null ||
          rawSize.isEmpty ||
          rawSize == 'inherit' ||
          rawSize == 'initial' ||
          rawSize == 'normal' ||
          rawSize == 'unset') {
        scale = 1.0;
      } else {
        scale = _fontScale(rawSize);
      }

      final rawWeight = fl['font-weight']?.trim().toLowerCase();
      final bool flBold;
      if (rawWeight == null ||
          rawWeight.isEmpty ||
          rawWeight == 'normal' ||
          rawWeight == 'inherit' ||
          rawWeight == 'initial' ||
          rawWeight == 'unset') {
        flBold = false;
      } else {
        flBold =
            rawWeight == 'bold' || (int.tryParse(rawWeight) ?? 0) >= 600;
      }
      final flItalic = fl['font-style']?.trim().toLowerCase() == 'italic';

      if (scale > 1.05 || flBold) {
        final first = inlines.first;
        final clusterLen = _firstLetterClusterLength(first.text);
        if (clusterLen > 0) {
          final cluster = first.text.substring(0, clusterLen);
          final remainder = first.text.substring(clusterLen);
          final firstRun = EpubInline(
            text: cluster,
            href: first.href,
            bold: first.bold,
            italic: first.italic || flItalic,
            underline: first.underline,
            fontScale: first.fontScale,
            isFirstLetter: true,
            firstLetterBold: flBold,
            firstLetterScale: scale > 1.05 ? scale.clamp(1.0, 2.5) : 1.0,
          );
          if (remainder.isEmpty) {
            inlines[0] = firstRun;
          } else {
            inlines[0] = firstRun;
            inlines.insert(
              1,
              EpubInline(
                text: remainder,
                href: first.href,
                bold: first.bold,
                italic: first.italic,
                underline: first.underline,
                fontScale: first.fontScale,
              ),
            );
          }
          return;
        }
      }
    }

    if (inlines.length >= 2 &&
        !inlines.first.isFirstLetter &&
        inlines.first.text.trim().length <= 2 &&
        inlines.first.fontScale >= 1.25) {
      final first = inlines.first;
      inlines[0] = EpubInline(
        text: first.text,
        href: first.href,
        bold: false,
        italic: first.italic,
        underline: first.underline,
        fontScale: 1.0,
        isFirstLetter: true,
        firstLetterBold: first.bold,
        firstLetterScale: first.fontScale.clamp(1.0, 2.5),
      );
    }
  }

  void _collectInlines(
    XmlNode node,
    List<EpubInline> out,
    List<_CssRule> css, {
    bool bold = false,
    bool italic = false,
    bool underline = false,
    double scale = 1,
    bool preserveWhitespace = false,
  }) {
    for (final child in node.children) {
      if (child is XmlText) {
        var text = sanitizeEpubText(
          child.value,
          preserveWhitespace: preserveWhitespace,
        );
        if (!preserveWhitespace &&
            text.startsWith(' ') &&
            out.isNotEmpty &&
            out.last.text.endsWith(' ')) {
          text = text.substring(1);
        }
        if (text.isEmpty) continue;
        out.add(
          EpubInline(
            text: text,
            bold: bold,
            italic: italic,
            underline: underline,
            fontScale: scale,
          ),
        );
      } else if (child is XmlElement) {
        final tag = child.name.local.toLowerCase();
        if (tag == 'script' || tag == 'style') continue;
        if (tag == 'img' || tag == 'image') continue;
        if (_isHiddenElement(child, css)) continue;
        if (tag == 'br') {
          if (preserveWhitespace) {
            out.add(const EpubInline(text: '\n'));
          } else if (out.isEmpty || !out.last.text.endsWith(' ')) {
            out.add(const EpubInline(text: ' '));
          }
          continue;
        }
        final style = _styleOf(child, css);
        final childPreserve =
            preserveWhitespace || _isPreserveWhitespace(style, tag);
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
        final isInlineDropCapSpan = tag == 'span' &&
            _hasFirstLetterClass(child) &&
            out.every((r) => r.text.trim().isEmpty);
        if (isInlineDropCapSpan &&
            child.innerText.trim().isNotEmpty &&
            child.innerText.trim().length <= 2) {
          _collectInlines(
            child,
            out,
            css,
            bold: bold,
            italic: childItalic,
            underline: childUnderline,
            scale: scale,
            preserveWhitespace: childPreserve,
          );
          final dropBold = !bold &&
              (weight == 'bold' || (int.tryParse(weight) ?? 400) >= 600);
          final dropScale = _fontScale(style['font-size']);
          for (var i = before; i < out.length; i++) {
            final run = out[i];
            out[i] = EpubInline(
              text: run.text,
              href: run.href,
              bold: run.bold,
              italic: run.italic,
              underline: run.underline,
              fontScale: run.fontScale,
              isFirstLetter: true,
              firstLetterBold: dropBold || run.firstLetterBold,
              firstLetterScale:
                  dropScale > 1.05 ? dropScale.clamp(1.0, 2.5) : run.firstLetterScale,
            );
          }
        } else {
          _collectInlines(
            child,
            out,
            css,
            bold: childBold,
            italic: childItalic,
            underline: childUnderline,
            scale: childScale,
            preserveWhitespace: childPreserve,
          );
        }
        final href =
            child.getAttribute('href') ?? child.getAttribute('xlink:href');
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
              isFirstLetter: run.isFirstLetter,
              firstLetterBold: run.firstLetterBold,
              firstLetterScale: run.firstLetterScale,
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

  void _loadCss(String raw, List<_CssRule> rules) {
    rules.addAll(_parseCssRules(raw, startOrder: rules.length));
  }

  List<_CssRule> _parseCssRules(String raw, {int startOrder = 0}) {
    final rules = <_CssRule>[];
    final cleaned = raw
        .replaceAll(RegExp(r'/\*[\s\S]*?\*/'), ' ')
        .replaceAll(RegExp(r'@[^{}]+\{[^{}]*\}'), ' ');
    var order = startOrder;
    for (final match in RegExp(r'([^{}]+)\{([^{}]*)\}').allMatches(cleaned)) {
      final selectors = match.group(1)!;
      final declarations = _parseDeclarations(match.group(2)!);
      if (declarations.isEmpty) continue;
      for (final rawSelector in selectors.split(',')) {
        var trimmedSel = rawSelector.trim();
        String? pseudoElement;
        final flMatch = RegExp(
          r'::?first-letter$',
          caseSensitive: false,
        ).firstMatch(trimmedSel);
        if (flMatch != null) {
          pseudoElement = 'first-letter';
          trimmedSel = trimmedSel.substring(0, flMatch.start).trim();
        }
        final steps = _parseSelector(trimmedSel);
        if (steps == null || steps.isEmpty) continue;
        final specificity = steps.fold<int>(
              0,
              (sum, step) => sum + step.compound.specificity,
            ) +
            (pseudoElement != null ? 1 : 0);
        rules.add(
          _CssRule(
            steps: steps,
            declarations: declarations,
            specificity: specificity,
            order: order++,
            pseudoElement: pseudoElement,
          ),
        );
      }
    }
    return rules;
  }

  Map<String, String> _parseDeclarations(String raw) {
    final out = <String, String>{};
    for (final part in raw.split(';')) {
      final index = part.indexOf(':');
      if (index <= 0) continue;
      final key = part.substring(0, index).trim().toLowerCase();
      var value = part.substring(index + 1).trim().toLowerCase();
      value = value.replaceAll(RegExp(r'\s*!important\s*$'), '').trim();
      if (key.isNotEmpty && value.isNotEmpty) out[key] = value;
    }
    return out;
  }

  List<_CssSelectorStep>? _parseSelector(String raw) {
    if (raw.isEmpty || raw.startsWith('@')) return null;
    final normalized = raw
        .replaceAllMapped(
          RegExp(r'\s*([>+~])\s*'),
          (m) => ' ${m.group(1)} ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (normalized.isEmpty) return null;
    final tokens = normalized.split(' ');
    final steps = <_CssSelectorStep>[];
    var pendingCombinator = '';
    for (final token in tokens) {
      if (token == '>' || token == '+' || token == '~') {
        if (steps.isEmpty) return null;
        pendingCombinator = token;
        continue;
      }
      final compound = _parseCompoundSelector(token);
      if (compound == null) return null;
      steps.add(
        _CssSelectorStep(
          combinatorBefore: steps.isEmpty
              ? ''
              : (pendingCombinator.isEmpty ? ' ' : pendingCombinator),
          compound: compound,
        ),
      );
      pendingCombinator = '';
    }
    return steps.isEmpty ? null : steps;
  }

  _CssCompound? _parseCompoundSelector(String token) {
    if (token.isEmpty) return null;
    if (token == '*') return const _CssCompound();
    String? tag;
    String? id;
    final classes = <String>[];
    final pseudos = <String>[];

    var i = 0;
    while (i < token.length) {
      final ch = token[i];
      if (ch == '#' || ch == '.' || ch == ':') {
        if (ch == ':' && i + 1 < token.length && token[i + 1] == ':') {
          return null;
        }
        i++;
        final start = i;
        while (i < token.length &&
            token[i] != '#' &&
            token[i] != '.' &&
            token[i] != ':') {
          if (token[i] == '[' || token[i] == '(') {
            return null;
          }
          i++;
        }
        final name = token.substring(start, i).toLowerCase();
        if (name.isEmpty) return null;
        if (ch == '#') {
          id = name;
        } else if (ch == '.') {
          classes.add(name);
        } else {
          pseudos.add(name);
        }
      } else if (ch == '[' || ch == '*') {
        if (ch == '*' && i == 0) {
          i++;
          continue;
        }
        return null;
      } else {
        final start = i;
        while (i < token.length &&
            token[i] != '#' &&
            token[i] != '.' &&
            token[i] != ':') {
          if (token[i] == '[') return null;
          i++;
        }
        tag = token.substring(start, i).toLowerCase();
      }
    }
    return _CssCompound(
      tag: tag,
      id: id,
      classes: classes,
      pseudos: pseudos,
    );
  }

  static final Expando<_CssRuleIndex> _cssIndexExpando = Expando<_CssRuleIndex>();

  _CssRuleIndex _indexForCss(List<_CssRule> css) {
    if (css.isEmpty) return _CssRuleIndex.empty;
    final existing = _cssIndexExpando[css];
    if (existing != null) return existing;
    final built = _CssRuleIndex.fromRules(css);
    _cssIndexExpando[css] = built;
    return built;
  }

  Map<String, String> _ownStyleOf(
    XmlElement element,
    List<_CssRule> css,
  ) {
    final index = _indexForCss(css);
    final cached = index.ownStyleCache[element];
    if (cached != null) return cached;

    final matched = <_CssRule>[];
    for (final rule in index.candidatesFor(element, firstLetter: false)) {
      if (_matchesSelector(element, rule.steps)) {
        matched.add(rule);
      }
    }
    if (matched.length > 1) {
      matched.sort((a, b) {
        final spec = a.specificity.compareTo(b.specificity);
        if (spec != 0) return spec;
        return a.order.compareTo(b.order);
      });
    }
    final inline = element.getAttribute('style');
    final out = (matched.isEmpty && inline == null)
        ? const <String, String>{}
        : <String, String>{};
    if (out.isNotEmpty || matched.isNotEmpty || inline != null) {
      for (final rule in matched) {
        out.addAll(rule.declarations);
      }
      if (inline != null) out.addAll(_parseDeclarations(inline));
    }
    index.ownStyleCache[element] = out;
    return out;
  }

  Map<String, String> _firstLetterStyleOf(
    XmlElement element,
    List<_CssRule> css,
  ) {
    final index = _indexForCss(css);
    if (!index.hasFirstLetterRules) return const <String, String>{};
    final matched = <_CssRule>[];
    for (final rule in index.candidatesFor(element, firstLetter: true)) {
      if (_matchesSelector(element, rule.steps)) {
        matched.add(rule);
      }
    }
    if (matched.isEmpty) return const <String, String>{};
    if (matched.length > 1) {
      matched.sort((a, b) {
        final spec = a.specificity.compareTo(b.specificity);
        if (spec != 0) return spec;
        return a.order.compareTo(b.order);
      });
    }
    final out = <String, String>{};
    for (final rule in matched) {
      out.addAll(rule.declarations);
    }
    return out;
  }

  Map<String, String> _styleOf(
    XmlElement element,
    List<_CssRule> css,
  ) {
    final chain = <XmlElement>[];
    XmlNode? cur = element;
    while (cur is XmlElement) {
      chain.add(cur);
      cur = cur.parent;
    }
    final inherited = <String, String>{};
    for (var i = chain.length - 1; i >= 1; i--) {
      final ancStyle = _ownStyleOf(chain[i], css);
      final ancIndent = ancStyle['text-indent'];
      if (ancIndent != null) inherited['text-indent'] = ancIndent;
      final ancAlign = ancStyle['text-align'] ??
          chain[i].getAttribute('align')?.trim().toLowerCase();
      if (ancAlign != null && ancAlign.isNotEmpty) {
        inherited['text-align'] = ancAlign;
      }
    }
    final own = _ownStyleOf(element, css);
    return <String, String>{...inherited, ...own};
  }

  bool _matchesSelector(XmlElement element, List<_CssSelectorStep> steps) {
    if (steps.isEmpty) return false;
    if (!_matchesCompound(element, steps.last.compound)) return false;
    return _matchStepRecursive(element, steps, steps.length - 1);
  }

  bool _matchStepRecursive(
    XmlElement current,
    List<_CssSelectorStep> steps,
    int index,
  ) {
    if (index == 0) return true;
    final combinator = steps[index].combinatorBefore;
    final target = steps[index - 1].compound;
    switch (combinator) {
      case '>':
        final parent = _parentElement(current);
        if (parent == null || !_matchesCompound(parent, target)) return false;
        return _matchStepRecursive(parent, steps, index - 1);
      case '+':
        final prev = _previousElementSibling(current);
        if (prev == null || !_matchesCompound(prev, target)) return false;
        return _matchStepRecursive(prev, steps, index - 1);
      case '~':
        var prev = _previousElementSibling(current);
        while (prev != null) {
          if (_matchesCompound(prev, target) &&
              _matchStepRecursive(prev, steps, index - 1)) {
            return true;
          }
          prev = _previousElementSibling(prev);
        }
        return false;
      default:
        var parent = _parentElement(current);
        while (parent != null) {
          if (_matchesCompound(parent, target) &&
              _matchStepRecursive(parent, steps, index - 1)) {
            return true;
          }
          parent = _parentElement(parent);
        }
        return false;
    }
  }

  bool _matchesCompound(XmlElement element, _CssCompound compound) {
    final tag = element.name.local.toLowerCase();
    if (compound.tag != null && compound.tag != tag) return false;
    if (compound.id != null) {
      final id = (element.getAttribute('id') ?? '').toLowerCase();
      if (id != compound.id) return false;
    }
    if (compound.classes.isNotEmpty) {
      final rawClasses = (element.getAttribute('class') ?? '').toLowerCase();
      if (rawClasses.isEmpty) return false;
      final elClasses = rawClasses
          .split(RegExp(r'\s+'))
          .where((value) => value.isNotEmpty)
          .toSet();
      for (final requiredClass in compound.classes) {
        if (!elClasses.contains(requiredClass)) return false;
      }
    }
    for (final pseudo in compound.pseudos) {
      if (pseudo == 'first-child') {
        if (_previousElementSibling(element) != null) return false;
      } else if (pseudo == 'first-of-type') {
        var prev = _previousElementSibling(element);
        while (prev != null) {
          if (prev.name.local.toLowerCase() == tag) return false;
          prev = _previousElementSibling(prev);
        }
      } else {
        return false;
      }
    }
    return true;
  }

  XmlElement? _parentElement(XmlElement element) {
    final parent = element.parent;
    return parent is XmlElement ? parent : null;
  }

  XmlElement? _previousElementSibling(XmlElement element) {
    final parent = element.parent;
    if (parent == null) return null;
    XmlElement? prev;
    for (final child in parent.children) {
      if (identical(child, element)) return prev;
      if (child is XmlElement) prev = child;
    }
    return null;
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
    return sanitizeEpubText(
      buffer.toString(),
      preserveWhitespace: false,
    ).trim();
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
        .map((line) => sanitizeEpubText(line, preserveWhitespace: false).trim())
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

  Set<String> _collectTocReferencedPaths(
    String raw,
    String basePath, {
    required bool isNav,
  }) {
    final doc = _tryParse(raw);
    if (doc == null) return const {};
    final refs = <String>{};
    void addHref(String? href) {
      if (href == null || href.isEmpty) return;
      final hashIdx = href.indexOf('#');
      final file = hashIdx >= 0 ? href.substring(0, hashIdx) : href;
      final decoded = _decodePath(file);
      final resolved =
          decoded.isEmpty ? basePath : _resolve(_dirName(basePath), decoded);
      refs.add(resolved);
      refs.add(_decodePath(resolved));
    }

    if (isNav) {
      final allNavs = doc.findAllElements('nav').toList();
      if (allNavs.isEmpty) return const {};
      var tocNav = allNavs.first;
      for (final nav in allNavs) {
        final type =
            (nav.getAttribute('epub:type') ?? nav.getAttribute('type') ?? '')
                .toLowerCase();
        final role = (nav.getAttribute('role') ?? '').toLowerCase();
        if (type.contains('toc') || role == 'doc-toc') {
          tocNav = nav;
          break;
        }
      }
      for (final link in tocNav.findAllElements('a')) {
        addHref(link.getAttribute('href'));
      }
      return refs;
    }

    final navMap = doc.findAllElements('navMap').firstOrNull;
    if (navMap == null) return const {};
    for (final content in navMap.findAllElements('content')) {
      addHref(content.getAttribute('src'));
    }
    return refs;
  }

  void _parseNav(
    String raw,
    String navPath,
    Map<String, int> chapterByPath,
    Map<String, int> aliases,
    List<EpubTocEntry> out,
  ) {
    final doc = _tryParse(raw);
    if (doc == null) return;
    final allNavs = doc.findAllElements('nav').toList();
    if (allNavs.isEmpty) return;

    XmlElement? tocNav;
    for (final nav in allNavs) {
      final type =
          (nav.getAttribute('epub:type') ?? nav.getAttribute('type') ?? '')
              .toLowerCase();
      final role = (nav.getAttribute('role') ?? '').toLowerCase();
      if (type.contains('toc') || role == 'doc-toc') {
        tocNav = nav;
        break;
      }
    }
    tocNav ??= allNavs.first;

    XmlElement? directLink(XmlElement li) {
      for (final child in li.children.whereType<XmlElement>()) {
        final name = child.name.local.toLowerCase();
        if (name == 'ol' || name == 'ul') continue;
        if (name == 'a') return child;
        final nested = child.findAllElements('a').firstOrNull;
        if (nested != null) return nested;
      }
      return null;
    }

    void walkList(XmlElement listEl, int depth) {
      for (final li in listEl.children.whereType<XmlElement>()) {
        if (li.name.local.toLowerCase() != 'li') continue;
        final link = directLink(li);
        var nextDepth = depth;
        if (link != null) {
          final href = link.getAttribute('href');
          final text = _text(link);
          if (href != null && text.isNotEmpty) {
            _addTocEntry(
              href,
              text,
              navPath,
              chapterByPath,
              aliases,
              out,
              depth: depth,
            );
            nextDepth = depth + 1;
          }
        }
        for (final child in li.children.whereType<XmlElement>()) {
          final name = child.name.local.toLowerCase();
          if (name == 'ol' || name == 'ul') {
            walkList(child, nextDepth);
          }
        }
      }
    }

    for (final child in tocNav.children.whereType<XmlElement>()) {
      final name = child.name.local.toLowerCase();
      if (name == 'ol' || name == 'ul') {
        walkList(child, 0);
      }
    }
    if (out.isEmpty) {
      for (final ol in tocNav.findAllElements('ol')) {
        if (ol.ancestors.whereType<XmlElement>().any(
              (a) => a.name.local.toLowerCase() == 'ol',
            )) {
          continue;
        }
        walkList(ol, 0);
      }
    }
  }

  void _parseNcx(
    String raw,
    String ncxPath,
    Map<String, int> chapterByPath,
    Map<String, int> aliases,
    List<EpubTocEntry> out,
  ) {
    final doc = _tryParse(raw);
    if (doc == null) return;
    final navMap = doc.findAllElements('navMap').firstOrNull;
    if (navMap == null) return;

    void walkPoint(XmlElement point, int depth) {
      XmlElement? navLabel;
      XmlElement? content;
      final childrenPoints = <XmlElement>[];
      for (final child in point.children.whereType<XmlElement>()) {
        final local = child.name.local.toLowerCase();
        if (local == 'navlabel') {
          navLabel ??= child;
        } else if (local == 'content') {
          content ??= child;
        } else if (local == 'navpoint') {
          childrenPoints.add(child);
        }
      }
      final labelNode = navLabel?.findAllElements('text').firstOrNull;
      final src = content?.getAttribute('src');
      final text = labelNode == null ? '' : _text(labelNode);
      var nextDepth = depth;
      if (src != null && text.isNotEmpty) {
        _addTocEntry(
          src,
          text,
          ncxPath,
          chapterByPath,
          aliases,
          out,
          depth: depth,
        );
        nextDepth = depth + 1;
      }
      for (final sub in childrenPoints) {
        walkPoint(sub, nextDepth);
      }
    }

    for (final child in navMap.children.whereType<XmlElement>()) {
      if (child.name.local.toLowerCase() == 'navpoint') {
        walkPoint(child, 0);
      }
    }
  }

  void _addTocEntry(
    String href,
    String text,
    String basePath,
    Map<String, int> chapterByPath,
    Map<String, int> aliases,
    List<EpubTocEntry> out, {
    int depth = 0,
  }) {
    final hashIdx = href.indexOf('#');
    final file = hashIdx >= 0 ? href.substring(0, hashIdx) : href;
    final rawAnchor = hashIdx >= 0 ? href.substring(hashIdx + 1) : null;
    final anchor =
        rawAnchor == null || rawAnchor.isEmpty ? null : _decodePath(rawAnchor);
    final decodedFile = _decodePath(file);
    final resolved =
        decodedFile.isEmpty ? basePath : _resolve(_dirName(basePath), decodedFile);
    final decodedResolved = _decodePath(resolved);
    var chapter = chapterByPath[resolved] ??
        chapterByPath[decodedResolved] ??
        aliases[resolved] ??
        aliases[decodedResolved];
    if (chapter == null) {
      final base = decodedResolved.split('/').last;
      if (base.isNotEmpty) {
        final matches = chapterByPath.entries
            .where((e) => _decodePath(e.key).split('/').last == base)
            .map((e) => e.value)
            .toSet();
        if (matches.length == 1) {
          chapter = matches.first;
        }
      }
    }
    if (chapter == null) return;
    out.add(
      EpubTocEntry(
        title: text,
        chapter: chapter,
        anchor: anchor,
        depth: depth,
      ),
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

  /// Parses intrinsic pixel dimensions of PNG, JPEG, GIF, and WebP bytes.
  static ({int width, int height}) parseImageSize(Uint8List bytes) {
    try {
      // PNG
      if (bytes.length > 24 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47) {
        final w =
            (bytes[16] << 24) | (bytes[17] << 16) | (bytes[18] << 8) | bytes[19];
        final h =
            (bytes[20] << 24) | (bytes[21] << 16) | (bytes[22] << 8) | bytes[23];
        return (width: w, height: h);
      }
      // GIF87a / GIF89a
      if (bytes.length >= 10 &&
          bytes[0] == 0x47 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x38 &&
          (bytes[4] == 0x37 || bytes[4] == 0x39) &&
          bytes[5] == 0x61) {
        final w = bytes[6] | (bytes[7] << 8);
        final h = bytes[8] | (bytes[9] << 8);
        return (width: w, height: h);
      }
      // WebP (RIFF....WEBP)
      if (bytes.length >= 30 &&
          bytes[0] == 0x52 &&
          bytes[1] == 0x49 &&
          bytes[2] == 0x46 &&
          bytes[3] == 0x46 &&
          bytes[8] == 0x57 &&
          bytes[9] == 0x45 &&
          bytes[10] == 0x42 &&
          bytes[11] == 0x50) {
        final chunk = String.fromCharCodes(bytes.sublist(12, 16));
        if (chunk == 'VP8 ' &&
            bytes[23] == 0x9D &&
            bytes[24] == 0x01 &&
            bytes[25] == 0x2A) {
          final w = (bytes[26] | (bytes[27] << 8)) & 0x3FFF;
          final h = (bytes[28] | (bytes[29] << 8)) & 0x3FFF;
          return (width: w, height: h);
        }
        if (chunk == 'VP8L' && bytes[20] == 0x2F) {
          final packed = bytes[21] |
              (bytes[22] << 8) |
              (bytes[23] << 16) |
              (bytes[24] << 24);
          final w = (packed & 0x3FFF) + 1;
          final h = ((packed >> 14) & 0x3FFF) + 1;
          return (width: w, height: h);
        }
        if (chunk == 'VP8X') {
          final w = (bytes[24] | (bytes[25] << 8) | (bytes[26] << 16)) + 1;
          final h = (bytes[27] | (bytes[28] << 8) | (bytes[29] << 16)) + 1;
          return (width: w, height: h);
        }
      }
      // JPEG
      if (bytes.length > 10 && bytes[0] == 0xFF && bytes[1] == 0xD8) {
        var i = 2;
        while (i < bytes.length) {
          if (bytes[i] != 0xFF) {
            i++;
            continue;
          }
          while (i < bytes.length && bytes[i] == 0xFF) {
            i++;
          }
          if (i >= bytes.length) break;
          final marker = bytes[i];
          i++;
          if (marker == 0x00 ||
              marker == 0x01 ||
              (marker >= 0xD0 && marker <= 0xD8)) {
            continue;
          }
          if (marker == 0xD9 || marker == 0xDA || i + 1 >= bytes.length) {
            break;
          }
          final len = (bytes[i] << 8) | bytes[i + 1];
          if (len < 2 || i + len > bytes.length) break;
          final isSof = (marker >= 0xC0 && marker <= 0xC3) ||
              (marker >= 0xC5 && marker <= 0xC7) ||
              (marker >= 0xC9 && marker <= 0xCB) ||
              (marker >= 0xCD && marker <= 0xCF);
          if (isSof && i + 7 <= bytes.length) {
            final h = (bytes[i + 3] << 8) | bytes[i + 4];
            final w = (bytes[i + 5] << 8) | bytes[i + 6];
            return (width: w, height: h);
          }
          i += len;
        }
      }
      // BMP (DIB BITMAPINFOHEADER)
      if (bytes.length >= 26 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
        final w = bytes[18] |
            (bytes[19] << 8) |
            (bytes[20] << 16) |
            (bytes[21] << 24);
        var h = bytes[22] |
            (bytes[23] << 8) |
            (bytes[24] << 16) |
            (bytes[25] << 24);
        if (h & 0x80000000 != 0) {
          h = h - 0x100000000;
        }
        return (width: w, height: h.abs());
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

class _CssCompound {
  const _CssCompound({
    this.tag,
    this.id,
    this.classes = const [],
    this.pseudos = const [],
  });

  final String? tag;
  final String? id;
  final List<String> classes;
  final List<String> pseudos;

  int get specificity =>
      (id != null ? 10000 : 0) +
      (classes.length + pseudos.length) * 100 +
      (tag != null ? 1 : 0);
}

class _CssSelectorStep {
  const _CssSelectorStep({
    required this.combinatorBefore,
    required this.compound,
  });

  final String combinatorBefore;
  final _CssCompound compound;
}

class _CssRule {
  const _CssRule({
    required this.steps,
    required this.declarations,
    required this.specificity,
    required this.order,
    this.pseudoElement,
  });

  final List<_CssSelectorStep> steps;
  final Map<String, String> declarations;
  final int specificity;
  final int order;
  final String? pseudoElement;
}

class _CssRuleBucket {
  final Map<String, List<_CssRule>> byId = <String, List<_CssRule>>{};
  final Map<String, List<_CssRule>> byClass = <String, List<_CssRule>>{};
  final Map<String, List<_CssRule>> byTag = <String, List<_CssRule>>{};
  final List<_CssRule> universal = <_CssRule>[];
  bool isEmpty = true;

  void add(_CssRule rule) {
    isEmpty = false;
    final last = rule.steps.last.compound;
    if (last.id != null) {
      (byId[last.id!] ??= <_CssRule>[]).add(rule);
    } else if (last.classes.isNotEmpty) {
      (byClass[last.classes.first] ??= <_CssRule>[]).add(rule);
    } else if (last.tag != null) {
      (byTag[last.tag!] ??= <_CssRule>[]).add(rule);
    } else {
      universal.add(rule);
    }
  }

  Iterable<_CssRule> candidatesFor(XmlElement element) {
    if (isEmpty) return const <_CssRule>[];
    final out = <_CssRule>[];
    if (byId.isNotEmpty) {
      final rawId = element.getAttribute('id');
      if (rawId != null && rawId.isNotEmpty) {
        final list = byId[rawId.toLowerCase()];
        if (list != null) out.addAll(list);
      }
    }
    if (byClass.isNotEmpty) {
      final rawClass = element.getAttribute('class');
      if (rawClass != null && rawClass.isNotEmpty) {
        for (final part in rawClass.toLowerCase().split(RegExp(r'\s+'))) {
          if (part.isEmpty) continue;
          final list = byClass[part];
          if (list != null) out.addAll(list);
        }
      }
    }
    if (byTag.isNotEmpty) {
      final list = byTag[element.name.local.toLowerCase()];
      if (list != null) out.addAll(list);
    }
    if (universal.isNotEmpty) {
      out.addAll(universal);
    }
    return out;
  }
}

class _CssRuleIndex {
  _CssRuleIndex._({
    required this.normal,
    required this.firstLetter,
  });

  static final empty = _CssRuleIndex._(
    normal: _CssRuleBucket(),
    firstLetter: _CssRuleBucket(),
  );

  final _CssRuleBucket normal;
  final _CssRuleBucket firstLetter;
  final Map<XmlElement, Map<String, String>> ownStyleCache =
      Map<XmlElement, Map<String, String>>.identity();

  bool get hasFirstLetterRules => !firstLetter.isEmpty;

  factory _CssRuleIndex.fromRules(List<_CssRule> rules) {
    final normal = _CssRuleBucket();
    final firstLetter = _CssRuleBucket();
    for (final rule in rules) {
      if (rule.pseudoElement == 'first-letter') {
        firstLetter.add(rule);
      } else if (rule.pseudoElement == null) {
        normal.add(rule);
      }
    }
    return _CssRuleIndex._(normal: normal, firstLetter: firstLetter);
  }

  Iterable<_CssRule> candidatesFor(
    XmlElement element, {
    required bool firstLetter,
  }) =>
      (firstLetter ? this.firstLetter : normal).candidatesFor(element);
}


/// 按需读取 EPUB 内图片，LRU 缓存最近使用的少量图片，避免进书阶段二次整包解压与内存驻留。
class EpubImageSource {
  EpubImageSource(Archive archive)
      : _archive = archive,
        _filePath = null;

  factory EpubImageSource.fromBytes(List<int> bytes) =>
      EpubImageSource(ZipDecoder().decodeBytes(bytes));

  EpubImageSource.lazyFromFile(String filePath)
      : _archive = null,
        _filePath = filePath;

  Archive? _archive;
  final String? _filePath;
  bool _decodeAttempted = false;
  final Map<String, Uint8List?> _cache = <String, Uint8List?>{};
  final List<String> _order = <String>[];
  static const int _maxEntries = 8;

  bool get hasDecodedArchive => _archive != null;

  Archive? _ensureArchive() {
    final existing = _archive;
    if (existing != null) return existing;
    if (_decodeAttempted) return null;
    _decodeAttempted = true;
    final path = _filePath;
    if (path == null || path.isEmpty) return null;
    try {
      final bytes = File(path).readAsBytesSync();
      final decoded = ZipDecoder().decodeBytes(bytes);
      _archive = decoded;
      return decoded;
    } catch (_) {
      return null;
    }
  }

  Uint8List? read(String? path) {
    if (path == null || path.isEmpty) return null;
    if (_cache.containsKey(path)) {
      _order
        ..remove(path)
        ..add(path);
      return _cache[path];
    }
    Uint8List? bytes;
    final archive = _ensureArchive();
    final entry = archive == null
        ? null
        : (archive.findFile(path) ??
              archive.findFile(_decodeArchivePath(path)));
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

  static String _decodeArchivePath(String path) {
    try {
      return Uri.decodeFull(path);
    } catch (_) {
      return path;
    }
  }
}
