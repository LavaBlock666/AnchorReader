import 'package:drift/drift.dart';

@DataClassName('CollectionRow')
class Collections extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('BookRow')
class Books extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get author => text().withDefault(const Constant(''))();
  TextColumn get filePath => text()();
  TextColumn get fileSha256 => text().unique()();
  IntColumn get fileSize => integer()();
  TextColumn get coverPath => text().nullable()();
  TextColumn get collectionId =>
      text().nullable().references(Collections, #id, onDelete: KeyAction.setNull)();
  DateTimeColumn get addedAt => dateTime()();
  DateTimeColumn get lastOpenedAt => dateTime().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('ReadingProgressRow')
class ReadingProgress extends Table {
  TextColumn get bookId =>
      text().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get cfi => text()();
  TextColumn get cfiEnd => text().nullable()();
  RealColumn get progress => real().withDefault(const Constant(0))();
  TextColumn get chapterTitle => text().nullable()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {bookId};
}

@DataClassName('AppSettingRow')
class AppSettings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column> get primaryKey => {key};
}

/// One glossary entry. Attributes are a JSON object so custom term types and
/// user-defined options do not require a schema migration.
@DataClassName('GlossaryTermRow')
class GlossaryTerms extends Table {
  TextColumn get id => text()();
  TextColumn get bookId =>
      text().nullable().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get collectionId => text()
      .nullable()
      .references(Collections, #id, onDelete: KeyAction.cascade)();
  TextColumn get source => text()();
  TextColumn get target => text()();
  TextColumn get type => text()();
  TextColumn get mode => text().withDefault(const Constant('fixed'))();
  TextColumn get groupName => text().withDefault(const Constant(''))();
  TextColumn get note => text().withDefault(const Constant(''))();
  IntColumn get priority => integer().withDefault(const Constant(0))();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  BoolColumn get caseSensitive =>
      boolean().withDefault(const Constant(false))();
  TextColumn get attributes => text().withDefault(const Constant('{}'))();
  TextColumn get sourceAliases =>
      text().withDefault(const Constant('[]'))();

  // Legacy fixed columns kept for v2 data compatibility. New entries use
  // attributes; hydration falls back to these fields when attributes is '{}'.
  TextColumn get gender => text().nullable()();
  TextColumn get species => text().nullable()();
  BoolColumn get isNonhuman => boolean().withDefault(const Constant(false))();
  TextColumn get region => text().nullable()();
  TextColumn get orgKind => text().nullable()();

  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TermVariantRow')
class TermVariants extends Table {
  TextColumn get id => text()();
  TextColumn get termId =>
      text().references(GlossaryTerms, #id, onDelete: KeyAction.cascade)();
  TextColumn get wrongText => text()();
  IntColumn get hitCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get lastHitAt => dateTime().nullable()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TranslationRow')
class Translations extends Table {
  TextColumn get id => text()();
  TextColumn get bookId =>
      text().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get sourceHash => text()();
  TextColumn get sourceText => text()();
  TextColumn get targetText => text()();
  TextColumn get sentenceTargets => text().nullable()();
  TextColumn get cfiStart => text().nullable()();
  TextColumn get cfiEnd => text().nullable()();
  IntColumn get paragraphIndex => integer().withDefault(const Constant(0))();
  TextColumn get glossaryFingerprint => text()();
  TextColumn get promptVersion => text()();
  TextColumn get modelId => text()();
  TextColumn get status => text().withDefault(const Constant('machine'))();
  BoolColumn get userEdited => boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('CustomTermTypeRow')
class CustomTermTypes extends Table {
  TextColumn get key => text()();
  TextColumn get bookId =>
      text().nullable().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get label => text()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {key};
}

@DataClassName('TermAttributeDefRow')
class TermAttributeDefs extends Table {
  TextColumn get id => text()();
  TextColumn get bookId =>
      text().nullable().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get collectionId => text()
      .nullable()
      .references(Collections, #id, onDelete: KeyAction.cascade)();
  TextColumn get typeKey => text()();
  TextColumn get optionKey => text()();
  TextColumn get label => text()();
  TextColumn get defaultValue => text().withDefault(const Constant(''))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('TermOptionValueRow')
class TermOptionValues extends Table {
  TextColumn get id => text()();
  TextColumn get bookId =>
      text().nullable().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get collectionId => text()
      .nullable()
      .references(Collections, #id, onDelete: KeyAction.cascade)();
  TextColumn get typeKey => text()();
  TextColumn get optionKey => text()();
  TextColumn get value => text()();
  IntColumn get useCount => integer().withDefault(const Constant(1))();
  DateTimeColumn get lastUsedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}


@TableIndex(
  name: 'idx_word_favorites_word',
  columns: {#word},
  unique: true,
)
@DataClassName('WordFavoriteRow')
class WordFavorites extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get word => text()();
  TextColumn get phonetic => text().withDefault(const Constant(''))();
  TextColumn get translation => text()();
  TextColumn get bookId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

@DataClassName('UnifiedNoteRow')
class UnifiedNotes extends Table {
  TextColumn get id => text()();
  TextColumn get kind => text()();
  TextColumn get targetKey => text()();
  TextColumn get targetText => text()();
  TextColumn get bookId => text().nullable()();
  TextColumn get content => text()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('ReaderHighlightRow')
class ReaderHighlights extends Table {
  TextColumn get id => text()();
  TextColumn get bookId =>
      text().references(Books, #id, onDelete: KeyAction.cascade)();
  IntColumn get chapter => integer()();
  IntColumn get startBlock => integer()();
  IntColumn get startOffset => integer()();
  IntColumn get endBlock => integer()();
  IntColumn get endOffset => integer()();
  TextColumn get selectedText => text()();
  TextColumn get note => text().withDefault(const Constant(''))();
  TextColumn get color => text().withDefault(const Constant('amber'))();
  TextColumn get chapterTitle => text().withDefault(const Constant(''))();
  TextColumn get noteId => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get updatedAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('BookmarkRow')
class Bookmarks extends Table {
  TextColumn get id => text()();
  TextColumn get bookId =>
      text().references(Books, #id, onDelete: KeyAction.cascade)();
  IntColumn get chapter => integer()();
  IntColumn get block => integer()();
  IntColumn get offset => integer().withDefault(const Constant(0))();
  TextColumn get chapterTitle => text().withDefault(const Constant(''))();
  TextColumn get excerpt => text().withDefault(const Constant(''))();
  RealColumn get progress => real().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('BookTagRow')
class BookTags extends Table {
  TextColumn get id => text()();
  TextColumn get name => text().unique()();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

@DataClassName('BookTagLinkRow')
class BookTagLinks extends Table {
  TextColumn get bookId =>
      text().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get tagId =>
      text().references(BookTags, #id, onDelete: KeyAction.cascade)();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {bookId, tagId};
}
