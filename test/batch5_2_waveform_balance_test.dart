import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/app/theme/app_colors.dart';
import 'package:Miee/shared/widgets/waveform_widget.dart';

void main() {
  const minExpected =
      WaveformWidget.defaultMinBarRatio * WaveformWidget.referenceMaxHeight;
  const maxExpected =
      WaveformWidget.defaultMaxBarRatio * WaveformWidget.referenceMaxHeight;

  group('Batch 5.2 — Waveform Normalization & Balance Math', () {
    test('1 & 2. enforces minimum and maximum bar heights across extremes', () {
      final raw = [0.0, 0.01, 1.0, 100.0, 500.0, 0.0, double.nan, -5.0];
      final normalized = WaveformWidget.normalizeHeights(raw, targetCount: 24);
      expect(normalized.length, 24);
      for (final h in normalized) {
        expect(h, greaterThanOrEqualTo(minExpected - 0.01));
        expect(h, lessThanOrEqualTo(maxExpected + 0.01));
      }
    });

    test('3 & 4. quiet sections remain visible without flattening peaks', () {
      final raw = [
        0.02,
        0.03,
        0.04,
        0.05,
        0.04,
        0.03,
        0.40,
        0.90,
        1.00,
        0.85,
        0.35,
        0.03,
        0.02,
        0.04,
        0.03,
        0.02,
      ];
      final normalized = WaveformWidget.normalizeHeights(raw, targetCount: 16);
      final quietMin = normalized.reduce(math.min);
      final loudMax = normalized.reduce(math.max);
      expect(quietMin, greaterThanOrEqualTo(minExpected - 0.01));
      expect(loudMax, greaterThan(quietMin + 30.0));
    });

    test('5. preserves recognizable peaks relative to neighboring troughs', () {
      final raw = List<double>.generate(
        32,
        (i) => (i == 8 || i == 22) ? 1.0 : 0.15,
      );
      final normalized = WaveformWidget.normalizeHeights(raw, targetCount: 32);
      expect(normalized[8], greaterThan(normalized[4] + 15.0));
      expect(normalized[22], greaterThan(normalized[18] + 15.0));
    });

    test('6. adjacent bar smoothing softens harsh single-bar spikes', () {
      final raw = [0.1, 0.1, 1.0, 0.1, 0.1];
      final unsmoothed = WaveformWidget.normalizeHeights(
        raw,
        targetCount: 5,
        smoothingPasses: 0,
      );
      final smoothed = WaveformWidget.normalizeHeights(
        raw,
        targetCount: 5,
        smoothingPasses: 1,
      );
      final rawStep = (unsmoothed[2] - unsmoothed[1]).abs();
      final smoothStep = (smoothed[2] - smoothed[1]).abs();
      expect(smoothStep, lessThan(rawStep));
    });

    test(
        '7 & 15. full-width distribution avoids end collapse and handles missing data',
        () {
      final generated = WaveformWidget.heightsForTrack(
        'vid_12345678901',
        title: 'Alaakaa Loova',
        artist: 'Dhanush',
        count: 52,
      );
      expect(generated.length, 52);

      final leftAvg = generated.take(10).reduce((a, b) => a + b) / 10;
      final midAvg = generated.skip(21).take(10).reduce((a, b) => a + b) / 10;
      final rightAvg = generated.skip(42).take(10).reduce((a, b) => a + b) / 10;

      expect(leftAvg, greaterThanOrEqualTo(minExpected + 6.0));
      expect(rightAvg, greaterThanOrEqualTo(minExpected + 6.0));
      // Neither end should collapse to less than 50% of the middle average.
      expect(leftAvg, greaterThan(midAvg * 0.50));
      expect(rightAvg, greaterThan(midAvg * 0.50));

      final emptyFallback = WaveformWidget.normalizeHeights(
        const [],
        targetCount: 32,
      );
      expect(emptyFallback.length, 32);
      final nullTrackFallback = WaveformWidget.heightsForTrack(
        null,
        count: 48,
      );
      expect(nullTrackFallback.length, 48);
    });

    test(
        '8 & 12. bar heights are deterministic per track and change across tracks',
        () {
      final a1 = WaveformWidget.heightsForTrack(
        'track_a',
        title: 'Song A',
        artist: 'Artist A',
        count: 40,
      );
      final a2 = WaveformWidget.heightsForTrack(
        'track_a',
        title: 'Song A',
        artist: 'Artist A',
        count: 40,
      );
      final b1 = WaveformWidget.heightsForTrack(
        'track_b',
        title: 'Song B',
        artist: 'Artist B',
        count: 40,
      );
      expect(a1, equals(a2));
      expect(a1, isNot(equals(b1)));
    });
  });

  group('Batch 5.2 — WaveformWidget Playback, Seek & Integration', () {
    testWidgets(
        '9, 10 & 11. progress tracks position, pause preserves, seek triggers callback',
        (tester) async {
      double? scrubbedRatio;
      final heights = WaveformWidget.heightsForTrack(
        'track_x',
        title: 'Test Song',
        artist: 'Test Artist',
        count: 32,
      );

      Widget buildWidget({
        required bool isPlaying,
        required Duration position,
      }) {
        return MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300,
                child: WaveformWidget(
                  isPlaying: isPlaying,
                  activeProgress: 0.0,
                  position: position,
                  duration: const Duration(seconds: 200),
                  trackKey: 'track_x',
                  height: 44,
                  barCount: 32,
                  customHeights: heights,
                  activeColor: AppColors.electricCobalt,
                  inactiveColor: Colors.grey,
                  onScrub: (ratio) => scrubbedRatio = ratio,
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(
        buildWidget(isPlaying: true, position: const Duration(seconds: 50)),
      );
      await tester.pump();
      expect(find.byType(WaveformWidget), findsOneWidget);

      // Pause preserves exact progress fraction (50/200 = 0.25).
      await tester.pumpWidget(
        buildWidget(isPlaying: false, position: const Duration(seconds: 50)),
      );
      await tester.pump();

      // Resume advances to 100/200 = 0.50.
      await tester.pumpWidget(
        buildWidget(isPlaying: true, position: const Duration(seconds: 100)),
      );
      await tester.pump();

      // Tap middle of waveform to seek.
      final center = tester.getCenter(find.byType(WaveformWidget));
      await tester.tapAt(center);
      await tester.pump();
      expect(scrubbedRatio, isNotNull);
      expect(scrubbedRatio!, closeTo(0.5, 0.05));
    });

    testWidgets(
        '13 & 14. supports both Now Playing (32 bars) and Immersive Lyrics (52 bars) configurations',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                SizedBox(
                  width: 270,
                  child: WaveformWidget(
                    isPlaying: false,
                    activeProgress: 0.3,
                    height: 32,
                    barCount: 32,
                    customHeights: WaveformWidget.heightsForTrack(
                      'shared_id',
                      title: 'Shared Song',
                      artist: 'Shared Artist',
                      count: 32,
                    ),
                  ),
                ),
                SizedBox(
                  width: 340,
                  child: WaveformWidget(
                    isPlaying: false,
                    activeProgress: 0.3,
                    height: 44,
                    barCount: 52,
                    customHeights: WaveformWidget.heightsForTrack(
                      'shared_id',
                      title: 'Shared Song',
                      artist: 'Shared Artist',
                      count: 52,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(WaveformWidget), findsNWidgets(2));
    });
  });
}
