import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/db/app_database.dart';
import '../data/models/shelf_book.dart';
import '../data/repositories/book_repository.dart';
import '../data/repositories/glossary_repository.dart';
import '../data/repositories/note_repository.dart';
import '../data/repositories/post_replace_repository.dart';
import '../data/repositories/reader_annotation_repository.dart';
import '../data/repositories/translation_preferences_repository.dart';
import '../data/repositories/translation_repository.dart';
import '../data/repositories/word_favorites_repository.dart';
import '../data/repositories/worldbook_repository.dart';
import '../data/services/system/app_data_export_service.dart';
import '../data/services/system/custom_font_service.dart';
import '../data/services/translation/llama_translation_engine.dart';
import '../data/services/dictionary/lookup_token_rules_store.dart';
import '../data/services/translation/model_manager.dart';
import '../data/services/dictionary/dictionary_service.dart';
import '../data/services/translation/translation_service.dart';
import '../domain/glossary/glossary_term.dart';
import '../domain/library/shelf_sort.dart';
import '../domain/notes/unified_note.dart';
import '../domain/translation/post_replace_rules.dart';
import '../domain/translation/translation_preference.dart';
import '../domain/reader/typography/font_config.dart';
import '../domain/reader/typography/reader_preferences.dart';
import '../domain/theme/app_theme_config.dart';

final databaseProvider = Provider<AppDatabase>((ref) {
  final database = AppDatabase();
  ref.onDispose(database.close);
  return database;
});

final bookRepositoryProvider = Provider<BookRepository>((ref) {
  return BookRepository(ref.watch(databaseProvider));
});

final noteRepositoryProvider = Provider<NoteRepository>((ref) {
  return NoteRepository(ref.watch(databaseProvider));
});

final readerAnnotationRepositoryProvider =
    Provider<ReaderAnnotationRepository>((ref) {
  return ReaderAnnotationRepository(ref.watch(databaseProvider));
});

final glossaryRepositoryProvider = Provider<GlossaryRepository>((ref) {
  return GlossaryRepository(
    ref.watch(databaseProvider),
    ref.watch(noteRepositoryProvider),
  );
});

final translationRepositoryProvider = Provider<TranslationRepository>((ref) {
  return TranslationRepository(ref.watch(databaseProvider));
});

final wordFavoritesRepositoryProvider = Provider<WordFavoritesRepository>((ref) {
  return WordFavoritesRepository(
    ref.watch(databaseProvider),
    ref.watch(noteRepositoryProvider),
  );
});

final appDataExportServiceProvider = Provider<AppDataExportService>((ref) {
  return AppDataExportService(ref.watch(databaseProvider));
});

final customFontServiceProvider = Provider<CustomFontService>((ref) {
  return CustomFontService(ref.watch(databaseProvider));
});

final worldbookRepositoryProvider = Provider<WorldbookRepository>((ref) {
  return WorldbookRepository(ref.watch(databaseProvider));
});

final translationPreferencesRepositoryProvider =
    Provider<TranslationPreferencesRepository>((ref) {
  return TranslationPreferencesRepository(ref.watch(databaseProvider));
});

final postReplaceRepositoryProvider = Provider<PostReplaceRepository>((ref) {
  return PostReplaceRepository(ref.watch(databaseProvider));
});

final dictionaryServiceProvider = Provider<DictionaryService>((ref) {
  final service = DictionaryService();
  ref.onDispose(service.dispose);
  return service;
});

final lookupTokenRulesStoreProvider = Provider<LookupTokenRulesStore>((ref) {
  final store = LookupTokenRulesStore();
  ref.onDispose(store.dispose);
  return store;
});

final modelManagerProvider = Provider<ModelManager>((ref) {
  return ModelManager(ref.watch(databaseProvider));
});

final llamaEngineProvider = Provider<LlamaTranslationEngine>((ref) {
  final engine = LlamaTranslationEngine();
  ref.onDispose(engine.shutdown);
  return engine;
});

