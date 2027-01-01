import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/lyrics/domain/lyrics_model.dart';
import 'package:Miee/features/search/data/playback_source_resolver.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

YouTubeVideo _video({
  required String id,
  required String title,
  required String channel,
  required String duration,
}) {
  return YouTubeVideo(
    id: id,
    title: title,
    channelTitle: channel,
    thumbnailUrl: 'https://example.com/$id.jpg',
    duration: duration,
    viewCount: '',
    rawTitle: title,
    rawChannelTitle: channel,
  );
}

void main() {
  group('Batch 7.4 Part A — Studio Audio & Topic Source Priority', () {
    late PlaybackSourceResolver resolver;

    setUp(() {
      resolver = PlaybackSourceResolver();
    });

    test(
        '1 & 2. matching Topic studio audio beats longer music video for Alaakaa Loova',
        () {
      final topic = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'topicAlaakaa',
          title: 'Alaakaa Loova',
          channel: 'Sai Abhyankkar - Topic',
          duration: '3:30',
        ),
        cleanTitle: 'Alaakaa Loova',
        cleanArtist: 'Sai Abhyankkar',
        targetDurationSec: 210,
      );
      final mv = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'mvAlaakaa001',
          title: 'Alaakaa Loova (Official Music Video)',
          channel: 'Think Music India',
          duration: '4:12',
        ),
        cleanTitle: 'Alaakaa Loova',
        cleanArtist: 'Sai Abhyankkar',
        targetDurationSec: 210,
      );
      expect(topic.score, greaterThan(mv.score));
    });

    test('official studio audio beats official music video for Aeroplane', () {
      final audio = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'audAero00001',
          title: 'Aeroplane (Official Audio)',
          channel: 'Paal Dabba',
          duration: '2:48',
        ),
        cleanTitle: 'Aeroplane',
        cleanArtist: 'Paal Dabba',
        targetDurationSec: 168,
      );
      final mv = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'mvAero000001',
          title: 'Aeroplane (Official Music Video)',
          channel: 'Think Music India',
          duration: '3:50',
        ),
        cleanTitle: 'Aeroplane',
        cleanArtist: 'Paal Dabba',
        targetDurationSec: 168,
      );
      expect(audio.score, greaterThan(mv.score));
    });

    test(
        '3, 4 & 5. incorrect Topic upload does not beat matching official artist',
        () {
      final wrongTopic = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'wrongTopic01',
          title: 'Aeroplane',
          channel: 'Red Hot Chili Peppers - Topic',
          duration: '2:48',
        ),
        cleanTitle: 'Aeroplane',
        cleanArtist: 'Paal Dabba',
        targetDurationSec: 168,
      );
      final correctArtist = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'correctArt01',
          title: 'Aeroplane (Official Audio)',
          channel: 'Paal Dabba',
          duration: '2:48',
        ),
        cleanTitle: 'Aeroplane',
        cleanArtist: 'Paal Dabba',
        targetDurationSec: 168,
      );
      expect(correctArtist.score, greaterThan(wrongTopic.score));
    });

    test(
        '7, 8 & 9. penalizes live, cover, and remix when studio recording is requested',
        () {
      final studio = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'std000000001',
          title: 'Munbe Vaa (Official Audio)',
          channel: 'A.R. Rahman - Topic',
          duration: '5:59',
        ),
        cleanTitle: 'Munbe Vaa',
        cleanArtist: 'A.R. Rahman',
        targetDurationSec: 359,
      );
      final live = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'liv000000001',
          title: 'Munbe Vaa (Live Concert)',
          channel: 'A.R. Rahman',
          duration: '5:59',
        ),
        cleanTitle: 'Munbe Vaa',
        cleanArtist: 'A.R. Rahman',
        targetDurationSec: 359,
      );
      final cover = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'cov000000001',
          title: 'Munbe Vaa Cover',
          channel: 'Random Singer',
          duration: '5:59',
        ),
        cleanTitle: 'Munbe Vaa',
        cleanArtist: 'A.R. Rahman',
        targetDurationSec: 359,
      );
      final remix = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'rem000000001',
          title: 'Munbe Vaa Remix',
          channel: 'DJ Mix',
          duration: '5:59',
        ),
        cleanTitle: 'Munbe Vaa',
        cleanArtist: 'A.R. Rahman',
        targetDurationSec: 359,
      );
      expect(studio.score, greaterThan(live.score));
      expect(studio.score, greaterThan(cover.score));
      expect(studio.score, greaterThan(remix.score));
    });

    test(
        '11 & 12. music video remains eligible fallback when no studio source exists',
        () {
      final mvOnly = resolver.evaluateCandidateForTesting(
        candidate: _video(
          id: 'mvOnly000001',
          title: 'Alaakaa Loova (Official Music Video)',
          channel: 'Think Music India',
          duration: '4:12',
        ),
        cleanTitle: 'Alaakaa Loova',
        cleanArtist: 'Sai Abhyankkar',
        targetDurationSec: 252,
      );
      expect(mvOnly.score, greaterThanOrEqualTo(30));
    });
  });

  group('Batch 7.4 Part B — Verified Instrumental Segment Detection', () {
    final lyricsWithSegments = LyricsData(
      isSynced: true,
      lines: const [
        LyricLine(time: Duration(seconds: 20), text: 'First lyric line'),
        LyricLine(time: Duration(seconds: 60), text: 'Second lyric line'),
        LyricLine(time: Duration(seconds: 100), text: 'Final lyric line'),
      ],
      segments: const [
        InstrumentalSegment(
          startTime: Duration.zero,
          endTime: Duration(seconds: 20),
          type: InstrumentalSegmentType.intro,
          source: InstrumentalDetectionSource.lrcMarker,
          confidence: SyncConfidence.high,
        ),
        InstrumentalSegment(
          startTime: Duration(seconds: 40),
          endTime: Duration(seconds: 55),
          type: InstrumentalSegmentType.interlude,
          source: InstrumentalDetectionSource.captionMarker,
          confidence: SyncConfidence.medium,
        ),
        InstrumentalSegment(
          startTime: Duration(seconds: 70),
          endTime: Duration(seconds: 90),
          type: InstrumentalSegmentType.interlude,
          source: InstrumentalDetectionSource.timestampGap,
          confidence: SyncConfidence.low,
        ),
        InstrumentalSegment(
          startTime: Duration(seconds: 120),
          endTime: Duration(seconds: 150),
          type: InstrumentalSegmentType.outro,
          source: InstrumentalDetectionSource.lrcMarker,
          confidence: SyncConfidence.high,
        ),
      ],
    );

    test('1, 2 & 3. detects verified intro, interlude, and outro segments', () {
      expect(
        lyricsWithSegments
            .findActiveVerifiedInstrumentalSegment(const Duration(seconds: 10))
            ?.type,
        InstrumentalSegmentType.intro,
      );
      expect(
        lyricsWithSegments
            .findActiveVerifiedInstrumentalSegment(const Duration(seconds: 45))
            ?.type,
        InstrumentalSegmentType.interlude,
      );
      expect(
        lyricsWithSegments
            .findActiveVerifiedInstrumentalSegment(const Duration(seconds: 130))
            ?.type,
        InstrumentalSegmentType.outro,
      );
    });

    test(
        '4 & 8. hides ♪ on active lyrics and ignores inferred timestampGap entries',
        () {
      expect(
        lyricsWithSegments
            .findActiveVerifiedInstrumentalSegment(const Duration(seconds: 20)),
        isNull,
      );
      expect(
        lyricsWithSegments
            .findActiveVerifiedInstrumentalSegment(const Duration(seconds: 80)),
        isNull,
      );
    });

    test('7. missing instrumental metadata safely returns null', () {
      const noSegments = LyricsData(
        isSynced: true,
        lines: [
          LyricLine(time: Duration(seconds: 10), text: 'Hello'),
        ],
      );
      expect(
        noSegments.findActiveVerifiedInstrumentalSegment(
          const Duration(seconds: 2),
        ),
        isNull,
      );
    });
  });
}
