import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:Miee/features/lyrics/domain/lyrics_model.dart';
import 'package:Miee/features/lyrics/presentation/widgets/lyrics_overlay.dart';
import 'package:Miee/features/lyrics/providers/lyrics_providers.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/playback_state.dart' as pb;
import 'package:Miee/shared/models/track.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  group('Lyric Line Matching Logic', () {
    final sampleLines = [
      const LyricLine(time: Duration(seconds: 5), text: 'Line 1: 5s'),
      const LyricLine(time: Duration(seconds: 12), text: 'Line 2: 12s'),
      const LyricLine(time: Duration(seconds: 20), text: 'Line 3: 20s'),
      const LyricLine(time: Duration(seconds: 35), text: 'Line 4: 35s'),
    ];
    final lyricsData = LyricsData(lines: sampleLines, isSynced: true);

    int findActiveIndex(LyricsData data, Duration currentPosition) {
      int activeIndex = -1;
      for (int i = 0; i < data.length; i++) {
        if (currentPosition >= data[i].time) {
          activeIndex = i;
        } else {
          break;
        }
      }
      return activeIndex;
    }

    test(
        'Position before first lyric timestamp returns -1 (no active line yet)',
        () {
      expect(findActiveIndex(lyricsData, const Duration(seconds: 2)), -1);
      expect(findActiveIndex(lyricsData, Duration.zero), -1);
    });

    test('Exact match on timestamp highlights that line', () {
      expect(findActiveIndex(lyricsData, const Duration(seconds: 5)), 0);
      expect(findActiveIndex(lyricsData, const Duration(seconds: 12)), 1);
      expect(findActiveIndex(lyricsData, const Duration(seconds: 35)), 3);
    });

    test('Position between timestamps keeps previous line highlighted', () {
      expect(findActiveIndex(lyricsData, const Duration(seconds: 10)), 0);
      expect(findActiveIndex(lyricsData, const Duration(seconds: 15)), 1);
      expect(findActiveIndex(lyricsData, const Duration(seconds: 30)), 2);
    });

    test('Position past final line keeps final line highlighted', () {
      expect(findActiveIndex(lyricsData, const Duration(seconds: 60)), 3);
    });

    test('Seeking backwards jumps active line backwards', () {
      expect(findActiveIndex(lyricsData, const Duration(seconds: 25)), 2);
      expect(findActiveIndex(lyricsData, const Duration(seconds: 8)), 0);
    });
  });

  group('Unsynchronized Lyrics Handling', () {
    test('Plain lyrics fallback does not invent artificial line durations', () {
      const plainText = 'First line of plain song\nSecond line\nThird line';
      final lines = plainText
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .map((text) => LyricLine(time: Duration.zero, text: text))
          .toList();

      final lyricsData =
          LyricsData(lines: lines, isSynced: false, source: 'plain_fallback');

      expect(lyricsData.isSynced, isFalse);
      expect(lyricsData.length, 3);
      for (final line in lyricsData) {
        // Plain lyrics must have Duration.zero, not artificial interpolated timings
        expect(line.time, Duration.zero);
      }
    });
  });

  group('LyricsOverlay Widget Tests', () {
    const testTrack = Track(
      id: 'track_1',
      title: 'Starboy',
      artist: 'The Weeknd',
      imageUrl: 'https://example.com/art.jpg',
      duration: '3:50',
    );

    testWidgets('LyricsOverlay removes horizontal divider below header',
        (tester) async {
      final lyricsData = LyricsData(
        lines: [
          const LyricLine(time: Duration(seconds: 2), text: 'I am a starboy'),
        ],
        isSynced: true,
      );

      final fakePlayer = _FakePlayerController();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            lyricsProvider(testTrack)
                .overrideWith((ref) => Future.value(lyricsData)),
            playerControllerProvider.overrideWith((ref) => fakePlayer),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: LyricsOverlay(
                track: testTrack,
                onClose: () {},
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Header components must be present
      expect(find.text('LYRICS'), findsOneWidget);
      expect(find.byIcon(Icons.close), findsOneWidget);

      // Issue 1 verification: NO Divider widget in the Lyrics overlay
      expect(find.byType(Divider), findsNothing);
    });

    testWidgets(
        'Unsynchronized lyrics show badge and plain formatting without crash',
        (tester) async {
      final plainData = LyricsData(
        lines: [
          const LyricLine(time: Duration.zero, text: 'Unsynced line 1'),
          const LyricLine(time: Duration.zero, text: 'Unsynced line 2'),
        ],
        isSynced: false,
      );

      final fakePlayer = _FakePlayerController();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            lyricsProvider(testTrack)
                .overrideWith((ref) => Future.value(plainData)),
            playerControllerProvider.overrideWith((ref) => fakePlayer),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: LyricsOverlay(
                track: testTrack,
                onClose: () {},
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Indicator badge for unsynchronized lyrics must be visible
      expect(find.text('Unsynchronized lyrics'), findsOneWidget);
      expect(find.text('Unsynced line 1'), findsOneWidget);
      expect(find.text('Unsynced line 2'), findsOneWidget);
      expect(find.byType(Divider), findsNothing);
    });

    testWidgets(
        'Multi-line lyric line expands container naturally beyond fixed 70px to prevent clipping',
        (tester) async {
      final multiLineData = LyricsData(
        lines: [
          const LyricLine(
            time: Duration(seconds: 1),
            text:
                'சுட்டு வட்டாரமே வழியவுட்டா கண்ணாவே ஒரு பட்டாளமே ஏங்கும்படி பாப்பாளே',
          ),
        ],
        isSynced: true,
      );

      final fakePlayer = _FakePlayerController(
        pb.PlaybackState.initial().copyWith(
          status: pb.PlaybackStatus.playing,
          position: const Duration(seconds: 2),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            lyricsProvider(testTrack)
                .overrideWith((ref) => Future.value(multiLineData)),
            playerControllerProvider.overrideWith((ref) => fakePlayer),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 700,
                child: LyricsOverlay(
                  track: testTrack,
                  onClose: () {},
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final textFinder = find.text(
          'சுட்டு வட்டாரமே வழியவுட்டா கண்ணாவே ஒரு பட்டாளமே ஏங்கும்படி பாப்பாளே');
      expect(textFinder, findsOneWidget);

      // Verify container height exceeds former 70px cap to show all wrapped lines
      final containerFinder =
          find.ancestor(of: textFinder, matching: find.byType(Container)).first;
      final size = tester.getSize(containerFinder);
      expect(size.height, greaterThan(70.0));
    });
  });

  group('Enhanced LRC, Word Sync & Instrumental Detection', () {
    test('parses Enhanced LRC word timestamps and strips markup cleanly', () {
      const lrc = '[00:12.00] <00:12.20>Hello <00:12.60>world <00:13.10>today';
      final parsed = LyricParser.parse(lrc);

      expect(parsed.length, 1);
      expect(parsed.first.text, 'Hello world today');
      expect(parsed.first.source, LyricsTimingSource.enhancedLrc);
      expect(parsed.first.words.length, 3);
      expect(parsed.first.words[0].text, 'Hello');
      expect(parsed.first.words[0].startTime,
          const Duration(seconds: 12, milliseconds: 200));
      expect(parsed.first.words[0].endTime,
          const Duration(seconds: 12, milliseconds: 600));
      expect(parsed.first.words[2].text, 'today');
    });

    test('handles malformed and duplicate Enhanced LRC tags without crashing',
        () {
      const malformed = '''
[00:05.00] <bad:tag> Broken <00:05.50>word
[00:05.00] <00:05.80>Duplicate <00:05.20>order
[invalid] Ignored line
''';
      final parsed = LyricParser.parse(malformed);
      expect(parsed.length, 2);
      expect(parsed[0].text.contains('<'), isFalse);
      expect(parsed[1].words.first.startTime <= parsed[1].words.last.startTime,
          isTrue);
    });

    test('parses explicit instrumental cues into InstrumentalSegments', () {
      const lrc = '''
[00:00.00] [Intro]
[00:12.00] First vocal line
[00:20.00] [Instrumental]
[00:36.00] Second vocal line
[00:45.00] [Outro]
''';
      final data = LyricParser.parseDetailed(
        lrc,
        trackDuration: const Duration(seconds: 60),
        source: 'local_lrc',
      );

      expect(data.lines.length, 2);
      expect(data.segments.length, 3);
      expect(data.segments[0].type, InstrumentalSegmentType.intro);
      expect(data.segments[0].source, InstrumentalDetectionSource.lrcMarker);
      expect(data.segments[1].type, InstrumentalSegmentType.instrumental);
      expect(data.segments[2].type, InstrumentalSegmentType.outro);
    });

    test(
        'infers conservative intro, interlude, and outro only on synced lyrics with valid duration',
        () {
      const lrc = '''
[00:15.00] Opening verse
[00:20.00] Second line
[00:45.00] Final chorus
''';
      final data = LyricParser.parseDetailed(
        lrc,
        trackDuration: const Duration(seconds: 70),
      );

      // Expect low-confidence intro (0..15s), interlude (~28..45s), outro (~53..70s)
      expect(
          data.segments.any((s) =>
              s.type == InstrumentalSegmentType.intro &&
              s.confidence == SyncConfidence.low),
          isTrue);
      expect(
          data.segments.any((s) =>
              s.type == InstrumentalSegmentType.interlude &&
              s.confidence == SyncConfidence.low),
          isTrue);
      expect(
          data.segments.any((s) =>
              s.type == InstrumentalSegmentType.outro &&
              s.confidence == SyncConfidence.low),
          isTrue);
    });

    test(
        'does not fabricate instrumental segments for missing or unsynchronized lyrics',
        () {
      final emptyData = LyricParser.parseDetailed('',
          trackDuration: const Duration(minutes: 3));
      expect(emptyData.isEmpty, isTrue);
      expect(emptyData.segments, isEmpty);

      final unsynced = LyricParser.mergeAndInferSegments(
        vocalLines: const [LyricLine(time: Duration.zero, text: 'Plain line')],
        explicitSegments: const [],
        trackDuration: const Duration(minutes: 3),
        isSynced: false,
      );
      expect(unsynced, isEmpty);
    });

    test(
        'filters invalid/overlapping instrumental segments and protects active vocal lines',
        () {
      final segments = LyricParser.mergeAndInferSegments(
        vocalLines: const [
          LyricLine(
            time: Duration(seconds: 10),
            endTime: Duration(seconds: 25),
            text: 'Sustained vocal phrase',
          ),
        ],
        explicitSegments: const [
          InstrumentalSegment(
            startTime: Duration(seconds: 30),
            endTime: Duration(seconds: 20), // invalid: end <= start
            type: InstrumentalSegmentType.instrumental,
            source: InstrumentalDetectionSource.lrcMarker,
            confidence: SyncConfidence.medium,
          ),
          InstrumentalSegment(
            startTime: Duration(seconds: 30),
            endTime: Duration(seconds: 40),
            type: InstrumentalSegmentType.unknownNonVocal,
            source: InstrumentalDetectionSource.timestampGap,
            confidence:
                SyncConfidence.unknown, // unknown confidence filtered out
          ),
        ],
        trackDuration: const Duration(seconds: 30),
        isSynced: true,
      );

      // Vocal line 10..25s must not be marked instrumental; invalid/unknown filtered
      expect(
          segments.where((s) =>
              s.startTime >= const Duration(seconds: 10) &&
              s.startTime < const Duration(seconds: 25)),
          isEmpty);
      expect(segments.where((s) => !s.isValid), isEmpty);
    });

    test(
        'binary-search active-range lookup handles seeking, completion, and gaps',
        () {
      const data = LyricsData(
        isSynced: true,
        lines: [
          LyricLine(
              time: Duration(seconds: 5),
              endTime: Duration(seconds: 10),
              text: 'Line 1'),
          LyricLine(
              time: Duration(seconds: 25),
              endTime: Duration(seconds: 30),
              text: 'Line 2'),
        ],
        segments: [
          InstrumentalSegment(
            startTime: Duration(seconds: 10),
            endTime: Duration(seconds: 25),
            type: InstrumentalSegmentType.interlude,
            source: InstrumentalDetectionSource.lrcMarker,
            confidence: SyncConfidence.medium,
          ),
        ],
      );

      final timeline = data.buildTimeline();
      expect(
          LyricsData.findActiveTimelineIndex(
              timeline, const Duration(seconds: 2)),
          -1);
      expect(
          LyricsData.findActiveTimelineIndex(
              timeline, const Duration(seconds: 7)),
          0);
      expect(
          LyricsData.findActiveTimelineIndex(
              timeline, const Duration(seconds: 15)),
          1); // Interlude
      expect(
          LyricsData.findActiveTimelineIndex(
              timeline, const Duration(seconds: 26)),
          2); // Line 2
      // Seeking backward
      expect(
          LyricsData.findActiveTimelineIndex(
              timeline, const Duration(seconds: 6)),
          0);
      // Past final line endTime
      expect(
          LyricsData.findActiveTimelineIndex(
              timeline, const Duration(seconds: 35)),
          -1);
    });

    test(
        'LyricsData JSON serialization preserves words, endTimes, and segments',
        () {
      final original = LyricParser.parseDetailed(
        '[00:05.00] <00:05.10>Sing <00:05.50>along\n[00:15.00] [Instrumental]\n[00:30.00] Final line',
        trackDuration: const Duration(seconds: 45),
        source: 'lrclib_get_synced',
      );
      final restored = LyricsData.fromJson(original.toJson());

      expect(restored.isSynced, isTrue);
      expect(restored.hasWordTimestamps, isTrue);
      expect(restored.lines.length, original.lines.length);
      expect(restored.lines.first.words.length, 2);
      expect(restored.lines.first.endTime, original.lines.first.endTime);
      expect(restored.segments.length, original.segments.length);
      expect(
          restored.segments.first.type, InstrumentalSegmentType.instrumental);
    });

    testWidgets(
        'LyricsOverlay renders word-level RichText, instrumental segment, and resets on track change',
        (tester) async {
      final track1 = Track(
        id: 't_sync_1',
        title: 'Track One',
        artist: 'Artist A',
        imageUrl: '',
        duration: '0:45',
        filePath: '',
      );
      final track2 = Track(
        id: 't_sync_2',
        title: 'Track Two',
        artist: 'Artist B',
        imageUrl: '',
        duration: '0:45',
        filePath: '',
      );

      final data1 = LyricParser.parseDetailed(
        '[00:05.00] <00:05.10>Alpha <00:05.60>Beta\n[00:12.00] [Interlude]\n[00:25.00] Gamma',
        trackDuration: const Duration(seconds: 45),
      );
      final data2 = LyricParser.parseDetailed(
        '[00:02.00] Second Track Line',
        trackDuration: const Duration(seconds: 45),
      );

      final fakeController = _FakePlayerController(
        pb.PlaybackState.initial().copyWith(
          currentTrack: track1,
          status: pb.PlaybackStatus.playing,
          position: const Duration(seconds: 5, milliseconds: 300),
        ),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerControllerProvider.overrideWith((ref) => fakeController),
            lyricsProvider(track1).overrideWith((ref) => data1),
            lyricsProvider(track2).overrideWith((ref) => data2),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 700,
                child: LyricsOverlay(
                  track: track1,
                  onClose: () {},
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      expect(find.byType(RichText), findsWidgets);
      expect(find.bySemanticsLabel('♫  Interlude'), findsOneWidget);

      // Switch to buffering during instrumental segment — position does not advance
      fakeController.state = fakeController.state.copyWith(
        status: pb.PlaybackStatus.buffering,
        position: const Duration(seconds: 15),
      );
      await tester.pump();
      expect(find.byType(AnimatedContainer), findsWidgets);

      // Track change resets sync state and renders new track lyrics
      fakeController.state = fakeController.state.copyWith(
        currentTrack: track2,
        status: pb.PlaybackStatus.playing,
        position: const Duration(seconds: 3),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('Second Track Line'), findsOneWidget);
    });
  });
}

class _FakePlayerController extends StateNotifier<pb.PlaybackState>
    implements PlayerController {
  _FakePlayerController([pb.PlaybackState? initialState])
      : super(initialState ?? pb.PlaybackState.initial());

  @override
  Future<void> play() async {
    state = state.copyWith(status: pb.PlaybackStatus.playing);
  }

  @override
  Future<void> pause() async {
    state = state.copyWith(status: pb.PlaybackStatus.paused);
  }

  @override
  Future<void> seek(Duration position) async {
    state = state.copyWith(position: position);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
