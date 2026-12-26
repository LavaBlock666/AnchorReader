import 'package:anchor_reader/domain/translation/post_replace_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('applyPostReplaceRules', () {
    test('uses single-pass non-cascading longest-match-first replacement', () {
      const bundle = PostReplaceBundle(
        book: PostReplaceScopeData(
          rules: [
            PostReplaceRule(id: '1', from: '其他', to: '别的'),
            PostReplaceRule(id: '2', from: '其他人', to: '其他同伴'),
            PostReplaceRule(id: '3', from: '同伴', to: '成员'),
          ],
        ),
      );
      final out = applyPostReplaceRules(
        translated: '其他人和其他事项都交给他。',
        sourceText: 'The others took care of everything.',
        bundle: bundle,
      );
      // `其他人` wins over `其他` AND does NOT cascade into `同伴 -> 成员`.
      expect(out, '其他同伴和别的事项都交给他。');
    });

    test('preserves inline HTML tags untouched', () {
      const bundle = PostReplaceBundle(
        book: PostReplaceScopeData(
          rules: [
            PostReplaceRule(id: '1', from: '他们', to: '它们'),
            PostReplaceRule(id: '2', from: '所有人', to: '全体'),
          ],
        ),
      );
      final out = applyPostReplaceRules(
        translated: '<i>他们</i>看见<b>所有人</b>都走了。',
        sourceText: 'They saw everyone leave.',
        bundle: bundle,
      );
      expect(out, '<i>它们</i>看见<b>全体</b>都走了。');
    });

    test('skips entire sentence when source matches excludeSourceWords on ASCII word boundary', () {
      const bundle = PostReplaceBundle(
        book: PostReplaceScopeData(
          rules: [
            PostReplaceRule(id: '1', from: '其他人', to: '其他同伴'),
          ],
          excludeSourceWords: ['human', 'person'],
        ),
      );
      // Exact word match skips replacement (case-insensitive).
      expect(
        applyPostReplaceRules(
          translated: '她看到另一个人和其他人。',
          sourceText: 'She saw a Human and the others.',
          bundle: bundle,
        ),
        '她看到另一个人和其他人。',
      );
      // Substring inside another word (`inhumane`) does NOT trigger word-boundary exclusion.
      expect(
        applyPostReplaceRules(
          translated: '其他人觉得太残忍了。',
          sourceText: 'The others found it inhumane.',
          bundle: bundle,
        ),
        '其他同伴觉得太残忍了。',
      );
    });

    test('supports empty replacement target to delete phrases and book overrides collection', () {
      const bundle = PostReplaceBundle(
        collection: PostReplaceScopeData(
          rules: [
            PostReplaceRule(
              id: 'c1',
              from: '每个人',
              to: '每一位',
              scope: PostReplaceScope.collection,
            ),
            PostReplaceRule(
              id: 'c2',
              from: '多余词',
              to: '',
              scope: PostReplaceScope.collection,
            ),
          ],
        ),
        book: PostReplaceScopeData(
          rules: [
            PostReplaceRule(
              id: 'b1',
              from: '每个人',
              to: '每个成员',
              scope: PostReplaceScope.book,
            ),
            PostReplaceRule(
              id: 'b2',
              from: '禁用词',
              to: '不应替换',
              enabled: false,
              scope: PostReplaceScope.book,
            ),
          ],
        ),
      );
      final out = applyPostReplaceRules(
        translated: '每个人删除多余词，保留禁用词。',
        sourceText: 'Each agreed.',
        bundle: bundle,
      );
      expect(out, '每个成员删除，保留禁用词。');
    });

    test('round-trips JSON and detects single-char rules', () {
      const data = PostReplaceScopeData(
        rules: [
          PostReplaceRule(id: '1', from: '人', to: '者'),
          PostReplaceRule(id: '2', from: '其他人', to: '其他同伴'),
        ],
        excludeSourceWords: ['human', 'man'],
      );
      expect(data.rules[0].isSingleCharFrom, isTrue);
      expect(data.rules[1].isSingleCharFrom, isFalse);

      final decoded = PostReplaceScopeData.decode(data.encode());
      expect(decoded.rules, hasLength(2));
      expect(decoded.excludeSourceWords, ['human', 'man']);
    });

    test('supports multi-source | syntax and SubjectReplacePack with explicit override', () {
      const bundle = PostReplaceBundle(
        book: PostReplaceScopeData(
          subjectPack: SubjectReplacePack(
            enabled: true,
            noun: '狐',
            classifier: '只',
            disabledKeys: SubjectReplacePack.defaultDisabledKeys,
          ),
          rules: [
            // Multi-source rule overrides pack's `别人` with custom wording.
            PostReplaceRule(id: 'm1', from: '外人|别人', to: '异族'),
          ],
          excludeSourceWords: defaultHumanExcludeSourceWords,
        ),
      );

      final out = applyPostReplaceRules(
        translated: '其他人与外人、还有别人走了；每个人、没有人、所有人，而人们沉默。',
        sourceText: 'The others and strangers walked; each, nobody, everyone, people.',
        bundle: bundle,
      );
      // `people` is disabled by default -> wait, excludeSourceWords contains `people`!
      expect(
        out,
        '其他人与外人、还有别人走了；每个人、没有人、所有人，而人们沉默。',
      );

      final outNoExclude = applyPostReplaceRules(
        translated: '其他人与外人、还有别人走了；每个人、没有人、所有人，而人们沉默。',
        sourceText: 'The others walked; each, nobody, everyone.',
        bundle: bundle,
      );
      expect(
        outNoExclude,
        '其他狐与异族、还有异族走了；每只狐、没有狐、所有狐，而人们沉默。',
      );

      // JSON round-trip preserves subjectPack.
      final rt = PostReplaceScopeData.decode(bundle.book.encode());
      expect(rt.subjectPack?.noun, '狐');
      expect(rt.subjectPack?.effectiveClassifier, '只');
      expect(rt.subjectPack?.enabled, isTrue);
    });
  });
}
