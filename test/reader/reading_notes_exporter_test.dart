import 'dart:convert';

import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/translation_repository.dart';
import 'package:anchor_reader/domain/glossary/glossary_term.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/navigation/reader_annotations.dart';
import 'package:anchor_reader/domain/reader/navigation/reading_notes_exporter.dart';
import 'package:anchor_reader/domain/translation/sentence_splitter.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final sampleTime = DateTime(2026, 12, 26, 18, 30);

  EpubDocument buildSyntheticDoc() => const EpubDocument(
        title: 'Synthetic Novel',
        author: 'Test Author',
        toc: <EpubTocEntry>[
          EpubTocEntry(title: 'Chapter One', chapter: 0),
        ],
        chapters: <EpubChapter>[
          EpubChapter(
            index: 0,
            href: 'ch1.xhtml',
            title: 'Chapter 1',
            blocks: <EpubBlock>[
              EpubBlock(
                type: EpubBlockType.heading,
                text: 'Chapter One',
              ),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'They waited in silence. The door did not open yet.',
              ),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text:
                    'Alden checked the lantern. Rain drummed steadily on the roof.',
              ),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'Then footsteps echoed from the far corridor.',
              ),
            ],
          ),
        ],
      );

  group('ReadingNotesExporter', () {
    test('builds chapter-opening and mid-chapter items with context and fixed-term split', () {
      final doc = buildSyntheticDoc();
      final highlights = <TextHighlight>[
        TextHighlight(
          id: 'h-open',
          bookId: 'b1',
          chapter: 0,
          startBlock: 1,
          startOffset: 0,
          endBlock: 1,
          endOffset: 23,
          selectedText: 'They waited in silence.',
          note: '章首无前文',
          color: HighlightColor.amber,
          chapterTitle: 'Chapter 1',
          createdAt: sampleTime,
          updatedAt: sampleTime,
        ),
        TextHighlight(
          id: 'h-mid',
          bookId: 'b1',
          chapter: 0,
          startBlock: 2,
          startOffset: 0,
          endBlock: 2,
          endOffset: 24,
          selectedText: 'Alden checked the lantern.',
          note: '固定术语隔离测试',
          color: HighlightColor.sky,
          chapterTitle: 'Chapter 1',
          createdAt: sampleTime,
          updatedAt: sampleTime,
        ),
      ];

      final fixedTerm = GlossaryTerm(
        id: 't1',
        bookId: 'b1',
        collectionId: null,
        source: 'Alden',
        target: '奥登',
        typeKey: 'character',
        typeLabel: '角色',
        mode: GlossaryTermMode.fixed,
        note: '',
        priority: 1,
        active: true,
        caseSensitive: true,
        attributes: const <String, String>{},
        createdAt: sampleTime,
        updatedAt: sampleTime,
      );

      final items = ReadingNotesExporter.buildItems(
        doc: doc,
        highlights: highlights,
        translationsByBlockKey: const <String, String>{
          'canvas:0:2': '奥登检查了提灯。雨点持续敲打着屋顶。',
        },
        mergeMode: SentenceMergeMode.balanced,
        glossaryTerms: <GlossaryTerm>[fixedTerm],
      );

      expect(items, hasLength(2));

      // Chapter opening has no preceding translatable block.
      expect(items[0].chapterTitle, 'Chapter One');
      expect(items[0].prevBlockText, isEmpty);
      expect(
        items[0].nextBlockText,
        'Alden checked the lantern. Rain drummed steadily on the roof.',
      );
      expect(items[0].cachedTranslation, isEmpty);

      // Mid-chapter includes prev, next, cached translation, and fixed-term isolation.
      expect(
        items[1].prevBlockText,
        'They waited in silence. The door did not open yet.',
      );
      expect(
        items[1].nextBlockText,
        'Then footsteps echoed from the far corridor.',
      );
      expect(items[1].cachedTranslation, '奥登检查了提灯。雨点持续敲打着屋顶。');
      expect(items[1].sentenceSlices, <String>[
        'Alden checked the lantern.',
        'Rain drummed steadily on the roof.',
      ]);
    });

    test('encodes debug JSON and toggles debug context fields cleanly', () {
      final doc = buildSyntheticDoc();
      final items = ReadingNotesExporter.buildItems(
        doc: doc,
        highlights: <TextHighlight>[
          TextHighlight(
            id: 'h1',
            bookId: 'b1',
            chapter: 0,
            startBlock: 1,
            startOffset: 0,
            endBlock: 1,
            endOffset: 23,
            selectedText: 'They waited in silence.',
            note: '需要结合后文',
            color: HighlightColor.mint,
            chapterTitle: 'Chapter One',
            createdAt: sampleTime,
            updatedAt: sampleTime,
          ),
        ],
      );

      final withDebug = jsonDecode(
        ReadingNotesExporter.encodeJson(
          bookTitle: 'Synthetic Novel',
          bookAuthor: 'Test Author',
          items: items,
          includeDebugContext: true,
          exportedAt: sampleTime,
        ),
      ) as Map<String, dynamic>;
      expect(withDebug['schemaVersion'], ReadingNotesExporter.schemaVersion);
      expect(withDebug['count'], 1);
      final debugItem = (withDebug['items'] as List).single as Map<String, dynamic>;
      expect(debugItem.containsKey('prevBlockText'), isTrue);
      expect(debugItem.containsKey('nextBlockText'), isTrue);
      expect(debugItem.containsKey('sentenceSlices'), isTrue);

      final plain = jsonDecode(
        ReadingNotesExporter.encodeJson(
          bookTitle: 'Synthetic Novel',
          bookAuthor: 'Test Author',
          items: items,
          includeDebugContext: false,
          exportedAt: sampleTime,
        ),
      ) as Map<String, dynamic>;
      final plainItem = (plain['items'] as List).single as Map<String, dynamic>;
      expect(plainItem.containsKey('prevBlockText'), isFalse);
      expect(plainItem.containsKey('sentenceSlices'), isFalse);
      expect(plainItem['note'], '需要结合后文');
    });

    test('encodes Markdown with chapter-start marker and sanitizes filename', () {
      final doc = buildSyntheticDoc();
      final items = ReadingNotesExporter.buildItems(
        doc: doc,
        highlights: <TextHighlight>[
          TextHighlight(
            id: 'h1',
            bookId: 'b1',
            chapter: 0,
            startBlock: 1,
            startOffset: 0,
            endBlock: 1,
            endOffset: 23,
            selectedText: 'They waited in silence.',
            note: '核对章首译文',
            color: HighlightColor.rose,
            chapterTitle: 'Chapter One',
            createdAt: sampleTime,
            updatedAt: sampleTime,
          ),
        ],
      );

      final md = ReadingNotesExporter.encodeMarkdown(
        bookTitle: 'Synthetic Novel',
        bookAuthor: 'Test Author',
        items: items,
        includeDebugContext: true,
        exportedAt: sampleTime,
      );
      expect(md, contains('# Synthetic Novel — 阅读笔记'));
      expect(md, contains('> They waited in silence.'));
      expect(md, contains('**笔记**：核对章首译文'));
      expect(md, contains('无前文 / 章首'));
      expect(md, contains('拆句切片'));

      expect(
        ReadingNotesExporter.suggestedFileName(
          bookTitle: 'Book: Vol/1 *Draft*?',
          format: ReadingNotesExportFormat.json,
          now: sampleTime,
        ),
        'Book_ Vol_1 _Draft__notes_20261226.json',
      );
      expect(
        ReadingNotesExporter.suggestedFileName(
          bookTitle: '   ',
          format: ReadingNotesExportFormat.markdown,
          now: sampleTime,
        ),
        'book_notes_20261226.md',
      );
    });
  });

  group('TranslationRepository.latestTargetsByCfiForBook', () {
    test('returns latest target per cfiStart and isolates by bookId', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = TranslationRepository(db);
      final now = DateTime(2026, 12, 26, 18, 30);
      for (final id in const <String>['book-a', 'book-b']) {
        await db.into(db.books).insert(
              BooksCompanion.insert(
                id: id,
                title: id,
                filePath: '/tmp/$id.epub',
                fileSha256: 'sha-$id',
                fileSize: 1024,
                addedAt: now,
              ),
            );
      }

      await repo.save(
        id: 'old-1',
        bookId: 'book-a',
        sourceHash: 'h1',
        sourceText: 'Hello.',
        targetText: '旧译文',
        cfiStart: 'canvas:0:1',
        cfiEnd: 'canvas:0:1',
        paragraphIndex: 1,
        glossaryFingerprint: 'fp1',
        promptVersion: 'v1',
        modelId: 'm1',
        fromCache: false,
      );
      await (db.update(db.translations)..where((t) => t.id.equals('old-1')))
          .write(
        TranslationsCompanion(
          updatedAt: Value(DateTime(2026, 1, 1, 12, 0)),
        ),
      );
      await repo.save(
        id: 'new-1',
        bookId: 'book-a',
        sourceHash: 'h1',
        sourceText: 'Hello.',
        targetText: '新译文',
        cfiStart: 'canvas:0:1',
        cfiEnd: 'canvas:0:1',
        paragraphIndex: 1,
        glossaryFingerprint: 'fp2',
        promptVersion: 'v1',
        modelId: 'm1',
        fromCache: false,
      );
      await repo.save(
        id: 'other-book',
        bookId: 'book-b',
        sourceHash: 'h2',
        sourceText: 'World.',
        targetText: '别的书',
        cfiStart: 'canvas:0:1',
        cfiEnd: 'canvas:0:1',
        paragraphIndex: 1,
        glossaryFingerprint: 'fp1',
        promptVersion: 'v1',
        modelId: 'm1',
        fromCache: false,
      );

      final result = await repo.latestTargetsByCfiForBook('book-a');
      expect(result, <String, String>{'canvas:0:1': '新译文'});
    });
  });
}
