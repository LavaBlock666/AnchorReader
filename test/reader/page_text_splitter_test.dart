import 'package:anchor_reader/domain/translation/page_text_splitter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const splitter = PageTextSplitter();

  test('prefers blank-line paragraphs', () {
    final blocks = splitter.split(
      'First paragraph with enough words.\n\nSecond paragraph with enough words.',
    );
    expect(blocks, hasLength(2));
    expect(blocks.first, startsWith('First'));
  });

  test('groups a newline-free page by two sentences', () {
    final blocks = splitter.split(
      'Arya remembered the words. The pack survives. '
      'The road ran north. Winterfell grew small.',
    );
    expect(blocks, hasLength(2));
    expect(blocks.first, contains('Arya remembered'));
    expect(blocks.first, contains('The pack survives'));
  });

  test('keeps a fragment without terminal punctuation', () {
    final blocks = splitter.split(
      'One complete sentence. An unfinished trailing fragment without a period',
    );
    expect(blocks, hasLength(1));
    expect(blocks.single, contains('unfinished trailing fragment'));
  });
}
