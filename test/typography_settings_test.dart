import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/domain/reader/typography_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('defaults are stable', () {
    final settings = TypographySettings.parse(null);
    expect(settings.lineHeight, 1.7);
    expect(settings.paragraphSpacingEm, 0.6);
    expect(settings.marginLeft, 20);
    expect(settings.firstLineIndentMode, FirstLineIndentMode.followBook);
    expect(settings.firstLineIndentFallbackEm, 1.5);
  });

  test('json round trip preserves values', () {
    const settings = TypographySettings(
      lineHeight: 2.1,
      paragraphSpacingEm: 1.2,
      letterSpacingEm: 0.05,
      wordSpacingEm: 0.1,
      firstLineIndentMode: FirstLineIndentMode.custom,
      firstLineIndentEm: 2,
      marginTop: 24,
      marginBottom: 30,
      marginLeft: 32,
      marginRight: 36,
      hyphenation: true,
      alignMode: TypographyAlignMode.justify,
      fontFamily: ReaderFontFamily.serif,
    );
    final parsed = TypographySettings.parse(settings.encode());
    expect(parsed.lineHeight, 2.1);
    expect(parsed.firstLineIndentMode, FirstLineIndentMode.custom);
    expect(parsed.firstLineIndentEm, 2);
    expect(parsed.hyphenation, isTrue);
    expect(parsed.alignMode, TypographyAlignMode.justify);
    expect(parsed.fontFamily, ReaderFontFamily.serif);
  });

  test('invalid values are clamped/fallback', () {
    final parsed = TypographySettings.parse(
      '{"lineHeight":99,"paragraphSpacingEm":-1,"marginLeft":999,'
      '"firstLineIndentMode":"unknown","alignMode":"unknown"}',
    );
    expect(parsed.lineHeight, 2.5);
    expect(parsed.paragraphSpacingEm, 0);
    expect(parsed.marginLeft, 80);
    expect(parsed.firstLineIndentMode, FirstLineIndentMode.followBook);
    expect(parsed.alignMode, TypographyAlignMode.followBook);
  });

  test('repository persists typography', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    final repository = BookRepository(db);
    const settings = TypographySettings(
      lineHeight: 1.9,
      hyphenation: true,
      marginTop: 30,
    );
    await repository.setTypography(settings);
    final loaded = await repository.getTypography();
    expect(loaded, settings);
    expect(loaded.hashCode, settings.hashCode);
    expect(loaded.lineHeight, 1.9);
    expect(loaded.hyphenation, isTrue);
    expect(loaded.marginTop, 30);
  });

  test('value equality distinguishes changes', () {
    const a = TypographySettings(lineHeight: 1.8, marginLeft: 24);
    final b = TypographySettings.parse(a.encode());
    final c = a.copyWith(marginRight: 28);
    expect(a, b);
    expect(a.hashCode, b.hashCode);
    expect(a, isNot(c));
  });

  test('density presets match and preserve non-density choices', () {
    const custom = TypographySettings(
      fontFamily: ReaderFontFamily.serif,
      alignMode: TypographyAlignMode.justify,
      hyphenation: true,
      firstLineIndentMode: FirstLineIndentMode.custom,
      firstLineIndentEm: 2.0,
    );
    expect(custom.matchesDensityPreset(TypographySettings.defaults), isTrue);
    expect(custom.matchesDensityPreset(TypographySettings.compact), isFalse);

    final applied = custom.applyDensityPreset(TypographySettings.loose);
    expect(applied.matchesDensityPreset(TypographySettings.loose), isTrue);
    expect(applied.lineHeight, TypographySettings.loose.lineHeight);
    expect(applied.marginLeft, TypographySettings.loose.marginLeft);
    expect(applied.fontFamily, ReaderFontFamily.serif);
    expect(applied.alignMode, TypographyAlignMode.justify);
    expect(applied.hyphenation, isTrue);
    expect(applied.firstLineIndentMode, FirstLineIndentMode.custom);
    expect(applied.firstLineIndentEm, 2.0);
  });
}