final translationServiceProvider = Provider<TranslationService>((ref) {
  final bookRepo = ref.watch(bookRepositoryProvider);
  final initialPrefs = ref.read(initialReaderPreferencesProvider);
  final service = TranslationService(
    modelManager: ref.watch(modelManagerProvider),
    glossary: ref.watch(glossaryRepositoryProvider),
    translations: ref.watch(translationRepositoryProvider),
    worldbook: ref.watch(worldbookRepositoryProvider),
    translationPreferences:
        ref.watch(translationPreferencesRepositoryProvider),
    engine: ref.watch(llamaEngineProvider),
    initialRuntimeConfig: initialPrefs.modelRuntimeConfig,
    initialOptionsConfig: initialPrefs.translationOptions,
    initialInheritSourceFormat:
        initialPrefs.translationTypography.inheritSourceFormat,
  );
  final sub = bookRepo.watchReaderPreferences().listen((prefs) {
    service.updateRuntimeConfig(prefs.modelRuntimeConfig);
    service.updateOptionsConfig(prefs.translationOptions);
    service.updateInheritSourceFormat(
      prefs.translationTypography.inheritSourceFormat,
    );
  });
  ref.onDispose(() {
    sub.cancel();
    service.dispose();
  });
  return service;
});

final shelfProvider = StreamProvider<List<ShelfBook>>((ref) {
  return ref.watch(bookRepositoryProvider).watchShelf();
});

final collectionsProvider = StreamProvider<List<CollectionRow>>((ref) {
  return ref.watch(bookRepositoryProvider).watchCollections();
});

final shelfSortProvider = StreamProvider<ShelfSortConfig>((ref) {
  return ref.watch(bookRepositoryProvider).watchShelfSort();
});

final glossaryTermsProvider =
    StreamProvider.family<List<GlossaryTerm>, String>((ref, bookId) {
  return ref.watch(glossaryRepositoryProvider).watchForBook(bookId);
});

final glossaryManageTermsProvider =
    StreamProvider.autoDispose.family<List<GlossaryTerm>, String>((
      ref,
      bookId,
    ) {
  return ref.watch(glossaryRepositoryProvider).watchManageableForBook(bookId);
});

final glossaryBookCollectionProvider = StreamProvider.autoDispose
    .family<({String? collectionId, String? collectionName})?, String>((
  ref,
  bookId,
) {
  return ref.watch(glossaryRepositoryProvider).watchBookCollection(bookId);
});

final initialReaderPreferencesProvider = Provider<ReaderPreferences>((ref) {
  return ReaderPreferences.defaults;
});

final readerPreferencesProvider = StreamProvider<ReaderPreferences>((ref) {
  return ref.watch(bookRepositoryProvider).watchReaderPreferences();
});

final activeThemePresetProvider = Provider<AppThemePreset>((ref) {
  final fallback = ref.watch(initialReaderPreferencesProvider);
  final prefs = ref.watch(readerPreferencesProvider).asData?.value ?? fallback;
  return resolveActiveThemePreset(prefs.themeId, prefs.customTheme);
});

final activeUiFontFamilyProvider = Provider<String?>((ref) {
  final fallback = ref.watch(initialReaderPreferencesProvider);
  final prefs = ref.watch(readerPreferencesProvider).asData?.value ?? fallback;
  return AppFontCatalog.resolveUiFontFamily(prefs.uiFontId, prefs.customFonts);
});

final activeUiFontScaleProvider = Provider<double>((ref) {
  final fallback = ref.watch(initialReaderPreferencesProvider);
  final prefs = ref.watch(readerPreferencesProvider).asData?.value ?? fallback;
  return prefs.uiFontScale;
});

final unifiedNotesProvider = StreamProvider<List<UnifiedNote>>((ref) {
  return ref.watch(noteRepositoryProvider).watchAll();
});

final noteDeletePolicyProvider = StreamProvider<NoteDeletePolicy>((ref) {
  return ref.watch(noteRepositoryProvider).watchDeletePolicy();
});

final translationPreferencesForBookProvider = StreamProvider.autoDispose.family<
    TranslationPreferencesData, ({String bookId, String? collectionId})>((
  ref,
  args,
) {
  return ref
      .watch(translationPreferencesRepositoryProvider)
      .watchForBook(args.bookId, collectionId: args.collectionId);
});

final postReplaceForBookProvider = StreamProvider.autoDispose.family<
    PostReplaceBundle, ({String bookId, String? collectionId})>((
  ref,
  args,
) {
  return ref
      .watch(postReplaceRepositoryProvider)
      .watchForBook(args.bookId, collectionId: args.collectionId);
});
