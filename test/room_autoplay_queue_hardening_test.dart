import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/history/domain/listening_event.dart';
import 'package:Miee/features/history/domain/listening_history_repository.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/music_result_classifier.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/models/track.dart';

class _FakeYouTubeRepository extends YouTubeRepository {
  final List<YouTubeVideo> relatedResults;

  _FakeYouTubeRepository({
    this.relatedResults = const [],
  });

  @override
  Future<List<YouTubeVideo>> getRelatedTracks(
    YouTubeVideo seed, {
    int limit = 20,
    NetworkPriority priority = NetworkPriority.backgroundDiscovery,
  }) async {
    return relatedResults.take(limit).toList();
  }

  @override
  Future<List<YouTubeVideo>> getArtistTracks(
    String artistName, {
    int page = 1,
    int limit = 15,
    List<String> preferredLanguages = const [],
    NetworkPriority priority = NetworkPriority.backgroundDiscovery,
  }) async {
    return const [];
  }

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    NetworkPriority priority = NetworkPriority.userSearch,
    CancelToken? cancelToken,
  }) async {
    return const [];
  }
}

class _FakeArtistRepository implements ArtistRepository {
  @override
  Future<List<ArtistModel>> searchArtists(
    String query, {
    String? language,
  }) async =>
      const [];

  @override
  Future<List<ArtistModel>> getRelatedArtists(String artistId) async =>
      const [];

  @override
  Future<List<ArtistModel>> getPopularArtists({String? language}) async =>
      const [];

  @override
  Future<ArtistModel?> getArtistDetails(String artistId) async => null;

  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async => const [];

  @override
  Future<List<ArtistTopTrack>> getArtistTopTracks(String artistId) async =>
      const [];

  @override
  List<String> getSupportedLanguages() => const ['Tamil', 'English'];
}

class _FakeHistoryRepository implements ListeningHistoryRepository {
  @override
  Future<void> clearHistory(String? uid) async {}

  @override
  Future<List<ListeningEvent>> getRecentHistory({
    required String? uid,
    int limit = 30,
  }) async =>
      const [];

  @override
  Future<void> recordListeningEvent({
    required String? uid,
    required MusicItem track,
    required int listenedSec,
    required int durationSec,
  }) async {}
}

