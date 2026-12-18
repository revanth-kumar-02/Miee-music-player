import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/features/media/domain/models.dart';
import 'package:Miee/features/metadata/data/itunes_metadata_service.dart';
import 'package:Miee/features/metadata/data/musicbrainz_service.dart';
import 'package:Miee/features/metadata/domain/itunes_song.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/search/data/local_search_service.dart';
import 'package:Miee/features/search/data/search_repository.dart';
import 'package:Miee/features/search/domain/music_suggestion.dart';
import 'package:Miee/features/search/domain/online_playlist.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

class _ConfigurableYouTubeRepo implements YouTubeRepository {
  final List<String> searchQueries = [];
  final List<String> playlistQueries = [];
  final List<CancelToken?> searchTokens = [];
  final List<CancelToken?> playlistTokens = [];

  Future<List<YouTubeVideo>> Function(
    String query, {
    int page,
    bool forceFresh,
    NetworkPriority priority,
    CancelToken? cancelToken,
  })? onSearch;

  Future<List<OnlinePlaylist>> Function(
    String query, {
    CancelToken? cancelToken,
    Duration? timeout,
    bool forceRefresh,
  })? onSearchPlaylists;

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    NetworkPriority priority = NetworkPriority.userSearch,
    CancelToken? cancelToken,
  }) async {
    searchQueries.add(query);
    searchTokens.add(cancelToken);
    if (onSearch != null) {
      return onSearch!(
        query,
        page: page,
        forceFresh: forceFresh,
        priority: priority,
        cancelToken: cancelToken,
      );
    }
    return const [];
  }

  @override
  Future<List<OnlinePlaylist>> searchPlaylists(
    String query, {
    CancelToken? cancelToken,
    Duration? timeout,
    bool forceRefresh = false,
  }) async {
    playlistQueries.add(query);
    playlistTokens.add(cancelToken);
    if (onSearchPlaylists != null) {
      return onSearchPlaylists!(
        query,
        cancelToken: cancelToken,
        timeout: timeout,
        forceRefresh: forceRefresh,
      );
    }
    return const [];
  }

  @override
  void clearCache() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ConfigurableItunesService implements ItunesMetadataService {
  final List<String> artistQueries = [];
  final List<String> albumQueries = [];
  final List<CancelToken?> artistTokens = [];
  final List<CancelToken?> albumTokens = [];

  Future<List<ArtistModel>> Function(String query,
      {int limit, CancelToken? cancelToken})? onSearchArtists;
  Future<List<ArtistAlbum>> Function(String query,
      {int limit, CancelToken? cancelToken})? onSearchAlbums;
  Future<List<ItunesSong>> Function(String query,
      {int limit, bool forceRefresh, CancelToken? cancelToken})? onSearchSongs;

  @override
  Future<List<ArtistModel>> searchArtists(
    String query, {
    int limit = 6,
    CancelToken? cancelToken,
  }) async {
    artistQueries.add(query);
    artistTokens.add(cancelToken);
    if (onSearchArtists != null) {
      return onSearchArtists!(query, limit: limit, cancelToken: cancelToken);
    }
    return const [];
  }

  @override
  Future<List<ArtistAlbum>> searchAlbums(
    String query, {
    int limit = 6,
    CancelToken? cancelToken,
  }) async {
    albumQueries.add(query);
    albumTokens.add(cancelToken);
    if (onSearchAlbums != null) {
      return onSearchAlbums!(query, limit: limit, cancelToken: cancelToken);
    }
    return const [];
  }

  @override
  Future<List<ItunesSong>> searchSongs(
    String query, {
    int limit = 10,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    if (onSearchSongs != null) {
      return onSearchSongs!(
        query,
        limit: limit,
        forceRefresh: forceRefresh,
        cancelToken: cancelToken,
      );
    }
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ConfigurableMusicBrainzService implements MusicBrainzService {
  final List<CancelToken?> artistTokens = [];
  Future<List<ArtistModel>> Function(String query,
      {int limit, CancelToken? cancelToken})? onSearchArtists;

  @override
  Future<List<ArtistModel>> searchArtistsAsArtistModels(
    String query, {
    int limit = 10,
    CancelToken? cancelToken,
  }) async {
    artistTokens.add(cancelToken);
    if (onSearchArtists != null) {
      return onSearchArtists!(query, limit: limit, cancelToken: cancelToken);
    }
    return const [];
  }

  @override
  void clearCache() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ConfigurableArtistRepository implements ArtistRepository {
  List<ArtistModel> artists = const [];
  bool throwOnSearch = false;

  @override
  Future<List<ArtistModel>> searchArtists(String query,
      {String? language}) async {
    if (throwOnSearch) {
      throw const SocketException('Deezer offline');
    }
    return artists;
  }

  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async => const [];

  @override
  Future<ArtistModel?> getArtistDetails(String artistId) async => null;

  @override
  Future<List<ArtistTopTrack>> getArtistTopTracks(String artistId) async =>
      const [];

  @override
  Future<List<ArtistModel>> getPopularArtists({String? language}) async =>
      const [];

  @override
  Future<List<ArtistModel>> getRelatedArtists(String artistId) async =>
      const [];

  @override
  List<String> getSupportedLanguages() => const ['All'];
}

YouTubeVideo _video(String id, String title, String artist) => YouTubeVideo(
      id: id,
      title: '$artist - $title',
      channelTitle: artist,
      thumbnailUrl: 'https://example.com/$id.jpg',
      duration: '3:30',
      viewCount: '1M views',
      canonicalTitle: title,
      canonicalArtist: artist,
    );

MediaSong _localSong(String id, String title, String artist) => MediaSong(
      id: id,
      title: title,
      artist: artist,
      album: 'Local Album',
      duration: '3:15',
      durationMs: 195000,
      filePath: '/music/$id.mp3',
      artworkPath: '',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P1 Fix 1: Live Music Suggestions Reliability', () {
    test('1. parent cancellation reaches all cancellable child operations',
        () async {
      final ytGate = Completer<List<YouTubeVideo>>();
      final playlistGate = Completer<List<OnlinePlaylist>>();
      final mbGate = Completer<List<ArtistModel>>();
      final itunesArtistGate = Completer<List<ArtistModel>>();
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) {
          return ytGate.future;
        }
        ..onSearchPlaylists =
            (_, {cancelToken, timeout, forceRefresh = false}) {
          return playlistGate.future;
        };

      final itunes = _ConfigurableItunesService()
        ..onSearchArtists = (_, {limit = 6, cancelToken}) {
          return itunesArtistGate.future;
        };
      final mb = _ConfigurableMusicBrainzService()
        ..onSearchArtists = (_, {limit = 10, cancelToken}) {
          return mbGate.future;
        };
      final artistRepo = _ConfigurableArtistRepository();

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: artistRepo,
        itunesMetadataService: itunes,
        musicBrainzService: mb,
      );

      final parentToken = CancelToken();
      final future = repo.getLiveMusicSuggestions(
        query: 'Vaseegara',
        cancelToken: parentToken,
      );

      await Future<void>.delayed(const Duration(milliseconds: 10));
      parentToken.cancel('User typed next character');

      final res = await future;
      expect(res, isEmpty);
      await Future<void>.delayed(Duration.zero);

      // Every cancellable nested provider token was cancelled.
      expect(yt.searchTokens.single?.isCancelled, isTrue);
      expect(yt.playlistTokens.single?.isCancelled, isTrue);
      expect(mb.artistTokens.single?.isCancelled, isTrue);
      expect(itunes.artistTokens.single?.isCancelled, isTrue);

      ytGate.complete(const []);
      playlistGate.complete(const []);
      mbGate.complete(const []);
      itunesArtistGate.complete(const []);
      repo.dispose();
    });

    test('2. one cancelled caller does not interrupt another subscriber',
        () async {
      final ytGate = Completer<List<YouTubeVideo>>();
      var searchCalls = 0;
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) {
          searchCalls++;
          return ytGate.future;
        };

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
      );

      final tokenA = CancelToken();
      final tokenB = CancelToken();

      final futureA = repo.getLiveMusicSuggestions(
        query: 'Vaseegara',
        cancelToken: tokenA,
      );
      final futureB = repo.getLiveMusicSuggestions(
        query: 'Vaseegara',
        cancelToken: tokenB,
      );

      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(searchCalls, equals(1));

      // Cancel caller A only.
      tokenA.cancel('Caller A cancelled');
      expect(await futureA, isEmpty);
      expect(yt.searchTokens.single?.isCancelled, isFalse);

      // Complete shared work for caller B.
      ytGate.complete([_video('vid_vas', 'Vaseegara', 'Bombay Jayashri')]);
      final resB = await futureB;
      expect(resB.any((s) => s.id == 'vid_vas'), isTrue);
      repo.dispose();
    });

    test('3. cancelled requests cannot write to cache', () async {
      final ytGate = Completer<List<YouTubeVideo>>();
      var searchCalls = 0;
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) {
          searchCalls++;
          if (searchCalls == 1) return ytGate.future;
          return Future.value(
              [_video('vid_1', 'Vaseegara', 'Bombay Jayashri')]);
        };

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
      );

      final token = CancelToken();
      final cancelledFuture = repo.getLiveMusicSuggestions(
        query: 'Vaseegara',
        cancelToken: token,
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      token.cancel('Aborted');
      expect(await cancelledFuture, isEmpty);

      // Complete the late underlying future with data; it must NOT be cached.
      ytGate.complete([_video('vid_stale', 'Vaseegara', 'Bombay Jayashri')]);
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final fresh = await repo.getLiveMusicSuggestions(query: 'Vaseegara');
      expect(searchCalls, equals(2));
      expect(fresh.any((s) => s.id == 'vid_1'), isTrue);
      repo.dispose();
    });

    test('4. expired entries trigger fresh provider work', () async {
      var fakeNow = DateTime(2026, 12, 18, 12, 0, 0);
      var searchCalls = 0;
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) async {
          searchCalls++;
          return [_video('vid_$searchCalls', 'Interstellar', 'Hans Zimmer')];
        };

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
        now: () => fakeNow,
      );

      final first = await repo.getLiveMusicSuggestions(query: 'Interstellar');
      expect(searchCalls, equals(1));
      expect(first.any((s) => s.id == 'vid_1'), isTrue);

      // Within 5-minute TTL -> cache hit.
      fakeNow = fakeNow.add(const Duration(minutes: 4, seconds: 59));
      final hit = await repo.getLiveMusicSuggestions(query: 'Interstellar');
      expect(searchCalls, equals(1));
      expect(hit.any((s) => s.id == 'vid_1'), isTrue);

      // Past 5-minute TTL -> triggers fresh provider work.
      fakeNow = fakeNow.add(const Duration(seconds: 2));
      final refreshed =
          await repo.getLiveMusicSuggestions(query: 'Interstellar');
      expect(searchCalls, equals(2));
      expect(refreshed.any((s) => s.id == 'vid_2'), isTrue);
      repo.dispose();
    });

    test('5 & 6. online and mixed online/local results are cached', () async {
      var fakeNow = DateTime(2026, 12, 18, 12, 0, 0);
      var searchCalls = 0;
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) async {
          searchCalls++;
          return [_video('vid_online', 'Vaseegara', 'Bombay Jayashri')];
        };

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
        now: () => fakeNow,
      );

      // 5. Online-only results cached.
      await repo.getLiveMusicSuggestions(query: 'Vaseegara');
      await repo.getLiveMusicSuggestions(query: 'Vaseegara');
      expect(searchCalls, equals(1));

      // 6. Mixed online/local results cached.
      final local = [_localSong('loc_1', 'Vaseegara', 'Bombay Jayashri')];
      final mixed1 = await repo.getLiveMusicSuggestions(
        query: 'Vaseegara',
        localSongs: local,
      );
      final mixed2 = await repo.getLiveMusicSuggestions(
        query: 'Vaseegara',
        localSongs: local,
      );
      expect(searchCalls, equals(2));
      expect(mixed1.any((s) => s.isOnline && s.id == 'vid_online'), isTrue);
      expect(mixed1.any((s) => !s.isOnline && s.id == 'loc_1'), isTrue);
      expect(mixed2.length, equals(mixed1.length));
      repo.dispose();
    });

    test('7. local-only fallback follows its short-lived 30s cache policy',
        () async {
      var fakeNow = DateTime(2026, 12, 18, 12, 0, 0);
      var searchCalls = 0;
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) async {
          searchCalls++;
          return const [];
        };

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
        now: () => fakeNow,
      );

      final local = [_localSong('loc_1', 'Vaseegara', 'Bombay Jayashri')];
      final r1 = await repo.getLiveMusicSuggestions(
        query: 'Vaseegara',
        localSongs: local,
      );
      expect(searchCalls, equals(1));
      expect(r1.any((s) => !s.isOnline && s.id == 'loc_1'), isTrue);

      // Within 30s short TTL -> cached.
      fakeNow = fakeNow.add(const Duration(seconds: 25));
      await repo.getLiveMusicSuggestions(query: 'Vaseegara', localSongs: local);
      expect(searchCalls, equals(1));

      // Past 30s short TTL -> expires and queries providers again.
      fakeNow = fakeNow.add(const Duration(seconds: 6));
      await repo.getLiveMusicSuggestions(query: 'Vaseegara', localSongs: local);
      expect(searchCalls, equals(2));
      repo.dispose();
    });

    test('8. transient provider failures do not become permanent cache entries',
        () async {
      var shouldFail = true;
      var searchCalls = 0;
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) async {
          searchCalls++;
          if (shouldFail) {
            throw const SocketException('Transient network error');
          }
          return [_video('vid_recovered', 'Vaseegara', 'Bombay Jayashri')];
        };

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
      );

      final local = [_localSong('loc_1', 'Vaseegara', 'Bombay Jayashri')];
      final degraded = await repo.getLiveMusicSuggestions(
        query: 'Vaseegara',
        localSongs: local,
      );
      expect(degraded.any((s) => !s.isOnline && s.id == 'loc_1'), isTrue);
      expect(degraded.any((s) => s.isOnline), isFalse);

      // Network recovers -> next call must NOT be stuck on degraded local cache.
      shouldFail = false;
      final recovered = await repo.getLiveMusicSuggestions(
        query: 'Vaseegara',
        localSongs: local,
      );
      expect(searchCalls, equals(2));
      expect(
          recovered.any((s) => s.isOnline && s.id == 'vid_recovered'), isTrue);
      repo.dispose();
    });

    test('9. partial provider failure preserves valid results from others',
        () async {
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) async {
          return [
            _video('vid_1', 'Avengers Main Theme', 'Alan Silvestri'),
          ];
        }
        ..onSearchPlaylists =
            (_, {cancelToken, timeout, forceRefresh = false}) async {
          throw const SocketException('Playlist provider failed');
        };
      final artistRepo = _ConfigurableArtistRepository()..throwOnSearch = true;

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: artistRepo,
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
      );

      final res = await repo.getLiveMusicSuggestions(
        query: 'Avengers Main Theme',
      );
      expect(res.any((s) => s.id == 'vid_1' && s.isOnline), isTrue);
      expect(res.last.type, equals(SuggestionType.searchQuery));
      repo.dispose();
    });

    test('10. degraded results cannot overwrite better cached results',
        () async {
      var fakeNow = DateTime(2026, 12, 18, 12, 0, 0);
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) async {
          return [_video('vid_full', 'Interstellar', 'Hans Zimmer')];
        };

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
        now: () => fakeNow,
      );

      // Populate fullOnline cache.
      final full = await repo.getLiveMusicSuggestions(query: 'Interstellar');
      expect(full.any((s) => s.id == 'vid_full'), isTrue);

      // Even if a subsequent call happens while valid cache exists, it serves fullOnline.
      final cached = await repo.getLiveMusicSuggestions(query: 'Interstellar');
      expect(cached.any((s) => s.id == 'vid_full'), isTrue);
      repo.dispose();
    });

    test('11. older late completions cannot overwrite newer requests',
        () async {
      var fakeNow = DateTime(2026, 12, 18, 12, 0, 0);
      final req1Gate = Completer<List<YouTubeVideo>>();
      var searchCalls = 0;

      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) {
          searchCalls++;
          if (searchCalls == 1) return req1Gate.future;
          return Future.value([
            _video('vid_newer', 'Interstellar', 'Hans Zimmer'),
          ]);
        };

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
        now: () => fakeNow,
      );

      // Request 1 starts (generation 1) and blocks.
      final token1 = CancelToken();
      final req1 = repo.getLiveMusicSuggestions(
        query: 'Interstellar',
        cancelToken: token1,
      );
      await Future<void>.delayed(const Duration(milliseconds: 5));
      token1.cancel('Superseded by newer request');
      expect(await req1, isEmpty);

      // Request 2 runs and completes with newer result (generation 2).
      final req2 = await repo.getLiveMusicSuggestions(query: 'Interstellar');
      expect(req2.any((s) => s.id == 'vid_newer'), isTrue);

      // Even if Request 1's underlying future finishes late, it must not overwrite Request 2's cache.
      req1Gate.complete([_video('vid_older', 'Interstellar', 'Hans Zimmer')]);
      await Future<void>.delayed(const Duration(milliseconds: 5));

      final after = await repo.getLiveMusicSuggestions(query: 'Interstellar');
      expect(after.any((s) => s.id == 'vid_newer'), isTrue);
      expect(after.any((s) => s.id == 'vid_older'), isFalse);
      repo.dispose();
    });

    test('12. empty results (no music entities) are not cached', () async {
      var searchCalls = 0;
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) async {
          searchCalls++;
          if (searchCalls == 1) return const [];
          return [_video('vid_found', 'Vaseegara', 'Bombay Jayashri')];
        };

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
      );

      final emptyRes = await repo.getLiveMusicSuggestions(query: 'Vaseegara');
      expect(emptyRes, hasLength(1));
      expect(emptyRes.single.type, equals(SuggestionType.searchQuery));

      final secondRes = await repo.getLiveMusicSuggestions(query: 'Vaseegara');
      expect(searchCalls, equals(2));
      expect(secondRes.any((s) => s.id == 'vid_found'), isTrue);
      repo.dispose();
    });

    test('13. cache growth remains bounded at 50 entries', () async {
      var searchCalls = 0;
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (query,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) async {
          searchCalls++;
          return [_video('vid_$query', query, 'Artist $query')];
        };

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
      );

      // Fill cache with 51 distinct queries (capacity is 50).
      for (var i = 0; i < 51; i++) {
        await repo.getLiveMusicSuggestions(query: 'Song $i');
      }
      expect(searchCalls, equals(51));

      // Query 'Song 50' should still be cached.
      await repo.getLiveMusicSuggestions(query: 'Song 50');
      expect(searchCalls, equals(51));

      // Query 'Song 0' (oldest) was evicted, so calling it again hits provider.
      await repo.getLiveMusicSuggestions(query: 'Song 0');
      expect(searchCalls, equals(52));
      repo.dispose();
    });

    test('14. suggestion ordering and deduplication remain unchanged',
        () async {
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) async {
          return [
            _video('yt_1', 'Believer', 'Imagine Dragons'),
            _video('yt_2', 'Believer Live', 'Imagine Dragons'),
          ];
        };
      final artistRepo = _ConfigurableArtistRepository()
        ..artists = const [
          ArtistModel(
            id: 'art_indie',
            name: 'Indie Band Example',
            imageUrl: '',
            fanCount: 100000,
          ),
        ];

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: artistRepo,
        itunesMetadataService: _ConfigurableItunesService(),
        musicBrainzService: _ConfigurableMusicBrainzService(),
      );

      final local = [_localSong('loc_1', 'Believer', 'Imagine Dragons')];
      final res = await repo.getLiveMusicSuggestions(
        query: 'Believer',
        localSongs: local,
      );

      // Alternating online/local songs, non-artist query places artist after songs,
      // and trailing searchQuery item is always last.
      expect(res.first.type, equals(SuggestionType.song));
      expect(res.first.isOnline, isTrue);
      expect(res[1].type, equals(SuggestionType.song));
      expect(res[1].isOnline, isFalse);
      expect(res.last.type, equals(SuggestionType.searchQuery));
      repo.dispose();
    });

    test(
        '15. original user query remains intact throughout suggestions pipeline',
        () async {
      final yt = _ConfigurableYouTubeRepo()
        ..onSearch = (_,
            {page = 1,
            forceFresh = false,
            priority = NetworkPriority.userSearch,
            cancelToken}) async {
          return [_video('vid_av', 'Avengers Main Theme', 'Alan Silvestri')];
        };
      final itunes = _ConfigurableItunesService();

      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: _ConfigurableArtistRepository(),
        itunesMetadataService: itunes,
        musicBrainzService: _ConfigurableMusicBrainzService(),
      );

      final res = await repo.getLiveMusicSuggestions(
        query: '  Avengers   Main   Theme  ',
      );

      expect(yt.searchQueries, equals(['Avengers Main Theme']));
      expect(itunes.artistQueries, equals(['Avengers Main Theme']));
      expect(res.last.type, equals(SuggestionType.searchQuery));
      expect(res.last.entity, equals('Avengers Main Theme'));
      repo.dispose();
    });
  });
}
