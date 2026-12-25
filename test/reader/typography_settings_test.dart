import 'package:anchor_reader/core/db/app_database.dart';
import 'package:anchor_reader/data/repositories/book_repository.dart';
import 'package:anchor_reader/domain/reader/typography/typography_settings.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('defaults are stable', () {
    final settings = TypographySettings.parse(null);
    expect(settings.lineHeight, 1.7);
    expect(settings.paragraphSpacingEm, 0.6);
    expect(settings.marginLeft, 20);
    expect(settings.fontWeight, 400);
    expect(settings.syncHorizontalMargins, isTrue);
    expect(settings.firstLineIndentMode, FirstLineIndentMode.followBook);
    expect(settings.firstLineIndentFallbackEm, 1.5);
  });

  test('json round trip preserves values', () {
    const settings = TypographySettings(
      lineHeight: 2.1,
      paragraphSpacingEm: 1.2,
      letterSpacingEm: 0.05,
      wordSpacingEm: 0.1,
      fontWeight: 600,
      firstLineIndentMode: FirstLineIndentMode.custom,
      firstLineIndentEm: 2,
      marginTop: 24,
      marginBottom: 30,
      marginLeft: 32,
      marginRight: 36,
      syncHorizontalMargins: false,
      hyphenation: true,
      alignMode: TypographyAlignMode.justify,
      fontFamily: ReaderFontFamily.serif,
    );
    final parsed = TypographySettings.parse(settings.encode());
    expect(parsed.lineHeight, 2.1);
    expect(parsed.fontWeight, 600);
    expect(parsed.syncHorizontalMargins, isFalse);
    expect(parsed.firstLineIndentMode, FirstLineIndentMode.custom);
    expect(parsed.firstLineIndentEm, 2);
    expect(parsed.hyphenation, isTrue);
    expect(parsed.alignMode, TypographyAlignMode.justify);
    expect(parsed.fontFamily, ReaderFontFamily.serif);
  });

  test('invalid values are clamped/fallback', () {
    final parsed = TypographySettings.parse(
      '{"lineHeight":99,"paragraphSpacingEm":99,"marginLeft":0,"marginRight":999,'
      '"fontWeight":650,"firstLineIndentMode":"unknown","alignMode":"unknown"}',
    );
    expect(parsed.lineHeight, 3.0);
    expect(parsed.paragraphSpacingEm, 4.0);
    expect(parsed.marginLeft, 20);
    expect(parsed.marginRight, 80);
    expect(parsed.fontWeight, 700);
    expect(parsed.firstLineIndentMode, FirstLineIndentMode.followBook);
    expect(parsed.alignMode, TypographyAlignMode.followBook);

    final lowWeight = TypographySettings.parse('{"fontWeight":10}');
    final highWeight = TypographySettings.parse('{"fontWeight":1500}');
    expect(lowWeight.fontWeight, 100);
    expect(highWeight.fontWeight, 900);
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

  test('fontVariation getters match fontWeight and bold/heading clamp', () {
    const light = TypographySettings(fontWeight: 200);
    expect(light.textFontVariations.single.axis, 'wght');
    expect(light.textFontVariations.single.value, 200);
    expect(light.boldFontVariations.single.value, 600);
    expect(light.headingFontVariations.single.value, 600);

    const heavy = TypographySettings(fontWeight: 800);
    expect(heavy.textFontVariations.single.value, 800);
    expect(heavy.boldFontVariations.single.value, 900);
    expect(heavy.headingFontVariations.single.value, 900);
  });

  test('fontFamily capability metadata gates effective fontWeight safely', () {
    expect(ReaderFontFamily.system.supportsFontWeight, isTrue);
    expect(ReaderFontFamily.system.fontFamily, isNull);
    expect(ReaderFontFamily.serif.supportsFontWeight, isTrue);
    expect(ReaderFontFamily.serif.fontFamily, 'serif');
    expect(ReaderFontFamily.sansSerif.supportsFontWeight, isFalse);
    expect(ReaderFontFamily.sansSerif.fontFamily, 'sans-serif');

    const sansWithCustomWeight = TypographySettings(
      fontFamily: ReaderFontFamily.sansSerif,
      fontWeight: 700,
    );
    expect(sansWithCustomWeight.supportsFontWeight, isFalse);
    expect(sansWithCustomWeight.effectiveTextFontWeight, isNull);
    expect(sansWithCustomWeight.effectiveTextFontVariations, isNull);
    expect(sansWithCustomWeight.fontWeight, 700);

    final switchedBack =
        sansWithCustomWeight.copyWith(fontFamily: ReaderFontFamily.serif);
    expect(switchedBack.supportsFontWeight, isTrue);
    expect(switchedBack.effectiveTextFontVariations?.single.value, 700);
  });
}
