import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:Miee/core/audio/preloading/next_track_preloader.dart';
import 'package:Miee/core/audio/preloading/preload_models.dart';
import 'package:Miee/core/audio/youtube_audio_service.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/features/search/data/playback_source_resolver.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/music_result_classifier.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/track.dart';

class _FakeYouTubeRepository extends YouTubeRepository {
  final List<YouTubeVideo> defaultResponse;
  final List<String> executedQueries = [];

  _FakeYouTubeRepository({
    this.defaultResponse = const [],
  });

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    NetworkPriority priority = NetworkPriority.userSearch,
    CancelToken? cancelToken,
  }) async {
    executedQueries.add(query);
    return defaultResponse;
  }
}

YouTubeVideo _video({
  required String id,
  required String title,
  required String channel,
  String duration = '3:07',
  String? albumName,
}) {
  return YouTubeVideo(
    id: id,
    title: title,
    channelTitle: channel,
    thumbnailUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
    duration: duration,
    viewCount: '100K',
    rawTitle: title,
    rawChannelTitle: channel,
    albumName: albumName,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Soundtrack & playback source false-rejection regressions', () {
    test(
      '1. Legitimate soundtrack song with incomplete channel metadata and movie title containing "Scene" is accepted',
      () async {
        final repo = _FakeYouTubeRepository(
          defaultResponse: [
            _video(
              id: 'abc123def45',
              title: 'Alpha Beta Gamma (From "Scene")',
              channel: 'Studio Soundtracks',
              duration: '3:07',
            ),
          ],
        );
        final resolver = PlaybackSourceResolver.withRepository(repo);

        final result = await resolver.resolveCandidateDetailed(
          title: 'Alpha Beta Gamma',
          artist: 'Composer One & Singer Two',
          durationStr: '3:07',
          album: 'Scene (Original Motion Picture Soundtrack)',
        );

        expect(result.isResolved, isTrue);
        expect(result.status, PlaybackResolutionStatus.resolved);
        expect(result.candidate?.id, 'abc123def45');
        expect(result.diagnostics, isNotEmpty);
      },
    );

    test(
      '1b. Genuine movie scene clip is still rejected when album does not mention "scene"',
      () {
        final resolver = PlaybackSourceResolver.withRepository(
          _FakeYouTubeRepository(),
        );
        final score = resolver.evaluateCandidateInternal(
          candidate: _video(
            id: 'clip1234567',
            title: 'All The Stars Scene',
            channel: 'Random Movie Clips',
            duration: '3:00',
          ),
          cleanTitle: 'All The Stars',
          cleanArtist: 'Kendrick Lamar',
          targetDurationSec: 230,
        );
        expect(score.score, lessThan(30));

        final classResult = MusicResultClassifier.classify(
          _video(
            id: 'clip1234567',
            title: 'All The Stars Scene',
            channel: 'Random Movie Clips',
            duration: '3:00',
          ),
          query: 'All The Stars Kendrick Lamar',
          enableLogging: false,
        );
        expect(classResult.isMusic, isFalse);
      },
    );

    test(
      '1c. MusicResultClassifier accepts soundtrack upload mentioning "From \\"Scene\\""',
      () {
        final classResult = MusicResultClassifier.classify(
          _video(
            id: 'ost12345678',
            title: 'Alpha Beta Gamma - Official Audio (From "Scene")',
            channel: 'Sony Music South',
            duration: '3:07',
            albumName: 'Scene (Original Motion Picture Soundtrack)',
          ),
          query: 'Alpha Beta Gamma Composer One',
          enableLogging: false,
        );
        expect(classResult.isMusic, isTrue);
      },
    );

    test('2. Official Topic upload is accepted', () async {
      final repo = _FakeYouTubeRepository(
        defaultResponse: [
          _video(
            id: 'topic123456',
            title: 'Midnight Drift',
            channel: 'Artist One - Topic',
            duration: '3:20',
          ),
        ],
      );
      final resolver = PlaybackSourceResolver.withRepository(repo);

      final result = await resolver.resolveCandidateDetailed(
        title: 'Midnight Drift',
        artist: 'Artist One',
        durationStr: '3:20',
      );
      expect(result.isResolved, isTrue);
      expect(result.candidate?.id, 'topic123456');
    });

    test('3. Official artist upload is accepted', () async {
      final repo = _FakeYouTubeRepository(
        defaultResponse: [
          _video(
            id: 'vevo1234567',
            title: 'Silver Echoes (Official Audio)',
            channel: 'ArtistOneVEVO',
            duration: '3:45',
          ),
        ],
      );
      final resolver = PlaybackSourceResolver.withRepository(repo);

      final result = await resolver.resolveCandidateDetailed(
        title: 'Silver Echoes',
        artist: 'Artist One',
        durationStr: '3:45',
      );
      expect(result.isResolved, isTrue);
      expect(result.candidate?.id, 'vevo1234567');
    });

    test('4. Regional soundtrack-label upload is accepted', () async {
      final repo = _FakeYouTubeRepository(
        defaultResponse: [
          _video(
            id: 'label123456',
            title: 'Kaatru Veesum | Movie Name | Official Audio',
            channel: 'Sony Music South',
            duration: '4:05',
          ),
        ],
      );
      final resolver = PlaybackSourceResolver.withRepository(repo);

      final result = await resolver.resolveCandidateDetailed(
        title: 'Kaatru Veesum',
        artist: 'Composer One',
        durationStr: '4:05',
        album: 'Movie Name',
      );
      expect(result.isResolved, isTrue);
      expect(result.candidate?.id, 'label123456');
    });

    test('5. Featured artist name variations are accepted', () async {
      final repo = _FakeYouTubeRepository(
        defaultResponse: [
          _video(
            id: 'feat1234567',
            title: 'Night Pulse (feat. Guest Two) - Official Audio',
            channel: 'Composer One',
            duration: '2:58',
          ),
        ],
      );
      final resolver = PlaybackSourceResolver.withRepository(repo);

      final result = await resolver.resolveCandidateDetailed(
        title: 'Night Pulse',
        artist: 'Composer One & Guest Two',
        durationStr: '2:58',
      );
      expect(result.isResolved, isTrue);
      expect(result.candidate?.id, 'feat1234567');
    });

    test('6. Romanized song title spelling variation matches', () async {
      final repo = _FakeYouTubeRepository(
        defaultResponse: [
          _video(
            id: 'rom12345678',
            title: 'Paathi Nee Paathi Naa | Official Audio',
            channel: 'Think Music India',
            duration: '3:50',
          ),
        ],
      );
      final resolver = PlaybackSourceResolver.withRepository(repo);

      final result = await resolver.resolveCandidateDetailed(
        title: 'Paathi Nee Paathi Naan',
        artist: 'Composer One',
        durationStr: '3:50',
      );
      expect(result.isResolved, isTrue);
      expect(result.candidate?.id, 'rom12345678');
    });

    test('7. Original-script Unicode title matches', () async {
      final repo = _FakeYouTubeRepository(
        defaultResponse: [
          _video(
            id: 'uni12345678',
            title: 'கண்ணம்மா - Official Audio',
            channel: 'Think Music India',
            duration: '4:12',
          ),
        ],
      );
      final resolver = PlaybackSourceResolver.withRepository(repo);

      final result = await resolver.resolveCandidateDetailed(
        title: 'கண்ணம்மா',
        artist: 'Composer One',
        durationStr: '4:12',
      );
      expect(result.isResolved, isTrue);
      expect(result.candidate?.id, 'uni12345678');
    });

    test('8. Minor duration mismatch within tolerance is accepted', () async {
      final repo = _FakeYouTubeRepository(
        defaultResponse: [
          _video(
            id: 'dur12345678',
            title: 'Ocean Breeze (Official Audio)',
            channel: 'Artist One - Topic',
            duration: '3:14',
          ),
        ],
      );
      final resolver = PlaybackSourceResolver.withRepository(repo);

      final result = await resolver.resolveCandidateDetailed(
        title: 'Ocean Breeze',
        artist: 'Artist One',
        durationStr: '3:07',
      );
      expect(result.isResolved, isTrue);
      expect(result.candidate?.id, 'dur12345678');
    });

    test(
      '9. Legitimate alternative candidate is selected when first candidate is excluded/failed',
      () async {
        final repo = _FakeYouTubeRepository(
          defaultResponse: [
            _video(
              id: 'bad12345678',
              title: 'Dawn Horizon (Official Audio)',
              channel: 'Artist One - Topic',
              duration: '3:30',
            ),
            _video(
              id: 'good1234567',
              title: 'Dawn Horizon - Lyric Video',
              channel: 'Sony Music South',
              duration: '3:31',
            ),
          ],
        );
        final resolver = PlaybackSourceResolver.withRepository(repo);
        resolver.markVideoFailed('bad12345678');

        final result = await resolver.resolveCandidateDetailed(
          title: 'Dawn Horizon',
          artist: 'Artist One',
          durationStr: '3:30',
        );
        expect(result.isResolved, isTrue);
        expect(result.candidate?.id, 'good1234567');
      },
    );

    test('10. Unrelated song is never selected as fallback', () async {
      final repo = _FakeYouTubeRepository(
        defaultResponse: [
          _video(
            id: 'unrel123456',
            title: 'Completely Different Track',
            channel: 'Sony Music South',
            duration: '3:30',
          ),
        ],
      );
      final resolver = PlaybackSourceResolver.withRepository(repo);

      final result = await resolver.resolveCandidateDetailed(
        title: 'Requested Song Title',
        artist: 'Artist One',
        durationStr: '3:30',
      );
      expect(result.isResolved, isFalse);
      expect(result.candidate, isNull);
      expect(result.status, PlaybackResolutionStatus.noMatchingRecording);
    });

    test(
      '11. Telugu version does not replace requested Tamil version',
      () async {
        final repo = _FakeYouTubeRepository(
          defaultResponse: [
            _video(
              id: 'tel12345678',
              title: 'Kaveri Theme (Telugu Version)',
              channel: 'Sony Music South',
              duration: '3:40',
            ),
          ],
        );
        final resolver = PlaybackSourceResolver.withRepository(repo);

        final result = await resolver.resolveCandidateDetailed(
          title: 'Kaveri Theme',
          artist: 'Composer One',
          durationStr: '3:40',
          expectedLanguage: 'Tamil',
        );
        expect(result.isResolved, isFalse);
        expect(result.candidate, isNull);
        expect(result.status, PlaybackResolutionStatus.rejectedByValidation);
      },
    );

    test(
      '12. PlaybackResolutionStatus.urlExtractionFailed provides distinct user message',
      () {
        const result = PlaybackResolutionResult(
          status: PlaybackResolutionStatus.urlExtractionFailed,
          rejectionReason: 'HTTP 403 from audio stream extractor',
        );
        expect(result.isResolved, isFalse);
        expect(
          result.userMessage,
          'Unable to extract a playable audio stream for this recording.',
        );
      },
    );

    test(
      '13. Expired prepared YouTube playback URL is invalidated and returns null',
      () async {
        final pastExpiry = DateTime.now().subtract(const Duration(minutes: 5));
        final expiryEpoch = pastExpiry.millisecondsSinceEpoch ~/ 1000;
        final expiredUrl =
            'https://rr1---sn.googlevideo.com/videoplayback?expire=$expiryEpoch&mime=audio/mp4';

        final preloader = NextTrackPreloader(
          resolveYouTubeStream: (
            id, {
            bool forceRefresh = false,
            String? title,
            String? artist,
          }) async =>
              ResolvedYouTubeStream(
            url: expiredUrl,
            userAgent: kYouTubeVisionOsUserAgent,
            clientName: 'VISIONOS',
          ),
          isYouTubeUrlValid: (url) => !url.contains('expire=$expiryEpoch'),
        );

        const track = Track(
          id: 'youtube_exp12345678',
          title: 'Expired Stream Song',
          artist: 'Artist One',
          duration: '3:15',
          filePath: 'https://www.youtube.com/watch?v=exp12345678',
          sourceProvider: 'youtube',
          imageUrl: '',
        );

        await preloader.syncWindow(
          queue: [
            track.copyWith(id: 'youtube_cur12345678'),
            track,
          ],
          currentIndex: 0,
          loopMode: LoopMode.off,
        );

        final prepared = await preloader.getPreparedEntry(track);
        expect(prepared, isNull);
        unawaited(preloader.dispose());
      },
    );

    test(
      '14. Preloader failure does not permanently prevent normal PlaybackSourceResolver resolution',
      () async {
        final repo = _FakeYouTubeRepository(
          defaultResponse: [
            _video(
              id: 'rec12345678',
              title: 'Recoverable Track (Official Audio)',
              channel: 'Artist One - Topic',
              duration: '3:15',
            ),
          ],
        );
        final resolver = PlaybackSourceResolver.withRepository(repo);
        final preloader = NextTrackPreloader(
          config: const PreloadConfig(maxRetries: 0),
          sourceResolver: resolver,
          resolveYouTubeStream: (
            id, {
            bool forceRefresh = false,
            String? title,
            String? artist,
          }) async =>
              null,
          invalidateYouTubeCache: (_) {},
        );

        const currentTrack = Track(
          id: 'youtube_cur12345678',
          title: 'Current Song',
          artist: 'Artist One',
          duration: '3:00',
          filePath: 'https://www.youtube.com/watch?v=cur12345678',
          sourceProvider: 'youtube',
          imageUrl: '',
        );
        const upcomingTrack = Track(
          id: 'itunes_999888777',
          title: 'Recoverable Track',
          artist: 'Artist One',
          duration: '3:15',
          filePath: '',
          sourceProvider: 'youtube',
          imageUrl: '',
          metadataProvider: 'itunes',
        );

        await preloader.syncWindow(
          queue: [currentTrack, upcomingTrack],
          currentIndex: 0,
          loopMode: LoopMode.off,
        );

        expect(await preloader.getPreparedEntry(upcomingTrack), isNull);

        // Normal playback resolution still succeeds for the same recording.
        final resolved = await resolver.resolveCandidateDetailed(
          title: upcomingTrack.title,
          artist: upcomingTrack.artist,
          durationStr: upcomingTrack.duration,
        );
        expect(resolved.isResolved, isTrue);
        expect(resolved.candidate?.id, 'rec12345678');

        unawaited(preloader.dispose());
      },
    );
  });
}
