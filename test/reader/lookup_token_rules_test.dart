import 'dart:io';

import 'package:anchor_reader/data/services/dictionary/lookup_token_rules_store.dart';
import 'package:anchor_reader/domain/reader/interaction/lookup_token_rules.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bundled assets/dict/lookup_token_rules.json parses with required defaults', () {
    final raw = File('assets/dict/lookup_token_rules.json').readAsStringSync();
    final rules = LookupTokenRules.parseJson(raw);

    expect(
      rules.posTags,
      containsAll([
        'n',
        'v',
        'vt',
        'vi',
        'adj',
        'adv',
        'prep',
        'conj',
        'pron',
        'num',
        'art',
        'int',
        'interj',
        'aux',
        'abbr',
        'pl',
        'sing',
        'phr',
      ]),
    );
    expect(rules.blockedSingleLetters, contains('a'));
    expect(rules.allowedSingleLetters, containsAll(['r', 's']));
    expect(rules.blockedAbbreviations, containsAll(['i.e.', 'e.g.']));
    expect(rules, LookupTokenRules.defaults);
  });

  test('tokenizeDictionaryText keeps i.e. unsplit/non-clickable, blocks a & pos tags, allows r & s', () {
    const sample = 'n. a wolf, i.e. a wild canine (e.g. grey wolf); r or s.';
    final spans = tokenizeDictionaryText(sample, LookupTokenRules.defaults);

    final clickable = spans
        .where((s) => s.clickable)
        .map((s) => s.lookupText)
        .toList();
    expect(clickable, ['wolf', 'wild', 'canine', 'grey', 'wolf', 'r', 'or', 's']);

    // Dotted abbreviations must stay intact as a single non-clickable span.
    expect(
      spans.any(
        (s) => s.text == 'i.e.' && !s.clickable,
      ),
      isTrue,
    );
    expect(
      spans.any(
        (s) => s.text == 'e.g.' && !s.clickable,
      ),
      isTrue,
    );
    expect(
      spans.any(
        (s) => s.text == 'n.' && !s.clickable,
      ),
      isTrue,
    );
    expect(
      spans.any(
        (s) => s.text == 'a' && !s.clickable,
      ),
      isTrue,
    );
    // Trailing sentence period after 's.' must be split off as plain '.'.
    expect(spans.last, const LookupTokenSpan(text: '.', clickable: false, lookupText: ''));
  });

  test('custom rule edits take effect immediately for abbreviations and single letters', () {
    final custom = LookupTokenRules.parseJson('''
{
  "version": 1,
  "posTags": ["n"],
  "blockedAbbreviations": ["esp."],
  "blockedSingleLetters": ["x"],
  "allowedSingleLetters": ["a"]
}
''');
    final spans = tokenizeDictionaryText(
      'esp. a x i.e. n.',
      custom,
    );
    final clickable = spans
        .where((s) => s.clickable)
        .map((s) => s.lookupText)
        .toList();
    expect(clickable, ['a', 'i.e.']);
    expect(spans.any((s) => s.text == 'esp.' && !s.clickable), isTrue);
    expect(spans.any((s) => s.text == 'x' && !s.clickable), isTrue);
  });

  test('findBodyWordRangeAtOffset keeps body word a lookup-able while keeping i.e. intact', () {
    const prose = 'Take a look, i.e. examine it.';
    final aIdx = prose.indexOf(' a ') + 1;
    final aRange = findBodyWordRangeAtOffset(prose, aIdx, LookupTokenRules.defaults);
    expect(aRange, isNotNull);
    expect(prose.substring(aRange!.start, aRange.end), 'a');

    final ieIdx = prose.indexOf('i.e.');
    for (var offset = ieIdx; offset < ieIdx + 4; offset++) {
      final range = findBodyWordRangeAtOffset(
        prose,
        offset,
        LookupTokenRules.defaults,
      );
      expect(range, isNotNull);
      expect(prose.substring(range!.start, range.end), 'i.e.');
    }
  });

  test('LookupTokenRulesStore auto-seeds file, reloads external edits, validates JSON, and resets', () async {
    final tempDir = Directory.systemTemp.createTempSync('anchor_token_rules_');
    addTearDown(() => tempDir.deleteSync(recursive: true));

    final assetRaw = File('assets/dict/lookup_token_rules.json').readAsStringSync();
    final store = LookupTokenRulesStore(
      overrideDirectory: tempDir,
      defaultTemplateLoader: () async => assetRaw,
    );
    addTearDown(store.dispose);

    // 1. Auto-seeds default file when absent.
    final seeded = await store.load();
    expect(seeded.exists, isTrue);
    expect(seeded.parseError, isNull);
    expect(seeded.file.existsSync(), isTrue);
    expect(seeded.rules, LookupTokenRules.defaults);

    // 2. External file edit is detected on next load().
    await Future<void>.delayed(const Duration(milliseconds: 20));
    seeded.file.writeAsStringSync('''
{
  "version": 1,
  "posTags": ["n", "v"],
  "blockedAbbreviations": ["i.e.", "u.k."],
  "blockedSingleLetters": ["a", "z"],
  "allowedSingleLetters": ["r", "s", "k"]
}
''');
    final reloaded = await store.load(forceReload: true);
    expect(reloaded.parseError, isNull);
    expect(reloaded.rules.blockedAbbreviations, contains('u.k.'));
    expect(reloaded.rules.allowedSingleLetters, contains('k'));
    expect(store.current.blockedSingleLetters, contains('z'));

    // 3. Invalid JSON on disk reports parseError and falls back to defaults.
    reloaded.file.writeAsStringSync('{ broken json ');
    final broken = await store.load(forceReload: true);
    expect(broken.parseError, isNotNull);
    expect(broken.rules, LookupTokenRules.defaults);

    // 4. saveRawJson validates strictly without overwriting.
    await expectLater(
      store.saveRawJson('{"posTags": "not-a-list"}'),
      throwsFormatException,
    );

    // 5. resetToDefault restores bundled template.
    final reset = await store.resetToDefault();
    expect(reset.parseError, isNull);
    expect(reset.rules, LookupTokenRules.defaults);
  });
}
