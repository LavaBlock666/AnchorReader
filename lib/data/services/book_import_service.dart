import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

import 'epub_parser_service.dart';

class PickedEpub {
  const PickedEpub({
    required this.title,
    this.author = '',
    required this.filePath,
    required this.sha256,
    required this.sizeBytes,
    this.coverBytes,
    this.coverExtension,
  });

  final String title;
  final String author;
  final String filePath;
  final String sha256;
  final int sizeBytes;
  final Uint8List? coverBytes;
  final String? coverExtension;
}

class BookImportService {
  static const int maxEpubBytes = 300 * 1024 * 1024;

  /// 快速校验：ZIP 可读、存在 container.xml、包含 rootfile 与 full-path。
  static bool isLikelyEpubBytes(List<int> bytes) {
    try {
      final archive = ZipDecoder().decodeBytes(bytes);
      final names = archive.files.map((file) => file.name).toSet();
      if (!names.contains('META-INF/container.xml')) return false;
      final entry = archive.files
          .firstWhere((file) => file.name == 'META-INF/container.xml');
      final text = utf8.decode(entry.content, allowMalformed: true);
      return text.contains('<rootfile') && text.contains('full-path');
    } catch (_) {
      return false;
    }
  }

  Future<PickedEpub?> pickAndCopy() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const <String>['epub'],
    );
    if (picked == null) return null;

    final size = await picked.length() ?? 0;
    if (size == 0) {
      throw const FormatException('所选 EPUB 为空。');
    }
    if (size > maxEpubBytes) {
      throw const FormatException('EPUB 超过 300MB 上限。');
    }

    final path = picked.path;
    late final Map<String, Object?> result;
    if (path != null) {
      result = await Isolate.run<Map<String, Object?>>(() async {
        final bytes = await File(path).readAsBytes();
        final meta = EpubParserService.parseMetadataBytes(bytes);
        final cover = EpubParserService.extractDefaultCoverBytes(bytes);
        return <String, Object?>{
          'valid': isLikelyEpubBytes(bytes),
          'sha256': sha256.convert(bytes).toString(),
          'size': bytes.length,
          'title': meta.title,
          'author': meta.author,
          'coverBytes': cover?.bytes,
          'coverExt': cover?.extension,
        };
      });
    } else {
      final bytes = await picked.readAsBytes();
      final meta = EpubParserService.parseMetadataBytes(bytes);
      final cover = EpubParserService.extractDefaultCoverBytes(bytes);
      result = <String, Object?>{
        'valid': isLikelyEpubBytes(bytes),
        'sha256': sha256.convert(bytes).toString(),
        'size': bytes.length,
        'title': meta.title,
        'author': meta.author,
        'coverBytes': cover?.bytes,
        'coverExt': cover?.extension,
      };
    }
    if (result['valid'] != true) {
      throw const FormatException('所选文件不是有效的 EPUB（缺少 container.xml）。');
    }

    final digest = result['sha256']! as String;
    final docs = await getApplicationDocumentsDirectory();
    final bookDir = Directory('${docs.path}/books');
    await bookDir.create(recursive: true);

    final target = File('${bookDir.path}/$digest.epub');
    if (!target.existsSync()) {
      if (path != null) {
        await File(path).copy(target.path);
      } else {
        final bytes = await picked.readAsBytes();
        await target.writeAsBytes(bytes, flush: true);
      }
    }

    final opfTitle = (result['title'] as String? ?? '').trim();
    final opfAuthor = (result['author'] as String? ?? '').trim();

    return PickedEpub(
      title: opfTitle.isNotEmpty ? opfTitle : _titleFromFileName(picked.name),
      author: opfAuthor,
      filePath: target.path,
      sha256: digest,
      sizeBytes: result['size']! as int,
      coverBytes: result['coverBytes'] as Uint8List?,
      coverExtension: result['coverExt'] as String?,
    );
  }

  String _titleFromFileName(String name) {
    final withoutExtension = name.replaceFirst(
      RegExp(r'\.epub$', caseSensitive: false),
      '',
    );
    return withoutExtension.trim().isEmpty ? 'Untitled' : withoutExtension.trim();
  }
}
