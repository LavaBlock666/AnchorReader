import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../../domain/reader/epub/book_edit_overlay.dart';

class BookEditOverlayStore {
  BookEditOverlayStore({
    this.directoryBuilder,
  });

  final Future<Directory> Function()? directoryBuilder;

  Future<Directory> _overlayDir() async {
    final base = directoryBuilder != null
        ? await directoryBuilder!()
        : await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/book_overlays');
    await dir.create(recursive: true);
    return dir;
  }

  Future<File> _fileFor(String bookId) async {
    final dir = await _overlayDir();
    final safeId = bookId.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    return File('${dir.path}/$safeId.json');
  }

  Future<BookEditOverlay?> load(String bookId) async {
    try {
      final file = await _fileFor(bookId);
      if (!await file.exists()) return null;
      return BookEditOverlay.parse(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  Future<void> save(BookEditOverlay overlay) async {
    final file = await _fileFor(overlay.bookId);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(overlay.encode(), flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await tmp.rename(file.path);
  }

  Future<void> delete(String bookId) async {
    try {
      final file = await _fileFor(bookId);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }
}
