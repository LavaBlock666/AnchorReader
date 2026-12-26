import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../core/db/app_database.dart';
import '../../domain/library/shelf_sort.dart';
import '../../domain/reader/typography/font_config.dart';
import '../../domain/reader/interaction/lookup_menu.dart';
import '../../domain/reader/navigation/reader_annotations.dart';
import '../../domain/reader/typography/reader_display_config.dart';
import '../../domain/reader/typography/reader_preferences.dart';
import '../../domain/reader/translation/translation_block_style.dart';
import '../../domain/reader/translation/translation_typography.dart';
import '../../domain/reader/typography/typography_settings.dart';
import '../../domain/theme/app_theme_config.dart';
import '../../domain/translation/model_runtime_config.dart';
import '../../domain/translation/translation_options_config.dart';
import '../models/shelf_book.dart';
import '../services/epub/book_import_service.dart';
import '../services/epub/epub_document_cache.dart';
import '../services/epub/epub_parser_service.dart';
import 'post_replace_repository.dart';
import 'translation_preferences_repository.dart';
import 'worldbook_repository.dart';

class BookRepository {
  BookRepository(
    this._db, {
    this._coversDirectoryBuilder,
  });

  final AppDatabase _db;
  final Directory Function()? _coversDirectoryBuilder;
  static const _uuid = Uuid();

  static const sampleAsset = 'assets/fixtures/anchor_sample.epub';
  static const sampleTitle = 'AnchorReader P0 Sample';
  static const sampleAuthor = 'AnchorReader';
  static const defaultFontSize = 18.0;
  static const minFontSize = 16.0;
  static const maxFontSize = 40.0;
  static const _sampleSeededKey = 'sample_seeded';
  static const _fontSizeKey = ReaderPreferences.fontSizeKey;
  static const _typographyKey = ReaderPreferences.typographyKey;
  static const _flowKey = ReaderPreferences.flowKey;
  static const _styleKey = 'translation.style';
  static const _scrollSensitivityKey = 'reader.scroll_sensitivity';
  static const _keepTogetherKey = ReaderPreferences.keepTogetherKey;
  static const _toolbarHideKey = ReaderPreferences.toolbarHideKey;
  static const _tapZoneKey = 'reader.tap_zone_percent';
  static const _volumePagingKey = ReaderPreferences.volumePagingKey;
  static const _gesturesKey = 'reader.gestures';
  static const _doubleTapKey = ReaderPreferences.doubleTapKey;
  static const _edgePagingKey = ReaderPreferences.edgePagingKey;
  static const _edgeLeftNextKey = ReaderPreferences.edgeLeftNextKey;
  static const _showTopKey = ReaderPreferences.showTopKey;
  static const _showBottomKey = ReaderPreferences.showBottomKey;
  static const _statusBarModeKey = ReaderPreferences.statusBarModeKey;
  static const _topInfoPlacementKey = ReaderPreferences.topInfoPlacementKey;
  static const _bottomInfoLayoutKey = ReaderPreferences.bottomInfoLayoutKey;
  static const _scrollInfoModeKey = ReaderPreferences.scrollInfoModeKey;
  static const _themeKey = ReaderPreferences.themeKey;
  static const _customThemeKey = ReaderPreferences.customThemeKey;
  static const _uiFontKey = ReaderPreferences.uiFontKey;
  static const _uiFontScaleKey = ReaderPreferences.uiFontScaleKey;
  static const _translationBlockStyleKey =
      ReaderPreferences.translationBlockStyleKey;
  static const _translationTypographyKey =
      ReaderPreferences.translationTypographyKey;
  static const _lookupMenusKey = 'reader.lookup_menus';
  static const _lookupSizeKey = 'reader.lookup_size';
  static const _brightnessKey = ReaderPreferences.brightnessKey;
  static const _scrollInertiaKey = 'reader.scroll_inertia';
  static const _translationModeKey = ReaderPreferences.translationModeKey;
  static const _hideTranslationsKey = ReaderPreferences.hideTranslationsKey;
  static const _translationQueueSizeKey =
      ReaderPreferences.translationQueueSizeKey;
  static const _quickLookupKey = ReaderPreferences.quickLookupKey;
  static const _suppressShortLinksKey = ReaderPreferences.suppressShortLinksKey;
  static const _advancedModeKey = ReaderPreferences.advancedModeKey;
  static const _translationDebugButtonKey =
      ReaderPreferences.translationDebugButtonKey;
  static const _defaultHighlightColorKey =
      ReaderPreferences.defaultHighlightColorKey;
  static const _modelRuntimeConfigKey = ReaderPreferences.modelRuntimeConfigKey;
  static const _translationOptionsKey = ReaderPreferences.translationOptionsKey;
  static const _shelfSortKey = ShelfSortConfig.settingKey;
  static String _paragraphRepairKey(String bookId) =>
      'book.paragraph_repair.$bookId';

  Stream<List<ShelfBook>> watchShelf() {
    final query = _db.select(_db.books).join([
      leftOuterJoin(
        _db.readingProgress,
        _db.readingProgress.bookId.equalsExp(_db.books.id),
      ),
      leftOuterJoin(
        _db.collections,
        _db.collections.id.equalsExp(_db.books.collectionId),
      ),
    ]);
    query.orderBy([
      OrderingTerm(
        expression: _db.books.lastOpenedAt,
        mode: OrderingMode.desc,
      ),
      OrderingTerm(expression: _db.books.addedAt, mode: OrderingMode.desc),
    ]);

    return query.watch().map((rows) {
      return [
        for (final row in rows)
          _mapBook(
            row.readTable(_db.books),
            row.readTableOrNull(_db.readingProgress),
            row.readTableOrNull(_db.collections),
          ),
      ];
    });
  }