void main() {
  const modernFilmSeed = Track(
    id: 'youtube_seedAnirudh',
    title: 'Fear Song (From "Devara Part 1")',
    artist: 'Anirudh Ravichander',
    imageUrl: 'https://example.com/fear.jpg',
    duration: '3:15',
    sourceId: 'seedAnirudh',
  );

  const devotionalSeed = Track(
    id: 'youtube_seedBakthi1',
    title: 'Vinayagar Agaval',
    artist: 'Sirkazhi Govindarajan',
    imageUrl: 'https://example.com/dev.jpg',
    duration: '4:10',
    sourceId: 'seedBakthi1',
  );

  group('MusicResultClassifier autoplay hardening', () {
    test('1. rejects Anirudh Mass Hits emoji mix from Multi Flash', () {
      const video = YouTubeVideo(
        id: 'mix00000001',
        title: 'Anirudh Mass Hits 🎵 | Tamil Songs',
        channelTitle: 'Multi Flash',
        thumbnailUrl: '',
        duration: '4:12',
        viewCount: '150K views',
      );
      expect(MusicResultClassifier.isValidAutoplayTrack(video), isFalse);
      expect(RecommendationService.isLegitimateSong(video), isFalse);
    });

    test('2. rejects 90s Tamil compilation from Tamil cinema', () {
      const video = YouTubeVideo(
        id: 'comp0000002',
        title: '90s-களின் உள்ளம் கவரும் பாடல்கள்',
        channelTitle: 'Tamil cinema',
        thumbnailUrl: '',
        duration: '5:30',
        viewCount: '200K views',
      );
      expect(MusicResultClassifier.isValidAutoplayTrack(video), isFalse);
      expect(RecommendationService.isLegitimateSong(video), isFalse);
    });

    test('3. rejects AI Tales & Tunes channel upload during autoplay', () {
      const video = YouTubeVideo(
        id: 'ai000000003',
        title: 'SAI ABHYANKKAR MUSIC Official Audio',
        channelTitle: 'AI Tales & Tunes',
        thumbnailUrl: '',
        duration: '3:25',
        viewCount: '50K views',
      );
      expect(MusicResultClassifier.isValidAutoplayTrack(video), isFalse);
    });

    test('4. rejects low-trust compilation channels without blocking verified singles', () {
      const spamMix = YouTubeVideo(
        id: 'spam0000004',
        title: 'Evergreen Melody Hits',
        channelTitle: 'Tamil Hits Hub',
        thumbnailUrl: '',
        duration: '4:00',
        viewCount: '90K views',
      );
      expect(MusicResultClassifier.isValidAutoplayTrack(spamMix), isFalse);

      const verifiedSingle = YouTubeVideo(
        id: 'verif000005',
        title: 'Fear Song (From "Devara Part 1") - 2024',
        channelTitle: 'T-Series',
        thumbnailUrl: '',
        duration: '3:15',
        viewCount: '25M views',
        rawViewCount: 25000000,
      );
      expect(MusicResultClassifier.isValidAutoplayTrack(verifiedSingle), isTrue);
    });

    test('5. rejects devotional track for non-devotional seed', () {
      const devotional = YouTubeVideo(
        id: 'dev00000006',
        title: 'onbathu kolum vinayagar',
        channelTitle: 'TAMIL BAKTHI PAADALGAL',
        thumbnailUrl: '',
        duration: '4:20',
        viewCount: '300K views',
      );
      expect(
        MusicResultClassifier.isValidAutoplayTrack(
          devotional,
          seedIsDevotional: false,
        ),
        isFalse,
      );
    });

    test('6. allows legitimate devotional track when seed is devotional', () {
      const devotional = YouTubeVideo(
        id: 'dev00000007',
        title: 'Vinayagar Song Official Audio',
        channelTitle: 'Saregama Tamil',
        thumbnailUrl: '',
        duration: '4:05',
        viewCount: '1.2M views',
        rawViewCount: 1200000,
      );
      expect(
        MusicResultClassifier.isValidAutoplayTrack(
          devotional,
          seedIsDevotional: true,
        ),
        isTrue,
      );
    });

    test('7. explicit search classification is not blocked by devotional autoplay guard', () {
      const devotional = YouTubeVideo(
        id: 'dev00000008',
        title: 'Onbathu Kolum Vinayagar Official Audio',
        channelTitle: 'TAMIL BAKTHI PAADALGAL',
        thumbnailUrl: '',
        duration: '4:20',
        viewCount: '300K views',
      );
      final verdict = MusicResultClassifier.classify(
        devotional,
        query: 'vinayagar bakthi song',
        enableLogging: false,
      );
      expect(verdict.isMusic, isTrue);
      expect(verdict.confidence, isNot(MusicTrackConfidence.rejected));
    });

    test('8-9. rejects missing, empty, zero, negative, and unparseable durations', () {
      const badDurations = ['', '   ', '0:00', '00:00', '-3:15', 'abc', '3:75', '1:2:3:4'];
      for (final dur in badDurations) {
        final v = YouTubeVideo(
          id: 'dur00000009',
          title: 'Oorum Blood Official Audio',
          channelTitle: 'Think Music India',
          thumbnailUrl: '',
          duration: dur,
          viewCount: '5M views',
          rawViewCount: 5000000,
        );
        expect(
          MusicResultClassifier.isValidAutoplayTrack(v),
          isFalse,
          reason: 'Expected duration "$dur" to be rejected in autoplay',
        );
      }
    });

    test('11-12. accepts officialMusic and strong likelyMusic candidates', () {
      const official = YouTubeVideo(
        id: 'off00000011',
        title: 'Fear Song (From "Devara Part 1")',
        channelTitle: 'T-Series',
        thumbnailUrl: '',
        duration: '3:15',
        viewCount: '50M views',
        rawViewCount: 50000000,
      );
      final offVerdict = MusicResultClassifier.classify(
        official,
        forIndividualPlayback: true,
        enableLogging: false,
      );
      expect(offVerdict.confidence, equals(MusicTrackConfidence.officialMusic));
      expect(MusicResultClassifier.isValidAutoplayTrack(official), isTrue);

      const likely = YouTubeVideo(
        id: 'lik00000012',
        title: 'Indie Breeze (Acoustic)',
        channelTitle: 'Fresh Indie Channel',
        thumbnailUrl: '',
        duration: '3:20',
        viewCount: '12K views',
        rawViewCount: 12000,
      );
      final likelyVerdict = MusicResultClassifier.classify(
        likely,
        forIndividualPlayback: true,
        enableLogging: false,
      );
      expect(likelyVerdict.confidence, equals(MusicTrackConfidence.likelyMusic));
      expect(likelyVerdict.musicScore, greaterThanOrEqualTo(50));
      expect(MusicResultClassifier.isValidAutoplayTrack(likely), isTrue);
    });

    test('13-16. preserves genuine single-song regression cases', () {
      const genuineSongs = [
        YouTubeVideo(
          id: 'song0000013',
          title: 'Fear Song (From "Devara Part 1")',
          channelTitle: 'T-Series Telugu',
          thumbnailUrl: '',
          duration: '3:15',
          viewCount: '20M views',
          rawViewCount: 20000000,
        ),
        YouTubeVideo(
          id: 'song0000014',
          title: 'Oorum Blood (Official Audio)',
          channelTitle: 'Think Music India',
          thumbnailUrl: '',
          duration: '3:32',
          viewCount: '8M views',
          rawViewCount: 8000000,
        ),
        YouTubeVideo(
          id: 'song0000015',
          title: 'Hayyoda (Tamil) - Official Lyric Video',
          channelTitle: 'T-Series Tamil',
          thumbnailUrl: '',
          duration: '3:20',
          viewCount: '15M views',
          rawViewCount: 15000000,
        ),
        YouTubeVideo(
          id: 'song0000016',
          title: 'Petta - Ilamai Thirumbudhe Official Lyric Video',
          channelTitle: 'SonyMusicSouthVEVO',
          thumbnailUrl: '',
          duration: '3:39',
          viewCount: '40M views',
          rawViewCount: 40000000,
        ),
      ];

      for (final song in genuineSongs) {
        expect(
          MusicResultClassifier.isValidAutoplayTrack(song),
          isTrue,
          reason: 'Expected genuine song "${song.title}" to pass autoplay gate',
        );
      }
    });
  });

  group('RecommendationService.getUpcomingQueueRecommendations hardening', () {
    test('10. rejects uncertain, devotional, compilation, AI, and missing-duration relatedTracks despite high base score', () async {
      final fakeYt = _FakeYouTubeRepository(
        relatedResults: const [
          // Uncertain candidate (no positive music marker, unknown channel)
          YouTubeVideo(
            id: 'uncert00001',
            title: 'Random Afternoon Walk',
            channelTitle: 'Some Channel',
            thumbnailUrl: '',
            duration: '3:10',
            viewCount: '500 views',
            rawViewCount: 500,
          ),
          // Devotional leak
          YouTubeVideo(
            id: 'devLeak0002',
            title: 'onbathu kolum vinayagar',
            channelTitle: 'TAMIL BAKTHI PAADALGAL',
            thumbnailUrl: '',
            duration: '4:20',
            viewCount: '300K views',
            rawViewCount: 300000,
          ),
          // Compilation leak
          YouTubeVideo(
            id: 'mixLeak0003',
            title: 'Anirudh Mass Hits 🎵',
            channelTitle: 'Multi Flash',
            thumbnailUrl: '',
            duration: '3:50',
            viewCount: '120K views',
            rawViewCount: 120000,
          ),
          // 90s compilation leak
          YouTubeVideo(
            id: 'comp90s0004',
            title: '90s-களின் உள்ளம் கவரும்',
            channelTitle: 'Tamil cinema',
            thumbnailUrl: '',
            duration: '4:00',
            viewCount: '90K views',
            rawViewCount: 90000,
          ),
          // AI channel leak
          YouTubeVideo(
            id: 'aiLeak00005',
            title: 'SAI ABHYANKKAR MUSIC Official Audio',
            channelTitle: 'AI Tales & Tunes',
            thumbnailUrl: '',
            duration: '3:15',
            viewCount: '50K views',
            rawViewCount: 50000,
          ),
          // Missing duration
          YouTubeVideo(
            id: 'noDur000006',
            title: 'Hayyoda (Tamil) - Official Lyric Video',
            channelTitle: 'T-Series Tamil',
            thumbnailUrl: '',
            duration: '',
            viewCount: '15M views',
            rawViewCount: 15000000,
          ),
          // Valid official songs
          YouTubeVideo(
            id: 'validSong01',
            title: 'Oorum Blood (Official Audio)',
            channelTitle: 'Think Music India',
            thumbnailUrl: '',
            duration: '3:32',
            viewCount: '8M views',
            rawViewCount: 8000000,
          ),
          YouTubeVideo(
            id: 'validSong02',
            title: 'Hayyoda (Tamil) - Official Lyric Video',
            channelTitle: 'T-Series Tamil',
            thumbnailUrl: '',
            duration: '3:20',
            viewCount: '15M views',
            rawViewCount: 15000000,
          ),
          // Duplicate of validSong01 (deduplication preservation check)
          YouTubeVideo(
            id: 'validSong03',
            title: 'Oorum Blood (Official Audio)',
            channelTitle: 'Think Music India',
            thumbnailUrl: '',
            duration: '3:32',
            viewCount: '8M views',
            rawViewCount: 8000000,
          ),
        ],
      );

      final service = RecommendationService(
        youtubeRepo: fakeYt,
        artistRepo: _FakeArtistRepository(),
        historyRepo: _FakeHistoryRepository(),
      );

      final recs = await service.getUpcomingQueueRecommendations(
        currentTrack: modernFilmSeed,
        currentQueue: const [modernFilmSeed],
        limit: 10,
      );

      final ids = recs.map((r) => r.id.replaceFirst('youtube_', '')).toSet();
      expect(ids, equals({'validSong01', 'validSong02'}));
    });

    test('allows devotional recommendations when seed track is devotional', () async {
      final fakeYt = _FakeYouTubeRepository(
        relatedResults: const [
          YouTubeVideo(
            id: 'devValid001',
            title: 'Vinayagar Song Official Audio',
            channelTitle: 'Saregama Tamil',
            thumbnailUrl: '',
            duration: '4:05',
            viewCount: '1.2M views',
            rawViewCount: 1200000,
          ),
        ],
      );

      final service = RecommendationService(
        youtubeRepo: fakeYt,
        artistRepo: _FakeArtistRepository(),
        historyRepo: _FakeHistoryRepository(),
      );

      final recs = await service.getUpcomingQueueRecommendations(
        currentTrack: devotionalSeed,
        currentQueue: const [devotionalSeed],
        limit: 5,
      );

      expect(recs.length, equals(1));
      expect(recs.first.id, contains('devValid001'));
    });

    test('returns empty list rather than junk when all candidates fail quality gate', () async {
      final fakeYt = _FakeYouTubeRepository(
        relatedResults: const [
          YouTubeVideo(
            id: 'bad00000001',
            title: 'Anirudh Mass Hits 🎵',
            channelTitle: 'Multi Flash',
            thumbnailUrl: '',
            duration: '4:00',
            viewCount: '100K views',
          ),
          YouTubeVideo(
            id: 'bad00000002',
            title: 'onbathu kolum vinayagar',
            channelTitle: 'TAMIL BAKTHI PAADALGAL',
            thumbnailUrl: '',
            duration: '4:20',
            viewCount: '200K views',
          ),
        ],
      );

      final service = RecommendationService(
        youtubeRepo: fakeYt,
        artistRepo: _FakeArtistRepository(),
        historyRepo: _FakeHistoryRepository(),
      );

      final recs = await service.getUpcomingQueueRecommendations(
        currentTrack: modernFilmSeed,
        currentQueue: const [modernFilmSeed],
        limit: 5,
      );

      expect(recs, isEmpty);
    });
  });
}
