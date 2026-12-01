import 'dart:io';

import 'package:flutter_epub_viewer/flutter_epub_viewer.dart';

/// A persisted book plus its latest reading progress.
class ShelfBook {
  const ShelfBook({
    required this.id,
    required this.title,
    required this.author,
    required this.filePath,
    required this.sha256,
    required this.sizeBytes,
    required this.addedAt,
    this.collectionId,
    this.collectionName,
    this.lastOpenedAt,
    this.cfi,
    this.cfiEnd,
    this.progress = 0,
    this.chapterTitle,
  });

  final String id;
  final String title;
  final String author;
  final String filePath;
  final String sha256;
  final int sizeBytes;
  final DateTime addedAt;
  final String? collectionId;
  final String? collectionName;
  final DateTime? lastOpenedAt;
  final String? cfi;
  final String? cfiEnd;
  final double progress;
  final String? chapterTitle;

  EpubSource get source => EpubSource.fromFile(File(filePath));

  String get shortHash =>
      sha256.length >= 12 ? sha256.substring(0, 12) : sha256;

  String get authorLabel => author.trim().isEmpty ? '未知作者' : author;

  String get collectionLabel => collectionName ?? '未分类';

  String get progressLabel => '${(progress * 100).toStringAsFixed(1)}%';

  String get sizeLabel {
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeBytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
}