  Future<ShelfSortConfig> getShelfSort() async {
    return ShelfSortConfig.decode(await _db.setting(_shelfSortKey));
  }

  Stream<ShelfSortConfig> watchShelfSort() {
    return (_db.select(_db.appSettings)
          ..where((s) => s.key.equals(_shelfSortKey)))
        .watchSingleOrNull()
        .map((row) => ShelfSortConfig.decode(row?.value));
  }

  Future<void> setShelfSort(ShelfSortConfig config) {
    return _db.setSetting(_shelfSortKey, config.encode());
  }

  Stream<List<CollectionRow>> watchCollections() {
    final query = _db.select(_db.collections)
      ..orderBy([
        (collection) => OrderingTerm(expression: collection.createdAt),
      ]);
    return query.watch();
  }

  Future<List<CollectionRow>> collections() async {
    final query = _db.select(_db.collections)
      ..orderBy([
        (collection) => OrderingTerm(expression: collection.createdAt),
      ]);
    return query.get();
  }

  Future<CollectionRow> createCollection(String name) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('合集名称不能为空。');
    final now = DateTime.now();
    final id = _uuid.v4();
    await _db.into(_db.collections).insert(
      CollectionsCompanion.insert(
        id: id,
        name: clean,
        createdAt: now,
        updatedAt: now,
      ),
    );
    return (_db.select(_db.collections)
          ..where((collection) => collection.id.equals(id)))
        .getSingle();
  }

  Future<void> renameCollection(String id, String name) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('合集名称不能为空。');
    await (_db.update(_db.collections)
          ..where((collection) => collection.id.equals(id)))
        .write(
          CollectionsCompanion(
            name: Value(clean),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }

  Future<void> deleteCollection(String id) async {
    await (_db.delete(_db.collections)
          ..where((collection) => collection.id.equals(id)))
        .go();
    await WorldbookRepository(_db).deleteForCollection(id);
    await TranslationPreferencesRepository(_db).deleteForCollection(id);
    await PostReplaceRepository(_db).deleteForCollection(id);
  }

  Future<void> moveBook(String bookId, String? collectionId) async {
    await (_db.update(_db.books)..where((book) => book.id.equals(bookId)))
        .write(BooksCompanion(collectionId: Value(collectionId)));
  }

  Future<void> deleteBook(String bookId) async {
    final book = await _db.bookById(bookId);
    if (book == null) return;

    final bookTerms = await (_db.select(_db.glossaryTerms)
          ..where((term) => term.bookId.equals(bookId)))
        .get();
    final sources = bookTerms.map((term) => term.source).toSet();
    final legacyFavorites = await (_db.select(_db.wordFavorites)
          ..where((row) => row.bookId.equals(bookId)))
        .get();

    await (_db.delete(_db.books)..where((row) => row.id.equals(bookId))).go();

    Future<bool> hasRemainingTerm(String word) async {
      final rows = await (_db.select(_db.glossaryTerms)
            ..where((term) => term.source.lower().equals(word.toLowerCase()))
            ..limit(1))
          .get();
      return rows.isNotEmpty;
    }

    Future<void> removeWordData(String word) async {
      if (await hasRemainingTerm(word)) return;
      await (_db.delete(_db.wordFavorites)
            ..where((row) => row.word.equals(word)))
          .go();
      final escaped = word
          .replaceAll('\\', '\\\\')
          .replaceAll('%', '\\%')
          .replaceAll('_', '\\_');
      await _db.customStatement(
        "DELETE FROM app_settings WHERE key LIKE ? ESCAPE '\\'",
        ['word.note.%.$escaped'],
      );
    }

    for (final source in sources) {
      await removeWordData(source);
    }
    for (final favorite in legacyFavorites) {
      await removeWordData(favorite.word);
    }
    await (_db.delete(_db.appSettings)
          ..where(
            (s) =>
                s.key.equals(_customTitleKey(bookId)) |
                s.key.equals(_metadataSyncedKey(bookId)) |
                s.key.equals(_coverCustomKey(bookId)) |
                s.key.equals(_coverSyncedKey(bookId)) |
                s.key.equals('translation.mode.$bookId') |
                s.key.equals(_paragraphRepairKey(bookId)) |
                s.key.equals(WorldbookRepository.bookKey(bookId)) |
                s.key.equals(WorldbookRepository.enabledKey(bookId)) |
                s.key.equals(TranslationPreferencesRepository.bookKey(bookId)) |
                s.key.equals(PostReplaceRepository.bookKey(bookId)),
          ))
        .go();

    await _deletePrivateCoverFile(book.coverPath);

    try {
      final docs = await getApplicationDocumentsDirectory();
      final overlayFile = File('${docs.path}/book_overlays/$bookId.json');
      if (await overlayFile.exists()) {
        await overlayFile.delete();
      }
    } catch (_) {}

    // Only delete the app's private copy. Never touch an imported original.
    try {
      final docs = await getApplicationDocumentsDirectory();
      final booksDir = Directory('${docs.path}/books').absolute;
      final file = File(book.filePath).absolute;
      final prefix = '${booksDir.path}${Platform.pathSeparator}';
      if (file.path.startsWith(prefix) && await file.exists()) {
        await file.delete();
      }
      unawaited(EpubDocumentCache.instance.invalidate(book.filePath));
    } catch (_) {
      // The database row is gone; leave an unreadable private file alone.
    }
  }

  Future<ShelfBook?> findBook(String id) async {
    final book = await _db.bookById(id);
    if (book == null) return null;
    final progress = await _db.progressFor(id);
    final collection = book.collectionId == null
        ? null
        : await (_db.select(_db.collections)
              ..where(
                (collection) => collection.id.equals(book.collectionId!),
              ))
            .getSingleOrNull();
    return _mapBook(book, progress, collection);
  }

  Future<ShelfBook?> findSampleBook() async {
    final book = await _db.bookBySha256(await _sampleSha256());
    if (book == null) return null;
    final collection = book.collectionId == null
        ? null
        : await (_db.select(_db.collections)
              ..where(
                (collection) => collection.id.equals(book.collectionId!),
              ))
            .getSingleOrNull();
    return _mapBook(
      book,
      await _db.progressFor(book.id),
      collection,
    );
  }

  Future<void> ensureSampleBook() async {
    if (await _db.setting(_sampleSeededKey) == '1') return;

    final data = await rootBundle.load(sampleAsset);
    final bytes = data.buffer.asUint8List();
    final digest = sha256.convert(bytes).toString();
    final booksDir = await _booksDirectory();
    final target = File('${booksDir.path}/$digest.epub');
    if (!target.existsSync()) {
      await target.writeAsBytes(bytes, flush: true);
    }

    final existing = await _db.bookBySha256(digest);
    if (existing == null) {
      await _db.insertBook(
        BooksCompanion.insert(
          id: digest.substring(0, 16),
          title: sampleTitle,
          author: const Value(sampleAuthor),
          filePath: target.path,
          fileSha256: digest,
          fileSize: bytes.length,
          addedAt: DateTime.now(),
        ),
      );
    }
    await _db.setSetting(_sampleSeededKey, '1');
  }

  Future<ShelfBook> importPicked(PickedEpub picked) async {
    final existing = await _db.bookBySha256(picked.sha256);
    if (existing != null) {
      return await findBook(existing.id) ??
          _mapBook(existing, await _db.progressFor(existing.id), null);
    }

    final id = picked.sha256.substring(0, 16);
    await _db.insertBook(
      BooksCompanion.insert(
        id: id,
        title: picked.title,
        author: Value(picked.author),
        filePath: picked.filePath,
        fileSha256: picked.sha256,
        fileSize: picked.sizeBytes,
        addedAt: DateTime.now(),
      ),
    );
    if (picked.author.isNotEmpty) {
      await _db.setSetting(_metadataSyncedKey(id), '1');
    }
    final coverBytes = picked.coverBytes;
    if (coverBytes != null && coverBytes.isNotEmpty) {
      await setBookCoverBytes(
        bookId: id,
        bytes: coverBytes,
        extension: picked.coverExtension ?? 'jpg',
        markCustom: false,
      );
    } else {
      await _db.setSetting(_coverSyncedKey(id), '1');
    }
    final book = await _db.bookById(id);
    if (book == null) {
      throw StateError('导入后无法读取书籍记录。');
    }
    return _mapBook(book, null, null);
  }

  static String _customTitleKey(String bookId) => 'book.custom_title.$bookId';
  static String _metadataSyncedKey(String bookId) =>
      'book.metadata_synced.$bookId';
  static String _coverCustomKey(String bookId) => 'book.cover_custom.$bookId';
  static String _coverSyncedKey(String bookId) => 'book.cover_synced.$bookId';

  static String _normalizeCoverExtension(String extension) {
    final clean = extension.trim().toLowerCase().replaceFirst('.', '');
    if (clean == 'jpeg') return 'jpg';
    if (const {'jpg', 'png', 'gif', 'webp', 'bmp'}.contains(clean)) {
      return clean;
    }
    return 'jpg';
  }

  Future<Directory> _coversDirectory() async {
    final override = _coversDirectoryBuilder?.call();
    if (override != null) {
      await override.create(recursive: true);
      return override;
    }
    final docs = await getApplicationDocumentsDirectory();
    final directory = Directory('${docs.path}/covers');
    await directory.create(recursive: true);
    return directory;
  }

  Future<void> _deletePrivateCoverFile(
    String? path, {
    String? keepPath,
  }) async {
    if (path == null || path.isEmpty || path == keepPath) return;
    try {
      final coversDir = (await _coversDirectory()).absolute;
      final file = File(path).absolute;
      if (p.isWithin(p.normalize(coversDir.path), p.normalize(file.path)) &&
          await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  Future<String> setBookCoverBytes({
    required String bookId,
    required Uint8List bytes,
    required String extension,
    bool markCustom = true,
  }) async {
    final existing = await _db.bookById(bookId);
    final dir = await _coversDirectory();
    final ext = _normalizeCoverExtension(extension);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final target = File(p.join(dir.path, '${bookId}_$stamp.$ext'));
    await target.writeAsBytes(bytes, flush: true);
    await _db.updateBookCover(bookId, target.path);
    await _deletePrivateCoverFile(existing?.coverPath, keepPath: target.path);
    await _db.setSetting(_coverSyncedKey(bookId), '1');
    if (markCustom) {
      await _db.setSetting(_coverCustomKey(bookId), '1');
    } else {
      await (_db.delete(_db.appSettings)
            ..where((s) => s.key.equals(_coverCustomKey(bookId))))
          .go();
    }
    return target.path;
  }

  Future<void> clearBookCover(String bookId, {bool markCustom = true}) async {
    final existing = await _db.bookById(bookId);
    await _db.updateBookCover(bookId, null);
    await _deletePrivateCoverFile(existing?.coverPath);
    await _db.setSetting(_coverSyncedKey(bookId), '1');
    if (markCustom) {
      await _db.setSetting(_coverCustomKey(bookId), '1');
    } else {
      await (_db.delete(_db.appSettings)
            ..where((s) => s.key.equals(_coverCustomKey(bookId))))
          .go();
    }
  }

  Future<bool> resetBookCoverToDefault(String bookId) async {
    final book = await _db.bookById(bookId);
    if (book == null) return false;
    await (_db.delete(_db.appSettings)
          ..where((s) => s.key.equals(_coverCustomKey(bookId))))
        .go();
    final file = File(book.filePath);
    if (!file.existsSync()) {
      await clearBookCover(bookId, markCustom: false);
      return false;
    }
    final path = file.path;
    final extracted = await Isolate.run<EpubExtractedImage?>(() async {
      final bytes = await File(path).readAsBytes();
      return EpubParserService.extractDefaultCoverBytes(bytes);
    });
    if (extracted == null) {
      await clearBookCover(bookId, markCustom: false);
      return false;
    }
    await setBookCoverBytes(
      bookId: bookId,
      bytes: extracted.bytes,
      extension: extracted.extension,
      markCustom: false,
    );
    return true;
  }

  Future<bool> hasCustomTitle(String bookId) async {
    return (await _db.setting(_customTitleKey(bookId))) == '1';
  }

  Future<void> renameBook(String bookId, String title) async {
    final clean = title.trim();
    if (clean.isEmpty) throw ArgumentError('书籍名称不能为空。');
    await _db.updateBookMetadata(bookId: bookId, title: clean);
    await _db.setSetting(_customTitleKey(bookId), '1');
  }

  Future<void> backfillMissingMetadata() async {
    final books = await _db.select(_db.books).get();
    for (final book in books) {
      final metaDone = await _db.setting(_metadataSyncedKey(book.id)) == '1';
      final customCover = await _db.setting(_coverCustomKey(book.id)) == '1';
      final coverSynced = await _db.setting(_coverSyncedKey(book.id)) == '1';
      final brokenCover = !customCover &&
          book.coverPath != null &&
          book.coverPath!.isNotEmpty &&
          !File(book.coverPath!).existsSync();
      final needCover = !customCover && (!coverSynced || brokenCover);
      if (metaDone && !needCover) continue;

      final file = File(book.filePath);
      if (!file.existsSync()) continue;
      try {
        final path = file.path;
        if (!metaDone) {
          final meta = await Isolate.run<EpubMetadata>(() async {
            final bytes = await File(path).readAsBytes();
            return EpubParserService.parseMetadataBytes(bytes);
          });
          final custom = await hasCustomTitle(book.id);
          final nextTitle = !custom && meta.title.isNotEmpty ? meta.title : null;
          final nextAuthor = meta.author.isNotEmpty ? meta.author : null;
          if (nextTitle != null || nextAuthor != null) {
            await updateMetadata(book.id, title: nextTitle, author: nextAuthor);
          }
          await _db.setSetting(_metadataSyncedKey(book.id), '1');
        }
        if (needCover) {
          final cover = await Isolate.run<EpubExtractedImage?>(() async {
            final bytes = await File(path).readAsBytes();
            return EpubParserService.extractDefaultCoverBytes(bytes);
          });
          if (cover != null) {
            await setBookCoverBytes(
              bookId: book.id,
              bytes: cover.bytes,
              extension: cover.extension,
              markCustom: false,
            );
          } else {
            await _db.setSetting(_coverSyncedKey(book.id), '1');
          }
        }
      } catch (_) {}
    }
  }

  Future<void> markOpened(String bookId) {
    return _db.touchBook(bookId, DateTime.now());
  }

  Future<void> updateMetadata(
    String bookId, {
    String? title,
    String? author,
  }) async {
    final cleanTitle = title?.trim();
    final cleanAuthor = author?.trim();
    await _db.updateBookMetadata(
      bookId: bookId,
      title: cleanTitle == null || cleanTitle.isEmpty ? null : cleanTitle,
      author: cleanAuthor == null || cleanAuthor.isEmpty ? null : cleanAuthor,
    );
  }

  Future<void> saveProgress({
    required String bookId,
    required String cfi,
    required double progress,
    String? cfiEnd,
    String? chapterTitle,
  }) {
    return _db.saveProgress(
      ReadingProgressCompanion.insert(
        bookId: bookId,
        cfi: cfi,
        cfiEnd: Value(cfiEnd),
        progress: Value(progress.clamp(0, 1).toDouble()),
        chapterTitle: Value(chapterTitle),
        updatedAt: DateTime.now(),
      ),
    );
  }

  Future<double> getToolbarHideSeconds() async {
    final raw = await _db.setting(_toolbarHideKey);
    return (double.tryParse(raw ?? '') ?? 3).clamp(0, 10).toDouble();
  }

  Future<void> setToolbarHideSeconds(double value) =>
      _db.setSetting(_toolbarHideKey, value.clamp(0, 10).toStringAsFixed(1));

  Future<double> getTapZonePercent() async {
    final raw = await _db.setting(_tapZoneKey);
    return (double.tryParse(raw ?? '') ?? 15).clamp(5, 40).toDouble();
  }

  Future<void> setTapZonePercent(double value) =>
      _db.setSetting(_tapZoneKey, value.clamp(5, 40).toStringAsFixed(0));

  Future<bool> getVolumePaging() async {
    return await _db.setting(_volumePagingKey) != '0';
  }

  Future<void> setVolumePaging(bool value) =>
      _db.setSetting(_volumePagingKey, value ? '1' : '0');

  Future<bool> getEdgePaging() async =>
      await _db.setting(_edgePagingKey) != '0';

  Future<void> setEdgePaging(bool value) =>
      _db.setSetting(_edgePagingKey, value ? '1' : '0');

  Future<bool> getEdgeLeftNext() async =>
      await _db.setting(_edgeLeftNextKey) == '1';

  Future<void> setEdgeLeftNext(bool value) =>
      _db.setSetting(_edgeLeftNextKey, value ? '1' : '0');

  Future<bool> getQuickLookup() async =>
      await _db.setting(_quickLookupKey) != '0';

  Future<void> setQuickLookup(bool value) =>
      _db.setSetting(_quickLookupKey, value ? '1' : '0');

  Future<bool> getSuppressShortLinks() async =>
      await _db.setting(_suppressShortLinksKey) != '0';

  Future<void> setSuppressShortLinks(bool value) =>
      _db.setSetting(_suppressShortLinksKey, value ? '1' : '0');

  Future<bool> getGlobalTranslationMode() async =>
      await _db.setting(_translationModeKey) == '1';

  Future<void> setGlobalTranslationMode(bool value) =>
      _db.setSetting(_translationModeKey, value ? '1' : '0');

  Future<bool> getTranslationMode(String bookId) async {
    final global = await _db.setting(_translationModeKey);
    if (global != null) return global == '1';
    return await _db.setting('translation.mode.$bookId') == '1';
  }

  Future<void> setTranslationMode(String bookId, bool value) async {
    final encoded = value ? '1' : '0';
    await _db.setSetting(_translationModeKey, encoded);
    await _db.setSetting('translation.mode.$bookId', encoded);
  }

  Future<bool> getHideTranslations() async =>
      await _db.setting(_hideTranslationsKey) == '1';

  Future<void> setHideTranslations(bool value) =>
      _db.setSetting(_hideTranslationsKey, value ? '1' : '0');

  Future<int> getTranslationQueueSize() async {
    final raw = await _db.setting(_translationQueueSizeKey);
    final parsed = int.tryParse(raw ?? '');
    return (parsed ?? ReaderPreferences.defaultTranslationQueueSize).clamp(
      ReaderPreferences.minTranslationQueueSize,
      ReaderPreferences.maxTranslationQueueSize,
    );
  }

  Future<void> setTranslationQueueSize(int value) {
    final clamped = value.clamp(
      ReaderPreferences.minTranslationQueueSize,
      ReaderPreferences.maxTranslationQueueSize,
    );
    return _db.setSetting(_translationQueueSizeKey, clamped.toString());
  }

  Future<ModelRuntimeConfig> getModelRuntimeConfig() async =>
      ModelRuntimeConfig.parse(await _db.setting(_modelRuntimeConfigKey));

  Future<void> setModelRuntimeConfig(ModelRuntimeConfig config) =>
      _db.setSetting(_modelRuntimeConfigKey, config.encode());

  Future<TranslationOptionsConfig> getTranslationOptions() async =>
      TranslationOptionsConfig.parse(await _db.setting(_translationOptionsKey));

  Future<void> setTranslationOptions(TranslationOptionsConfig config) =>
      _db.setSetting(_translationOptionsKey, config.encode());

  Future<void> applyModelPerformancePreset(
    TranslationPerformancePreset preset, {
    bool syncQueueSize = true,
  }) async {
    final current = await getModelRuntimeConfig();
    final next = current.applyPreset(preset);
    await setModelRuntimeConfig(next);
    if (syncQueueSize) {
      await setTranslationQueueSize(next.recommendedQueueSize);
    }
  }

  Stream<ReaderPreferences> watchReaderPreferences() =>
      _db.watchAllSettings().map(ReaderPreferences.fromSettingsMap);

  Future<ReaderPreferences> getReaderPreferences() async =>
      ReaderPreferences.fromSettingsMap(await _db.allSettings());

  Future<ReaderInteractionBundle> loadReaderInteractionBundle(
    String bookId,
  ) async {
    final map = await _db.allSettings();
    final preferences = ReaderPreferences.fromSettingsMap(map);
    final globalMode = map[_translationModeKey];
    final bookTranslationMode = globalMode != null
        ? globalMode == '1'
        : map['translation.mode.$bookId'] == '1';
    return ReaderInteractionBundle(
      preferences: preferences,
      bookTranslationMode: bookTranslationMode,
      gesturesRaw: map[_gesturesKey],
      lookupMenusRaw: map[_lookupMenusKey],
      lookupSizeRaw: map[_lookupSizeKey],
    );
  }

  Future<bool> getShowTopInfo() async =>
      (await getTopInfoPlacement()) != TopInfoPlacement.hidden;

  Future<void> setShowTopInfo(bool value) async {
    await _db.setSetting(_showTopKey, value ? '1' : '0');
    await _db.setSetting(
      _topInfoPlacementKey,
      value ? TopInfoPlacement.pageTop.id : TopInfoPlacement.hidden.id,
    );
  }

  Future<bool> getShowBottomInfo() async =>
      (await getBottomInfoLayout()) != BottomInfoLayout.hidden;

  Future<void> setShowBottomInfo(bool value) async {
    await _db.setSetting(_showBottomKey, value ? '1' : '0');
    await _db.setSetting(
      _bottomInfoLayoutKey,
      value ? BottomInfoLayout.centered.id : BottomInfoLayout.hidden.id,
    );
  }

  Future<StatusBarMode> getStatusBarMode() async =>
      StatusBarMode.fromId(await _db.setting(_statusBarModeKey));

  Future<void> setStatusBarMode(StatusBarMode mode) =>
      _db.setSetting(_statusBarModeKey, mode.id);

  Future<TopInfoPlacement> getTopInfoPlacement() async {
    final raw = await _db.setting(_topInfoPlacementKey);
    if (raw != null) return TopInfoPlacement.fromId(raw);
    return await _db.setting(_showTopKey) == '0'
        ? TopInfoPlacement.hidden
        : TopInfoPlacement.pageTop;
  }

  Future<void> setTopInfoPlacement(TopInfoPlacement placement) async {
    await _db.setSetting(_topInfoPlacementKey, placement.id);
    await _db.setSetting(
      _showTopKey,
      placement == TopInfoPlacement.hidden ? '0' : '1',
    );
  }

  Future<BottomInfoLayout> getBottomInfoLayout() async {
    final raw = await _db.setting(_bottomInfoLayoutKey);
    if (raw != null) return BottomInfoLayout.fromId(raw);
    return await _db.setting(_showBottomKey) == '0'
        ? BottomInfoLayout.hidden
        : BottomInfoLayout.centered;
  }

  Future<void> setBottomInfoLayout(BottomInfoLayout layout) async {
    await _db.setSetting(_bottomInfoLayoutKey, layout.id);
    await _db.setSetting(
      _showBottomKey,
      layout == BottomInfoLayout.hidden ? '0' : '1',
    );
  }

  Future<ScrollInfoMode> getScrollInfoMode() async =>
      ScrollInfoMode.fromId(await _db.setting(_scrollInfoModeKey));

  Future<void> setScrollInfoMode(ScrollInfoMode mode) =>
      _db.setSetting(_scrollInfoModeKey, mode.id);

  Future<String> getDoubleTapAction() async =>
      await _db.setting(_doubleTapKey) ?? 'translate';

  Future<void> setDoubleTapAction(String value) =>
      _db.setSetting(_doubleTapKey, value);

  Future<String?> getGesturesRaw() => _db.setting(_gesturesKey);

  Future<String> getThemeId() async =>
      normalizeThemeId(await _db.setting(_themeKey));

  Future<void> setThemeId(String id) =>
      _db.setSetting(_themeKey, normalizeThemeId(id));

  Future<HighlightColor> getDefaultHighlightColor() async =>
      HighlightColor.fromId(await _db.setting(_defaultHighlightColorKey));

  Future<void> setDefaultHighlightColor(HighlightColor color) =>
      _db.setSetting(_defaultHighlightColorKey, color.id);

  Future<String> getUiFontId() async =>
      AppFontCatalog.migrateLegacyFontId(
        await _db.setting(_uiFontKey),
        fallback: AppFontCatalog.systemId,
      );

  Future<void> setUiFontId(String fontId) => _db.setSetting(
        _uiFontKey,
        fontId.trim().isEmpty ? AppFontCatalog.systemId : fontId.trim(),
      );

  Future<double> getUiFontScale() async {
    final raw = await _db.setting(_uiFontScaleKey);
    final parsed = double.tryParse(raw ?? '');
    return (parsed ?? ReaderPreferences.defaultUiFontScale)
        .clamp(
          ReaderPreferences.minUiFontScale,
          ReaderPreferences.maxUiFontScale,
        )
        .toDouble();
  }

  Future<void> setUiFontScale(double value) {
    final clamped = value
        .clamp(
          ReaderPreferences.minUiFontScale,
          ReaderPreferences.maxUiFontScale,
        )
        .toDouble();
    return _db.setSetting(_uiFontScaleKey, clamped.toStringAsFixed(2));
  }

  /// 恢复「阅读」页签全部默认设置，保留用户导入的字体与自定义主题配色。
  Future<void> resetReadingSettings() async {
    final currentTypo = await getTypography();
    final currentTrTypo = await getTranslationTypography();
    await _db.transaction(() async {
      await _db.setSetting(_themeKey, defaultThemeId);
      await _db.setSetting(_uiFontKey, AppFontCatalog.systemId);
      await _db.setSetting(
        _uiFontScaleKey,
        ReaderPreferences.defaultUiFontScale.toStringAsFixed(2),
      );
      await _db.setSetting(_fontSizeKey, defaultFontSize.toStringAsFixed(1));
      await _db.setSetting(
        _typographyKey,
        currentTypo
            .copyWith(
              fontId: TypographySettings.defaults.fontId,
              fontWeight: TypographySettings.defaults.fontWeight,
            )
            .encode(),
      );
      await _db.setSetting(
        _translationTypographyKey,
        currentTrTypo
            .copyWith(fontId: TranslationTypographyConfig.defaults.fontId)
            .encode(),
      );
      await _db.setSetting(_brightnessKey, '-1.00');
      await _db.setSetting(_showTopKey, '1');
      await _db.setSetting(_showBottomKey, '1');
      await _db.setSetting(_statusBarModeKey, StatusBarMode.native.id);
      await _db.setSetting(_topInfoPlacementKey, TopInfoPlacement.pageTop.id);
      await _db.setSetting(_bottomInfoLayoutKey, BottomInfoLayout.centered.id);
      await _db.setSetting(_scrollInfoModeKey, ScrollInfoMode.hidden.id);
      await _db.setSetting(_defaultHighlightColorKey, HighlightColor.amber.id);
      await _db.setSetting(_flowKey, 'paginated');
      await _db.setSetting(_volumePagingKey, '1');
      await _db.setSetting(_edgePagingKey, '1');
      await _db.setSetting(_edgeLeftNextKey, '0');
      await _db.setSetting(_toolbarHideKey, '3.0');
      await _db.setSetting(_quickLookupKey, '1');
      await _db.setSetting(_suppressShortLinksKey, '1');
    });
  }

  /// 恢复「排版」页签全部默认设置，保留字体选择（属于「阅读」页签）。
  Future<void> resetTypographySettings() async {
    final currentTypo = await getTypography();
    final currentTrTypo = await getTranslationTypography();
    final currentOptions = await getTranslationOptions();
    await _db.transaction(() async {
      await _db.setSetting(
        _typographyKey,
        TypographySettings.defaults
            .copyWith(
              fontId: currentTypo.fontId,
              fontWeight: currentTypo.fontWeight,
            )
            .encode(),
      );
      await _db.setSetting(_keepTogetherKey, '1');
      await _db.setSetting(
        _translationBlockStyleKey,
        TranslationBlockStyle.quote.id,
      );
      await _db.setSetting(
        _translationTypographyKey,
        TranslationTypographyConfig.defaults
            .copyWith(fontId: currentTrTypo.fontId)
            .encode(),
      );
      await _db.setSetting(
        _translationOptionsKey,
        currentOptions
            .copyWith(
              sentenceInterleaveDisplay:
                  TranslationOptionsConfig.defaults.sentenceInterleaveDisplay,
              retranslateSingleSentence:
                  TranslationOptionsConfig.defaults.retranslateSingleSentence,
              preserveInlineFormatTags:
                  TranslationOptionsConfig.defaults.preserveInlineFormatTags,
            )
            .encode(),
      );
    });
  }

  /// 恢复「翻译」页签全部默认设置，保留用户模型文件、术语库、世界书、自定义模板与排版选项。
  Future<void> resetTranslationSettings() async {
    final currentOptions = await getTranslationOptions();
    await _db.transaction(() async {
      await _db.setSetting(_translationModeKey, '0');
      await _db.setSetting(_hideTranslationsKey, '0');
      await _db.setSetting(_doubleTapKey, 'translate');
      await _db.setSetting(
        _translationQueueSizeKey,
        ReaderPreferences.defaultTranslationQueueSize.toString(),
      );
      await _db.setSetting(
        _modelRuntimeConfigKey,
        ModelRuntimeConfig.defaults.encode(),
      );
      await _db.setSetting(
        _translationOptionsKey,
        TranslationOptionsConfig.defaults
            .copyWith(
              customPromptTemplate: currentOptions.customPromptTemplate,
              modelPromptTemplates: currentOptions.modelPromptTemplates,
              modelFamilyOverrides: currentOptions.modelFamilyOverrides,
              sentenceInterleaveDisplay:
                  currentOptions.sentenceInterleaveDisplay,
              retranslateSingleSentence:
                  currentOptions.retranslateSingleSentence,
              preserveInlineFormatTags:
                  currentOptions.preserveInlineFormatTags,
            )
            .encode(),
      );
    });
  }

  Future<CustomThemeConfig> getCustomTheme() async =>
      CustomThemeConfig.parse(await _db.setting(_customThemeKey));

  Future<void> setCustomTheme(CustomThemeConfig config) =>
      _db.setSetting(_customThemeKey, config.encode());

  Future<void> resetCustomTheme() =>
      _db.setSetting(_customThemeKey, CustomThemeConfig.defaults.encode());

  Future<TranslationBlockStyle> getTranslationBlockStyle() async =>
      TranslationBlockStyle.fromId(
        await _db.setting(_translationBlockStyleKey),
      );

  Future<void> setTranslationBlockStyle(TranslationBlockStyle style) =>
      _db.setSetting(_translationBlockStyleKey, style.id);

  Future<TranslationTypographyConfig> getTranslationTypography() async =>
      TranslationTypographyConfig.parse(
        await _db.setting(_translationTypographyKey),
      );

  Future<void> setTranslationTypography(TranslationTypographyConfig config) =>
      _db.setSetting(_translationTypographyKey, config.encode());

  Future<String?> getLookupMenusRaw() => _db.setting(_lookupMenusKey);

  Future<void> setLookupMenusRaw(String raw) =>
      _db.setSetting(_lookupMenusKey, raw);

  Future<void> setLookupMenuConfig(LookupMenuConfig config) =>
      setLookupMenusRaw(config.encode());

  Future<String?> getLookupSizeRaw() => _db.setting(_lookupSizeKey);

  Future<void> setLookupSizeRaw(String raw) =>
      _db.setSetting(_lookupSizeKey, raw);

  Future<double> getBrightness() async {
    final raw = await _db.setting(_brightnessKey);
    return (double.tryParse(raw ?? '') ?? -1).clamp(-1, 1).toDouble();
  }

  Future<void> setBrightness(double value) =>
      _db.setSetting(_brightnessKey, value.toStringAsFixed(2));

  Future<bool> getKeepTranslationTogether() async {
    final raw = await _db.setting(_keepTogetherKey);
    return raw != '0';
  }

  Future<void> setKeepTranslationTogether(bool value) {
    return _db.setSetting(_keepTogetherKey, value ? '1' : '0');
  }

  Future<String?> getProgressCfi(String bookId) async {
    final progress = await _db.progressFor(bookId);
    return progress?.cfi;
  }

  Future<TypographySettings> getTypography() async {
    final raw = await _db.setting(_typographyKey);
    return TypographySettings.parse(raw);
  }

  Future<void> setTypography(TypographySettings settings) =>
      _db.setSetting(_typographyKey, settings.encode());

  Future<void> resetTypography() =>
      _db.setSetting(_typographyKey, TypographySettings.defaults.encode());

  Future<double> getFontSize() async {
    final raw = await _db.setting(_fontSizeKey);
    final parsed = double.tryParse(raw ?? '');
    return (parsed ?? defaultFontSize).clamp(minFontSize, maxFontSize).toDouble();
  }

  Future<void> setFontSize(double value) {
    final clamped = value.clamp(minFontSize, maxFontSize).toDouble();
    return _db.setSetting(_fontSizeKey, clamped.toStringAsFixed(1));
  }

  Future<bool> getVerticalScroll() async {
    return await _db.setting(_flowKey) == 'scrolled';
  }

  Future<void> setVerticalScroll(bool value) {
    return _db.setSetting(_flowKey, value ? 'scrolled' : 'paginated');
  }

  Future<bool> getAdvancedMode() async =>
      (await _db.setting(_advancedModeKey)) == '1';

  Future<void> setAdvancedMode(bool value) =>
      _db.setSetting(_advancedModeKey, value ? '1' : '0');

  Future<bool> getTranslationDebugButton() async =>
      (await _db.setting(_translationDebugButtonKey)) == '1';

  Future<void> setTranslationDebugButton(bool value) =>
      _db.setSetting(_translationDebugButtonKey, value ? '1' : '0');

  Future<bool> getBookParagraphRepair(String bookId) async =>
      (await _db.setting(_paragraphRepairKey(bookId))) == '1';

  Future<void> setBookParagraphRepair(String bookId, bool value) =>
      _db.setSetting(_paragraphRepairKey(bookId), value ? '1' : '0');

  /// 使用修补后的 EPUB 字节原子覆盖应用内书架副本并更新 SHA-256 与体积记录。
  Future<ShelfBook?> overwriteBookFile(
    String bookId,
    Uint8List patchedBytes,
  ) async {
    final row = await _db.bookById(bookId);
    if (row == null) return null;
    final digest = sha256.convert(patchedBytes).toString();
    final conflict = await _db.bookBySha256(digest);
    if (conflict != null && conflict.id != bookId) {
      throw StateError('修改后的书籍内容与书架中已有《${conflict.title}》重复，已取消覆盖。');
    }

    final targetFile = File(row.filePath);
    await targetFile.parent.create(recursive: true);
    final tmpFile = File('${row.filePath}.tmp');
    final backupFile = File('${row.filePath}.bak');
    var backupCreated = false;
    var replacedTarget = false;
    try {
      await tmpFile.writeAsBytes(patchedBytes, flush: true);
      if (await backupFile.exists()) {
        await backupFile.delete();
      }
      if (await targetFile.exists()) {
        await targetFile.rename(backupFile.path);
        backupCreated = true;
      }
      await tmpFile.rename(targetFile.path);
      replacedTarget = true;
      await _db.updateBookFileMetadata(
        bookId: bookId,
        fileSha256: digest,
        fileSize: patchedBytes.length,
      );
      if (backupCreated && await backupFile.exists()) {
        await backupFile.delete();
      }
    } catch (_) {
      if (await tmpFile.exists()) {
        try {
          await tmpFile.delete();
        } catch (_) {}
      }
      if (backupCreated && await backupFile.exists()) {
        try {
          if (replacedTarget && await targetFile.exists()) {
            await targetFile.delete();
          }
          await backupFile.rename(targetFile.path);
        } catch (_) {}
      }
      rethrow;
    }
    await EpubDocumentCache.instance.invalidate(row.filePath);
    return findBook(bookId);
  }

  Future<String?> getTranslationStyleId() {
    return _db.setting(_styleKey);
  }

  Future<void> setTranslationStyleId(String id) {
    return _db.setSetting(_styleKey, id);
  }

  Future<({double sensitivity, double inertia})> getScrollTuning() async {
    final sensitivity = double.tryParse(
      await _db.setting(_scrollSensitivityKey) ?? '',
    );
    final inertia = double.tryParse(
      await _db.setting(_scrollInertiaKey) ?? '',
    );
    return (
      sensitivity: (sensitivity ?? 1.0).clamp(0.5, 1.20).toDouble(),
      inertia: (inertia ?? 0.5).clamp(0.0, 1.0).toDouble(),
    );
  }

  Future<void> setScrollTuning({
    required double sensitivity,
    required double inertia,
  }) async {
    await _db.setSetting(
      _scrollSensitivityKey,
      sensitivity.clamp(0.5, 1.20).toStringAsFixed(2),
    );
    await _db.setSetting(
      _scrollInertiaKey,
      inertia.clamp(0.0, 1.0).toStringAsFixed(2),
    );
  }

  Future<Directory> _booksDirectory() async {
    final docs = await getApplicationDocumentsDirectory();
    final directory = Directory('${docs.path}/books');
    await directory.create(recursive: true);
    return directory;
  }

  Future<String> _sampleSha256() async {
    final data = await rootBundle.load(sampleAsset);
    return sha256.convert(data.buffer.asUint8List()).toString();
  }

  ShelfBook _mapBook(
    BookRow book,
    ReadingProgressRow? progress,
    CollectionRow? collection,
  ) {
    return ShelfBook(
      id: book.id,
      title: book.title,
      author: book.author,
      filePath: book.filePath,
      sha256: book.fileSha256,
      sizeBytes: book.fileSize,
      addedAt: book.addedAt,
      collectionId: book.collectionId,
      collectionName: collection?.name,
      coverPath: book.coverPath,
      lastOpenedAt: book.lastOpenedAt,
      cfi: progress?.cfi,
      cfiEnd: progress?.cfiEnd,
      progress: progress?.progress ?? 0,
      chapterTitle: progress?.chapterTitle,
    );
  }
}

@immutable
class ReaderInteractionBundle {
  const ReaderInteractionBundle({
    required this.preferences,
    required this.bookTranslationMode,
    required this.gesturesRaw,
    required this.lookupMenusRaw,
    required this.lookupSizeRaw,
  });

  final ReaderPreferences preferences;
  final bool bookTranslationMode;
  final String? gesturesRaw;
  final String? lookupMenusRaw;
  final String? lookupSizeRaw;
}
