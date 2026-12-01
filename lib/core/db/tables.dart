import 'package:drift/drift.dart';

@DataClassName('BookRow')
class Books extends Table {
  TextColumn get id => text()();
  TextColumn get title => text()();
  TextColumn get author => text().withDefault(const Constant(''))();
  TextColumn get filePath => text()();
  TextColumn get fileSha256 => text().unique()();
  IntColumn get fileSize => integer()();
  TextColumn get coverPath => text().nullable()();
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

/// One glossary entry. Type-specific attributes live in separate nullable
/// columns and are only serialized for the matching type.
@DataClassName('GlossaryTermRow')
class GlossaryTerms extends Table {
  TextColumn get id => text()();
  TextColumn get bookId =>
      text().nullable().references(Books, #id, onDelete: KeyAction.cascade)();
  TextColumn get source => text()();
  TextColumn get target => text()();
  TextColumn get type => text()();
  TextColumn get note => text().withDefault(const Constant(''))();
  IntColumn get priority => integer().withDefault(const Constant(0))();
  BoolColumn get active => boolean().withDefault(const Constant(true))();
  BoolColumn get caseSensitive =>
      boolean().withDefault(const Constant(false))();

  // character-only
  TextColumn get gender => text().nullable()();
  TextColumn get species => text().nullable()();
  BoolColumn get isNonhuman => boolean().withDefault(const Constant(false))();

  // location-only
  TextColumn get region => text().nullable()();

  // organization-only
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
