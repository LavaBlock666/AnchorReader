import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';

class ImportedBook {
  const ImportedBook({
    required this.id,
    required this.title,
    required this.filePath,
    required this.sha256,
    required this.sizeBytes,
    required this.source,
  });

  final String id;
  final String title;
  final String filePath;
  final String sha256;
  final int sizeBytes;
  final EpubSource source;

  String get shortHash => sha256.substring(0, 12);
}
