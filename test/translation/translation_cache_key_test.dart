import 'package:anchor_reader/domain/translation/translation_cache_key.dart';
import 'package:anchor_reader/domain/translation/translation_style.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  String key({
    String bookId = 'book',
    String sourceHash = 'src',
    String glossaryFingerprint = 'glossary',
    String promptVersion = 'p0.2-v3',
    String modelId = 'model',
    String styleId = 'literary',
  }) {
    return TranslationCacheKey.build(
      bookId: bookId,
      sourceHash: sourceHash,
      glossaryFingerprint: glossaryFingerprint,
      promptVersion: promptVersion,
      modelId: modelId,
      styleId: styleId,
    );
  }

  test('cache key is stable and sensitive to every input', () {
    expect(key(), key());
    expect(key(), isNot(key(styleId: 'literal')));
    expect(key(), isNot(key(bookId: 'other')));
    expect(key(), isNot(key(glossaryFingerprint: 'glossary2')));
    expect(key(), isNot(key(promptVersion: 'p0.3-v1')));
    expect(key(), isNot(key(modelId: 'model2')));
    expect(key(), isNot(key(sourceHash: 'src2')));
  });

  test('style registry resolves ids and falls back to literary', () {
    expect(TranslationStyle.byId('literal').label, '贴近原文');
    expect(TranslationStyle.byId('colloquial').label, '轻快口语');
    expect(TranslationStyle.byId('formal').label, '严肃文学');
    expect(TranslationStyle.byId('literary').label, '通用小说');
    expect(TranslationStyle.byId('literary').id, 'literary');
    expect(TranslationStyle.byId('missing').id, 'literary');
    expect(TranslationStyle.byId(null).id, 'literary');
    expect(TranslationStyle.all, hasLength(4));
  });
}
