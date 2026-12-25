import 'package:anchor_reader/domain/reader/navigation/scroll_jitter_filter.dart';
import 'package:anchor_reader/features/favorites/word_note_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  group('ScrollJitterFilter (physical-pixel adaptive)', () {
    test('quantizes slow drags to exact 1-physical-pixel steps across DPRs without losing travel', () {
      for (final dpr in [2.0, 2.625, 3.0, 3.5]) {
        final filter = ScrollJitterFilter(
          reversalPhysicalPixels: 6.0,
          passthroughPhysicalPixels: 16.0,
        );

        // Simulate 40 slow frames of 0.35 physical pixels each = 14.0 physical pixels total.
        final frameLogicalDelta = -0.35 / dpr;
        var emittedPx = 0.0;
        var minNonZeroStepPx = double.infinity;
        var maxNonZeroStepPx = 0.0;

        for (var i = 0; i < 40; i++) {
          final outLogical = filter.filter(
            frameLogicalDelta,
            devicePixelRatio: dpr,
          );
          final outPx = outLogical * dpr;
          if (outPx != 0.0) {
            // Every emitted step must be an exact integer number of physical pixels.
            expect((outPx - outPx.round()).abs(), lessThan(1e-6));
            final absStep = outPx.abs();
            if (absStep < minNonZeroStepPx) minNonZeroStepPx = absStep;
            if (absStep > maxNonZeroStepPx) maxNonZeroStepPx = absStep;
            emittedPx += outPx;
          }
        }

        // Minimum step is strictly 1 physical pixel (never > 1px burst).
        expect(minNonZeroStepPx, closeTo(1.0, 1e-6));
        expect(maxNonZeroStepPx, closeTo(1.0, 1e-6));
        // Total travel is preserved to within < 1px remainder.
        expect(emittedPx, closeTo(-14.0, 1e-6));
      }
    });

    test('absorbs opposite-direction micro jitter and flips cleanly after threshold', () {
      const dpr = 2.625;
      final filter = ScrollJitterFilter(
        reversalPhysicalPixels: 6.0,
        passthroughPhysicalPixels: 16.0,
      );

      // Establish downward direction (-3 physical pixels).
      expect(filter.filter(-3.0 / dpr, devicePixelRatio: dpr) * dpr, closeTo(-3.0, 1e-6));

      // Opposite-direction noise (< 6px) is absorbed.
      expect(filter.filter(2.0 / dpr, devicePixelRatio: dpr), 0.0);
      expect(filter.filter(3.5 / dpr, devicePixelRatio: dpr), 0.0);

      // Continuing in original direction clears pending reversal noise.
      expect(filter.filter(-1.0 / dpr, devicePixelRatio: dpr) * dpr, closeTo(-1.0, 1e-6));

      // Intentional reversal crossing 6px emits only the integer excess.
      expect(filter.filter(4.0 / dpr, devicePixelRatio: dpr), 0.0);
      expect(filter.filter(3.4 / dpr, devicePixelRatio: dpr) * dpr, closeTo(1.0, 1e-6));
      // Subsequent same-direction frame uses the preserved 0.4px remainder.
      expect(filter.filter(0.7 / dpr, devicePixelRatio: dpr) * dpr, closeTo(1.0, 1e-6));
    });

    test('passes fast scroll deltas through with zero latency', () {
      const dpr = 2.625;
      final filter = ScrollJitterFilter(passthroughPhysicalPixels: 16.0);
      final fastDown = -20.0 / dpr;
      final fastUp = 18.0 / dpr;
      expect(filter.filter(fastDown, devicePixelRatio: dpr), fastDown);
      expect(filter.filter(fastUp, devicePixelRatio: dpr), fastUp);
    });

    test('reset clears accumulated direction and remainder', () {
      const dpr = 3.5;
      final filter = ScrollJitterFilter(reversalPhysicalPixels: 6.0);
      expect(filter.filter(-2.0 / dpr, devicePixelRatio: dpr) * dpr, closeTo(-2.0, 1e-6));
      filter.reset();
      expect(filter.filter(1.0 / dpr, devicePixelRatio: dpr) * dpr, closeTo(1.0, 1e-6));
    });
  });

  group('WordNotePage localized keyboard-only time picker', () {
    testWidgets('opens Chinese keyboard-input time picker without clock dial',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('zh', 'CN'),
          supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: WordNotePage(
            word: 'anchor',
            initialNote: 'sample note',
            initialTimestamp: DateTime(2026, 12, 12, 14, 35),
            returnDetailedResult: true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap timestamp row to open date picker first.
      await tester.tap(find.text('修改'));
      await tester.pumpAndSettle();

      // Confirm date picker (Chinese localized "确定").
      expect(find.text('确定'), findsOneWidget);
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();

      // Time picker should open directly in inputOnly mode with Chinese labels.
      expect(find.text('输入时间'), findsOneWidget);
      expect(find.text('时'), findsOneWidget);
      expect(find.text('分'), findsOneWidget);
      // inputOnly hides the dial/keyboard toggle icon.
      expect(find.byIcon(Icons.access_time), findsNothing);
      expect(find.byIcon(Icons.keyboard_alt_outlined), findsNothing);

      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
    });
  });
}
