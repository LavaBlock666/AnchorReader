import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';

class PickedEpub {
  const PickedEpub({
    required this.title,
    required this.filePath,
    required this.sha256,
    required this.sizeBytes,
  });

  final String title;
  final String filePath;
  final String sha256;
  final int sizeBytes;
}

class BookImportService {
  Future<PickedEpub?> pickAndCopy() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const <String>['epub'],
    );
    if (picked == null) return null;

    final bytes = await picked.readAsBytes();
    if (bytes.isEmpty) {
      throw const FormatException('所选 EPUB 为空。');
    }

    final digest = sha256.convert(bytes).toString();
    final docs = await getApplicationDocumentsDirectory();
    final bookDir = Directory('${docs.path}/books');
    await bookDir.create(recursive: true);

    final target = File('${bookDir.path}/$digest.epub');
    if (!target.existsSync()) {
      await target.writeAsBytes(bytes, flush: true);
    }

    return PickedEpub(
      title: _titleFromFileName(picked.name),
      filePath: target.path,
      sha256: digest,
      sizeBytes: bytes.length,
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
