import 'package:anchor_reader/domain/reader/interaction/lookup_token_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('splitLeadingDictionaryPosTag', () {
    test('splits English and Chinese POS prefixes while preserving exact UTF-16 length', () {
      const samples = <(String, String)>[
        ('n. 苹果；苹果树', 'n.'),
        ('vt.& vi. 移动；使感动', 'vt.& vi.'),
        ('adj./adv. 快的（地）', 'adj./adv.'),
        ('r. quickly', 'r.'),
        ('v.t. carry something', 'v.t.'),
        ('[计] 缓冲区', '[计]'),
        ('[医] 症状，征兆', '[医]'),
        ('n.名词紧贴中文', 'n.'),
      ];

      for (final (line, expectedTag) in samples) {
        final split = splitLeadingDictionaryPosTag(line);
        expect(split, isNotNull, reason: 'Expected POS match for "$line"');
        expect(split!.posTag, expectedTag);
        expect(split.posTag + split.rest, line);
      }
    });

    test('ignores ordinary words and non-POS prefixes', () {
      expect(splitLeadingDictionaryPosTag('1. 过去式：went'), isNull);
      expect(splitLeadingDictionaryPosTag('Hello world'), isNull);
      expect(splitLeadingDictionaryPosTag('a quick brown fox'), isNull);
      expect(splitLeadingDictionaryPosTag(''), isNull);
    });
  });
}
