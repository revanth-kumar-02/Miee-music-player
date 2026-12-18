import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/metadata/data/itunes_metadata_service.dart';
import 'package:Miee/features/metadata/data/musicbrainz_service.dart';
import 'package:Miee/features/metadata/domain/itunes_song.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/search/data/search_repository.dart';
import 'package:Miee/features/search/domain/top_result_selector.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

class _DelayedYouTubeRepo extends YouTubeRepository {
  final Duration delay;
  final List<YouTubeVideo> results;

  _DelayedYouTubeRepo({required this.delay, this.results = const []});

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    dynamic cancelToken,
    dynamic priority,
  }) async {
    await Future<void>.delayed(delay);
    return results;
  }
}

class _FastItunes implements ItunesMetadataService {
  final List<ItunesSong> songs;
  _FastItunes(this.songs);

  @override
  Future<List<ItunesSong>> searchSongs(
    String term, {
    int limit = 10,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 20));
    return songs;
  }

  @override
  Future<List<ArtistModel>> searchArtists(String term,
          {int limit = 10, CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<ArtistAlbum>> searchAlbums(String term,
          {int limit = 10, CancelToken? cancelToken}) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FailingItunes implements ItunesMetadataService {
  _FailingItunes(this.statusCode);
  final int statusCode;

  @override
  Future<List<ItunesSong>> searchSongs(String term,
      {int limit = 10,
      bool forceRefresh = false,
      CancelToken? cancelToken}) async {
    throw DioException(
      requestOptions: RequestOptions(path: '/itunes'),
      response: Response<dynamic>(
        requestOptions: RequestOptions(path: '/itunes'),
        statusCode: statusCode,
      ),
      type: DioExceptionType.badResponse,
    );
  }

  @override
  Future<List<ArtistModel>> searchArtists(String term,
          {int limit = 10, CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<ArtistAlbum>> searchAlbums(String term,
          {int limit = 10, CancelToken? cancelToken}) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SlowMb implements MusicBrainzService {
  @override
  Future<List<ArtistModel>> searchArtistsAsArtistModels(String query,
      {int limit = 10, CancelToken? cancelToken}) async {
    await Future<void>.delayed(const Duration(seconds: 5));
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('metadata outages preserve valid YouTube results', () {
    for (final status in [403, 503]) {
      test('iTunes HTTP $status does not suppress YouTube results', () async {
        const video = YouTubeVideo(
          id: 'dQw4w9WgXcQ',
          title: 'Never Gonna Give You Up',
          channelTitle: 'Rick Astley',
          thumbnailUrl: '',
          duration: '3:33',
          viewCount: '1M views',
        );
        final repo = SearchRepository(
          youtubeRepository: _DelayedYouTubeRepo(
            delay: Duration.zero,
            results: const [video],
          ),
          itunesMetadataService: _FailingItunes(status),
          musicBrainzService: _SlowMb(),
          artistRepository: DeezerArtistRepository(),
        );

        final results = await repo.searchYouTube('never gonna give you up');
        expect(results.any((result) => result.id == video.id), isTrue);
      });
    }
  });

  group('In-flight partial replay & non-blocking song delivery', () {
    test(
        'Replays and forwards onPartialResults when second caller joins in-flight searchYouTube',
        () async {
      final repo = SearchRepository(
        youtubeRepository: _DelayedYouTubeRepo(
          delay: const Duration(milliseconds: 300),
        ),
        itunesMetadataService: _FastItunes(const [
          ItunesSong(
            trackId: 6831049104,
            trackName: 'Aathiram',
            artistName: 'Sushin Shyam, The Indian Choral Ensemble & Vaasi',
            collectionName: 'Scene (Original Motion Picture Soundtrack)',
            artworkUrl100: 'https://example.com/scene_100x100bb.jpg',
            trackTimeMillis: 118000,
          ),
        ]),
        musicBrainzService: _SlowMb(),
        artistRepository: DeezerArtistRepository(),
      );

      final firstPartials = <List<YouTubeVideo>>[];
      final secondPartials = <List<YouTubeVideo>>[];

      final f1 = repo.searchYouTube(
        'aathiram',
        onPartialResults: (p) => firstPartials.add(p),
      );

      // Simulate user pressing Enter while debounce search is still in-flight
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final f2 = repo.searchYouTube(
        'aathiram',
        onPartialResults: (p) => secondPartials.add(p),
      );

      final r1 = await f1;
      final r2 = await f2;

      expect(firstPartials, isNotEmpty);
      expect(secondPartials, isNotEmpty);
      expect(secondPartials.first.first.title, 'Aathiram');
      expect(r1.first.title, 'Aathiram');
      expect(r2.first.title, 'Aathiram');
    });
  });

  group('Live 25-Song Search Latency Regression Benchmark', () {
    const benchmarkQueries =
        <({String query, String expectedToken, String category})>[
      (
        query: 'aathiram',
        expectedToken: 'aathiram',
        category: 'Malayalam/Tamil OST (Scene)'
      ),
      (
        query: 'aeroplane',
        expectedToken: 'aeroplane',
        category: 'Malayalam/Tamil OST (Scene)'
      ),
      (
        query: "killin' 'em",
        expectedToken: 'killin',
        category: 'Malayalam/Tamil OST (Scene)'
      ),
      (query: 'munbe vaa', expectedToken: 'munbe', category: 'Tamil'),
      (query: 'vaseegara', expectedToken: 'vaseegara', category: 'Tamil'),
      (query: 'rowdy baby', expectedToken: 'rowdy', category: 'Tamil'),
      (
        query: 'why this kolaveri di',
        expectedToken: 'kolaveri',
        category: 'Tamil'
      ),
      (
        query: 'paathi nee paathi naa',
        expectedToken: 'paathi',
        category: 'Tamil'
      ),
      (query: 'katchi sera', expectedToken: 'katchi', category: 'Tamil'),
      (query: 'aasa kooda', expectedToken: 'aasa', category: 'Tamil'),
      (query: 'hukum', expectedToken: 'hukum', category: 'Tamil'),
      (query: 'arabic kuthu', expectedToken: 'arabic', category: 'Tamil'),
      (query: 'pavizha mazha', expectedToken: 'pavizha', category: 'Malayalam'),
      (query: 'illuminati', expectedToken: 'illuminati', category: 'Malayalam'),
      (
        query: 'jimmiki kammal',
        expectedToken: 'jimmiki',
        category: 'Malayalam'
      ),
      (query: 'naatu naatu', expectedToken: 'naatu', category: 'Telugu'),
      (query: 'butta bomma', expectedToken: 'butta', category: 'Telugu'),
      (query: 'oo antava', expectedToken: 'antava', category: 'Telugu'),
      (query: 'srivalli', expectedToken: 'srivalli', category: 'Telugu'),
      (query: 'tum hi ho', expectedToken: 'tum hi ho', category: 'Hindi'),
      (query: 'kesariya', expectedToken: 'kesariya', category: 'Hindi'),
      (query: 'chaleya', expectedToken: 'chaleya', category: 'Hindi'),
      (query: 'brooklyn baby', expectedToken: 'brooklyn', category: 'English'),
      (
        query: 'blinding lights',
        expectedToken: 'blinding',
        category: 'English'
      ),
      (
        query: 'all the stars',
        expectedToken: 'all the stars',
        category: 'English'
      ),
    ];

    test(
        'Measures first relevant song render time across 25 multilingual songs',
        () async {
      HttpOverrides.global = null;
      final repo = SearchRepository();

      final rows = <String>[];
      var passedCount = 0;

      for (final item in benchmarkQueries) {
        final sw = Stopwatch()..start();
        int? firstRelevantMs;
        String? firstTitle;
        String? firstArtist;
        String? firstProvider;

        final results = await repo.searchYouTube(
          item.query,
          onPartialResults: (partial) {
            if (firstRelevantMs == null && partial.isNotEmpty) {
              firstRelevantMs = sw.elapsedMilliseconds;
              firstTitle = partial.first.displayTitle;
              firstArtist =
                  partial.first.canonicalArtist ?? partial.first.channelTitle;
              firstProvider = partial.first.metadataProvider ?? 'partial';
            }
          },
        );
        sw.stop();
        final totalMs = sw.elapsedMilliseconds;
        if (firstRelevantMs == null && results.isNotEmpty) {
          firstRelevantMs = totalMs;
          firstTitle = results.first.displayTitle;
          firstArtist =
              results.first.canonicalArtist ?? results.first.channelTitle;
          firstProvider = results.first.metadataProvider ?? 'final';
        }

        final topSel = TopResultSelector.select(
          query: item.query,
          filter: 'All',
          artists: const [],
          songs: results,
        );
        final hasExpected = results.any((v) => (v.canonicalTitle ?? v.title)
            .toLowerCase()
            .contains(item.expectedToken));
        if (hasExpected && (firstRelevantMs ?? 999999) < 8000) {
          passedCount++;
        }
        rows.add(
          'BENCH|${item.query}|${item.category}|${firstRelevantMs ?? -1}|$totalMs|${results.length}|${topSel.kind.name}|${firstTitle ?? "NONE"}|${firstArtist ?? ""}|${firstProvider ?? ""}|$hasExpected',
        );
      }

      for (final r in rows) {
        // ignore: avoid_print
        print(r);
      }
      // At least 22/25 must resolve within <8s even under live network variance
      expect(passedCount, greaterThanOrEqualTo(22));
    }, timeout: const Timeout(Duration(minutes: 4)));
  });
}
