import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';
import 'package:path_provider/path_provider.dart';

import '../models/imported_book.dart';

class BookImportService {
  Future<ImportedBook?> pickAndImport() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const <String>['epub'],
    );
    if (picked == null) return null;

    final bytes = await picked.readAsBytes();
    final digest = sha256.convert(bytes).toString();
    final docs = await getApplicationDocumentsDirectory();
    final bookDir = Directory('${docs.path}/books');
    await bookDir.create(recursive: true);

    final target = File('${bookDir.path}/$digest.epub');
    if (!target.existsSync()) {
      await target.writeAsBytes(bytes, flush: true);
    }

    final title = _titleFromFileName(picked.name);
    return ImportedBook(
      id: digest.substring(0, 16),
      title: title,
      filePath: target.path,
      sha256: digest,
      sizeBytes: bytes.length,
      source: EpubSource.fromFile(target),
    );
  }

  String _titleFromFileName(String name) {
    final withoutExtension = name.replaceFirst(RegExp(r'\.epub$', caseSensitive: false), '');
    return withoutExtension.trim().isEmpty ? 'Untitled' : withoutExtension.trim();
  }
}
