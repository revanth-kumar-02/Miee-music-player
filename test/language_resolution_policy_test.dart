import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:dio/dio.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/music_language_service.dart';
import 'package:Miee/features/search/data/search_repository.dart';
import 'package:Miee/features/search/domain/search_deduplicator.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/recording_version_info.dart';
import 'package:Miee/features/youtube/domain/song_language_classifier.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/track.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubYouTubeRepo extends YouTubeRepository {
  final List<YouTubeVideo> related;

  _StubYouTubeRepo({
    this.related = const [],
  });

  @override
  Future<List<YouTubeVideo>> getRelatedTracks(
    YouTubeVideo seed, {
    int limit = 15,
  }) async =>
      related;

  @override
  Future<List<YouTubeVideo>> getArtistTracks(
    String artistName, {
    int page = 1,
    int limit = 15,
    List<String> preferredLanguages = const [],
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async =>
      const [];

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    NetworkPriority priority = NetworkPriority.userSearch,
    CancelToken? cancelToken,
  }) async =>
      const [];
}

YouTubeVideo _video({
  required String id,
  required String title,
  required String channel,
  String? album,
  String duration = '3:45',
  RecordingVersionInfo? versionInfo,
}) {
  return YouTubeVideo(
    id: id,
    title: title,
    channelTitle: channel,
    thumbnailUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
    duration: duration,
    viewCount: '1M views',
    rawTitle: title,
    rawChannelTitle: channel,
    albumName: album,
    versionInfo: versionInfo,
  );
}

