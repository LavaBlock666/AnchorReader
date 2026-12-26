import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/reader_annotation_repository.dart';
import 'package:anchor_reader/domain/reader/epub/epub_document.dart';
import 'package:anchor_reader/domain/reader/navigation/annotation_remap.dart';
import 'package:anchor_reader/domain/reader/navigation/reader_annotations.dart';
import 'package:anchor_reader/domain/reader/navigation/reading_notes_codec.dart';
import 'package:anchor_reader/features/favorites/word_note_page.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('ReadingNotesCodec', () {
    test('encodes exact 4-line format and emits empty quotes for blank note', () {
      final text = ReadingNotesCodec.encode([
        ReadingNotePlainRecord(
          timestamp: DateTime(2026, 12, 25, 18, 30, 15),
          colorId: 'sky',
          selectedText: 'They waited in silence.',
          note: '需要结合后文',
        ),
        ReadingNotePlainRecord(
          timestamp: DateTime(2026, 12, 26, 9, 5, 0),
          colorId: 'amber',
          selectedText: 'Only a highlight.',
          note: '',
        ),
      ]);

      expect(
        text,
        '2026-12-25 18:30:15\n'
        '天蓝\n'
        '原文：“They waited in silence.”\n'
        '笔记：“需要结合后文”\n'
        '\n'
        '2026-12-26 09:05:00\n'
        '琥珀黄\n'
        '原文：“Only a highlight.”\n'
        '笔记：“”',
      );

      final decoded = ReadingNotesCodec.decode(text);
      expect(decoded, hasLength(2));
      expect(decoded[0].timestamp, DateTime(2026, 12, 25, 18, 30, 15));
      expect(decoded[0].colorId, 'sky');
      expect(decoded[0].selectedText, 'They waited in silence.');
      expect(decoded[0].note, '需要结合后文');

      expect(decoded[1].timestamp, DateTime(2026, 12, 26, 9, 5, 0));
      expect(decoded[1].colorId, 'amber');
      expect(decoded[1].selectedText, 'Only a highlight.');
      expect(decoded[1].note, isEmpty);
    });

    test('tolerates date-only timestamps, missing color, arbitrary/missing labels, straight quotes, and multiline quotes', () {
      const messy = '''
2026-12-20
"First line
second line"
随便写的标签：“多行笔记
第二行”

2026/12/21
淡紫
“Pure highlight without note line”

“No timestamp or color at all”
“Has a note”
''';

      final decoded = ReadingNotesCodec.decode(messy);
      expect(decoded, hasLength(3));

      expect(decoded[0].timestamp, DateTime(2026, 12, 20, 0, 0, 0));
      expect(decoded[0].colorId, isNull);
      expect(decoded[0].selectedText, 'First line\nsecond line');
      expect(decoded[0].note, '多行笔记\n第二行');

      expect(decoded[1].timestamp, DateTime(2026, 12, 21, 0, 0, 0));
      expect(decoded[1].colorId, 'lavender');
      expect(decoded[1].selectedText, 'Pure highlight without note line');
      expect(decoded[1].note, isEmpty);

      expect(decoded[2].timestamp, isNull);
      expect(decoded[2].colorId, isNull);
      expect(decoded[2].selectedText, 'No timestamp or color at all');
      expect(decoded[2].note, 'Has a note');
    });

    test('handles inner curly/straight quotes, multi-paragraph dialogue, and blank lines inside quotes', () {
      const tricky = '''
2026-12-26 19:00:00
琥珀黄
原文：““Wait,” she said.”
笔记：“第一段

第二段”

2026-12-26 19:05:00
天蓝
原文：""Hold on," he whispered."
笔记：“”

2026-12-26 19:10:00
薄荷绿
原文：““First line.
“Second line.””
笔记：“跨段未闭合对话”

2026-12-26 19:15:00
浅粉
原文：““First.”
“Second.””
笔记：“第一行结尾带右引号”
''';

      final decoded = ReadingNotesCodec.decode(tricky);
      expect(decoded, hasLength(4));

      expect(decoded[0].selectedText, '“Wait,” she said.');
      expect(decoded[0].note, '第一段\n\n第二段');

      expect(decoded[1].selectedText, '"Hold on," he whispered.');
      expect(decoded[1].note, isEmpty);

      expect(decoded[2].selectedText, '“First line.\n“Second line.”');
      expect(decoded[2].note, '跨段未闭合对话');

      expect(decoded[3].selectedText, '“First.”\n“Second.”');
      expect(decoded[3].note, '第一行结尾带右引号');
    });
  });

  group('locateImportedHighlightInDocument & unlocated highlights', () {
    const doc = EpubDocument(
      title: 'Synthetic Book',
      author: 'Author',
      toc: <EpubTocEntry>[
        EpubTocEntry(title: 'Chapter One', chapter: 0),
        EpubTocEntry(title: 'Chapter Two', chapter: 1),
      ],
      chapters: <EpubChapter>[
        EpubChapter(
          index: 0,
          href: 'ch1.xhtml',
          title: 'Ch1',
          blocks: <EpubBlock>[
            EpubBlock(
              type: EpubBlockType.paragraph,
              text: '“Wait,” she whispered. Wait a moment longer.',
            ),
          ],
        ),
        EpubChapter(
          index: 1,
          href: 'ch2.xhtml',
          title: 'Ch2',
          blocks: <EpubBlock>[
            EpubBlock(
              type: EpubBlockType.paragraph,
              text: 'Wait again at the edge of the clearing.',
            ),
          ],
        ),
      ],
    );

    test('matches exact first occurrence, falls back to quote/space normalization, and returns null when unfound', () {
      final exact = locateImportedHighlightInDocument(doc, 'Wait');
      expect(exact, isNotNull);
      expect(exact!.chapter, 0);
      expect(exact.startBlock, 0);
      expect(exact.matchCount, 3);

      final fuzzy = locateImportedHighlightInDocument(
        doc,
        '"Wait,"   she whispered.',
      );
      expect(fuzzy, isNotNull);
      expect(fuzzy!.chapter, 0);
      expect(fuzzy.startOffset, 0);
      expect(fuzzy.endOffset, 22);

      expect(
        locateImportedHighlightInDocument(doc, 'Completely absent sentence.'),
        isNull,
      );

      // Cross-chapter selections are intentionally unlocated because highlights
      // are scoped to a single chapter.
      expect(
        locateImportedHighlightInDocument(
          doc,
          'longer.\nWait again at the edge',
        ),
        isNull,
      );
    });

    test('locates multi-block highlight across consecutive paragraphs in same chapter', () {
      const multiDoc = EpubDocument(
        title: 'Multi Book',
        author: 'Author',
        toc: <EpubTocEntry>[
          EpubTocEntry(title: 'Chapter One', chapter: 0),
        ],
        chapters: <EpubChapter>[
          EpubChapter(
            index: 0,
            href: 'ch1.xhtml',
            title: 'Ch1',
            blocks: <EpubBlock>[
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: 'Intro words. “First dialogue line.”',
              ),
              EpubBlock(
                type: EpubBlockType.paragraph,
                text: '“Second dialogue line.” Trailing words.',
              ),
            ],
          ),
        ],
      );

      final hit = locateImportedHighlightInDocument(
        multiDoc,
        '"First dialogue line."\n"Second dialogue line."',
      );
      expect(hit, isNotNull);
      expect(hit!.chapter, 0);
      expect(hit.startBlock, 0);
      expect(hit.startOffset, 13);
      expect(hit.endBlock, 1);
      expect(hit.endOffset, 23);
    });

    test('findImportedHighlightCandidates returns candidate snippets and respects truncation', () {
      final all = findImportedHighlightCandidates(doc, 'Wait', maxResults: 5);
      expect(all.truncated, isFalse);
      expect(all.matches, hasLength(3));
      expect(all.matches[0].chapterTitle, 'Chapter One');
      expect(
        all.matches[0].snippet.substring(
          all.matches[0].snippetMatchStart,
          all.matches[0].snippetMatchEnd,
        ),
        'Wait',
      );
      expect(all.matches[2].chapterTitle, 'Chapter Two');

      final capped = findImportedHighlightCandidates(
        doc,
        'Wait',
        maxResults: 2,
      );
      expect(capped.truncated, isTrue);
      expect(capped.matches, hasLength(2));
    });

    test('unlocated TextHighlight reports isUnlocated and resolveHighlightRange returns null', () {
      final now = DateTime(2026, 12, 26);
      final h = TextHighlight(
        id: 'u1',
        bookId: 'b1',
        chapter: TextHighlight.unlocatedChapter,
        startBlock: TextHighlight.unlocatedBlock,
        startOffset: 0,
        endBlock: TextHighlight.unlocatedBlock,
        endOffset: 0,
        selectedText: 'Missing quote',
        note: 'From another book',
        color: HighlightColor.mint,
        chapterTitle: '未定位',
        createdAt: now,
        updatedAt: now,
      );
      expect(h.isUnlocated, isTrue);
      expect(resolveHighlightRange(doc, h), isNull);
    });
  });

  group('WordNotePage color picker & empty note save', () {
    testWidgets('allows changing highlight color and saving an empty note', (tester) async {
      WordNoteEditResult? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  saved = await Navigator.of(context).push<WordNoteEditResult>(
                    MaterialPageRoute<WordNoteEditResult>(
                      builder: (_) => WordNotePage(
                        word: 'Sample quote',
                        initialNote: '',
                        initialTimestamp: DateTime(2026, 12, 26, 18, 0),
                        initialColor: HighlightColor.amber,
                        returnDetailedResult: true,
                      ),
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey<String>('note_editor_color_lavender')));
      await tester.pumpAndSettle();
      expect(find.text('淡紫'), findsOneWidget);

      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.text, isEmpty);
      expect(saved!.color, HighlightColor.lavender);
    });
  });

  group('ReaderAnnotationRepository batch operations', () {
    test('batchUpdateHighlightColor and batchDeleteHighlights work in transactions', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final now = DateTime(2026, 12, 26, 19, 0);
      await db.into(db.books).insert(
            BooksCompanion.insert(
              id: 'b-batch',
              title: 'Batch Book',
              filePath: '/tmp/batch.epub',
              fileSha256: 'sha-batch',
              fileSize: 100,
              addedAt: now,
            ),
          );
      final repo = ReaderAnnotationRepository(db);
      final h1 = await repo.createHighlight(
        bookId: 'b-batch',
        chapter: 0,
        startBlock: 0,
        startOffset: 0,
        endBlock: 0,
        endOffset: 5,
        selectedText: 'First',
        note: 'n1',
        color: HighlightColor.amber,
        timestamp: now,
      );
      final h2 = await repo.createHighlight(
        bookId: 'b-batch',
        chapter: 0,
        startBlock: 1,
        startOffset: 0,
        endBlock: 1,
        endOffset: 6,
        selectedText: 'Second',
        note: '',
        color: HighlightColor.amber,
        timestamp: now,
      );

      await repo.batchUpdateHighlightColor(
        <String>[h1.id, h2.id],
        HighlightColor.mint,
      );
      final afterColor = await repo.listHighlightsForBook('b-batch');
      expect(afterColor.every((h) => h.color == HighlightColor.mint), isTrue);

      await repo.batchDeleteHighlights(<String>[h1.id]);
      final afterDelete = await repo.listHighlightsForBook('b-batch');
      expect(afterDelete.map((h) => h.id), <String>[h2.id]);
    });
  });
}
