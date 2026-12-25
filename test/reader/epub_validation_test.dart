import 'dart:convert';

import 'package:anchor_reader/data/services/epub/book_import_service.dart';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

List<int> buildZip(Map<String, String> entries) {
  final archive = Archive();
  for (final entry in entries.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return ZipEncoder().encode(archive);
}

void main() {
  test('accepts a zip with container.xml and rootfile', () {
    final bytes = buildZip({
      'META-INF/container.xml':
          '<container><rootfiles><rootfile full-path="content.opf"/></rootfiles></container>',
    });
    expect(BookImportService.isLikelyEpubBytes(bytes), isTrue);
  });

  test('rejects plain bytes', () {
    expect(
      BookImportService.isLikelyEpubBytes(utf8.encode('not an epub')),
      isFalse,
    );
  });

  test('rejects a zip without container.xml', () {
    final bytes = buildZip({'content.opf': '<package/>'});
    expect(BookImportService.isLikelyEpubBytes(bytes), isFalse);
  });
}