void main() {
  group('SongLanguageClassifier unified policy', () {
    test('detects conflicting language tags in same title as ambiguous', () {
      final result = SongLanguageClassifier.classifyTextDetailed(
        title: 'Singari [Tamil] (Telugu Version)',
        channelTitle: 'Think Music',
      );
      expect(result.certainty, LanguageCertainty.ambiguous);
      expect(result.language, isNull);
      expect(result.possibleLanguages, containsAll(['Tamil', 'Telugu']));
    });

    test('handles Tamil script, Telugu script, and Romanized Tamil tags', () {
      final tamilScript = SongLanguageClassifier.classifyTextDetailed(
        title: 'சிங்காரி (Official Audio)',
        channelTitle: 'Sony Music South',
      );
      expect(tamilScript.language, 'Tamil');
      expect(tamilScript.certainty, LanguageCertainty.supporting);

      final teluguScript = SongLanguageClassifier.classifyTextDetailed(
        title: 'సింగారి (Official Audio)',
        channelTitle: 'Sony Music South',
      );
      expect(teluguScript.language, 'Telugu');
      expect(teluguScript.certainty, LanguageCertainty.supporting);

      final romanizedTamil = SongLanguageClassifier.classifyTextDetailed(
        title: 'Singari (Tamizh Version)',
        channelTitle: 'Unknown Channel',
      );
      expect(romanizedTamil.language, 'Tamil');
      expect(romanizedTamil.certainty, LanguageCertainty.known);
    });

    test('does not assign unknown language to requested language', () {
      final unknown = SongLanguageClassifier.classifyTextDetailed(
        title: 'Skyline',
        channelTitle: 'Independent Studio',
      );
      expect(unknown.certainty, LanguageCertainty.unknown);
      expect(
        SongLanguageClassifier.evaluateCompatibility(
          requestedLanguage: 'Tamil',
          candidate: unknown,
        ),
        LanguageCompatibility.unknown,
      );
    });

    test('resolveLanguageContext obeys explicit > seed > preferred precedence',
        () {
      const tamilSeed = Track(
        id: 'youtube_seedTamil11',
        title: 'Skyline',
        artist: 'Composer X',
        imageUrl: '',
        duration: '3:30',
        expectedLanguage: 'Tamil',
        languageCertainty: LanguageCertainty.known,
      );
      expect(
        SongLanguageClassifier.resolveLanguageContext(
          explicitLanguage: 'Telugu',
          seedTrack: tamilSeed,
          preferredLanguages: const ['Hindi'],
        ),
        'Telugu',
      );
      expect(
        SongLanguageClassifier.resolveLanguageContext(
          seedTrack: tamilSeed,
          preferredLanguages: const ['Hindi'],
        ),
        'Tamil',
      );
      expect(
        SongLanguageClassifier.resolveLanguageContext(
          preferredLanguages: const ['Hindi'],
        ),
        'Hindi',
      );
    });

    test('language survives YouTubeVideo.toTrack() conversion', () {
      final yt = _video(
        id: 'singariTam1',
        title: 'Singari (From "Dude") [Tamil]',
        channel: 'Think Music India',
        album: 'Dude (Tamil)',
      );
      final track = yt.toTrack();
      expect(track.expectedLanguage, 'Tamil');
      expect(track.languageCertainty, LanguageCertainty.known);

      final resolved = SongLanguageClassifier.classifyItemDetailed(track);
      expect(resolved.language, 'Tamil');
      expect(resolved.certainty, LanguageCertainty.known);
    });

    test('SearchRepository.mergeProgressiveResults preserves versionInfo', () {
      final unknown = _video(
        id: 'sameId12345',
        title: 'Singari',
        channel: 'Composer - Topic',
        versionInfo: const RecordingVersionInfo(
          expectedLanguage: null,
          languageCertainty: LanguageCertainty.unknown,
        ),
      );
      final enriched = _video(
        id: 'sameId12345',
        title: 'Singari',
        channel: 'Composer - Topic',
        album: 'Dude (Tamil)',
        versionInfo: const RecordingVersionInfo(
          expectedLanguage: 'Tamil',
          languageCertainty: LanguageCertainty.known,
        ),
      );
      final merged = SearchRepository.mergeProgressiveResults(
        [unknown],
        [enriched],
      );
      expect(merged.length, 1);
      expect(merged.first.expectedLanguage, 'Tamil');
      expect(merged.first.languageCertainty, LanguageCertainty.known);
    });
  });

  group('Multilingual deduplication & ranking', () {
    test('computeCanonicalKey distinguishes Tamil vs Telugu versions', () {
      final tamil = _video(
        id: 'sinTam12345',
        title: 'Singari [Tamil]',
        channel: 'Sai Abhyankkar - Topic',
      );
      final telugu = _video(
        id: 'sinTel12345',
        title: 'Singari [Telugu]',
        channel: 'Sai Abhyankkar - Topic',
      );
      expect(
        SearchDeduplicator.computeCanonicalKey(tamil),
        isNot(equals(SearchDeduplicator.computeCanonicalKey(telugu))),
      );
    });

    test(
        'MusicLanguageService.scoreTrack prevents popularity from overriding language',
        () {
      const tamilTrack = Track(
        id: 'youtube_t1111111111',
        title: 'Singari',
        artist: 'Sai Abhyankkar',
        imageUrl: '',
        duration: '3:30',
        expectedLanguage: 'Tamil',
        languageCertainty: LanguageCertainty.known,
      );
      const teluguTrack = Track(
        id: 'youtube_te111111111',
        title: 'Singari',
        artist: 'Sai Abhyankkar',
        imageUrl: '',
        duration: '3:30',
        expectedLanguage: 'Telugu',
        languageCertainty: LanguageCertainty.known,
      );
      final tamilScore = MusicLanguageService.scoreTrack(
        tamilTrack,
        const ['Tamil'],
        baseRank: 50.0,
      );
      final teluguScore = MusicLanguageService.scoreTrack(
        teluguTrack,
        const ['Tamil'],
        baseRank: 150.0,
      );
      expect(tamilScore, greaterThan(teluguScore));

      // Telugu context selects Telugu over Tamil
      final tamilInTe = MusicLanguageService.scoreTrack(
        tamilTrack,
        const ['Telugu'],
        baseRank: 150.0,
      );
      final teluguInTe = MusicLanguageService.scoreTrack(
        teluguTrack,
        const ['Telugu'],
        baseRank: 50.0,
      );
      expect(teluguInTe, greaterThan(tamilInTe));
    });

    test(
        'Autoplay hard-rejects Telugu candidate for Tamil seed and keeps Tamil',
        () async {
      final teluguVariant = _video(
        id: 'teluguVar01',
        title: 'Veezha Veera (Official Audio) [Telugu]',
        channel: 'Aditya Music',
      );
      final tamilVariant = _video(
        id: 'tamilVar001',
        title: 'Veezha Veera (Official Audio) [Tamil]',
        channel: 'Think Music India',
      );
      final repo = _StubYouTubeRepo(
        related: [teluguVariant, tamilVariant],
      );
      final service = RecommendationService(youtubeRepo: repo);
      const seed = Track(
        id: 'youtube_seedTam0001',
        title: 'Singari',
        artist: 'Sai Abhyankkar',
        imageUrl: '',
        duration: '3:30',
        expectedLanguage: 'Tamil',
        languageCertainty: LanguageCertainty.known,
      );

      final upcoming = await service.getUpcomingQueueRecommendations(
        currentTrack: seed,
        currentQueue: const [seed],
        limit: 5,
      );

      expect(upcoming.map((t) => t.id), contains('youtube_tamilVar001'));
      expect(upcoming.map((t) => t.id), isNot(contains('youtube_teluguVar01')));
    });
  });
}
