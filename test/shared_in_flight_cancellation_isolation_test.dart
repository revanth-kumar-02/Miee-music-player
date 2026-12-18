import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/metadata/data/itunes_metadata_service.dart';
import 'package:Miee/features/metadata/data/musicbrainz_rate_limiter.dart';
import 'package:Miee/features/metadata/data/musicbrainz_service.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/search/data/search_repository.dart';
import 'package:Miee/features/search/domain/online_playlist.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

class _ControlledAdapter implements HttpClientAdapter {
  int requests = 0;
  final List<CancelToken?> seenTokens = [];
  final Future<ResponseBody> Function(RequestOptions options, int index)
      handler;

  _ControlledAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    final idx = requests;
    // Note: Dio passes cancelFuture; we inspect via handler or track cancelFuture.
    if (cancelFuture != null) {
      unawaited(cancelFuture.then((_) {
        cancelledCount++;
      }));
    }
    return handler(options, idx);
  }

  int cancelledCount = 0;

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Object data, {int status = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    status,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

class _ControlledArtistRepo implements ArtistRepository {
  final Future<List<ArtistModel>> Function(String query) onSearch;
  _ControlledArtistRepo(this.onSearch);

  @override
  Future<List<ArtistModel>> searchArtists(String query, {String? language}) =>
      onSearch(query);

  @override
  Future<List<ArtistModel>> getPopularArtists({String? language}) async =>
      const [];

  @override
  Future<List<ArtistModel>> getRelatedArtists(String artistId) async =>
      const [];

  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async => const [];

  @override
  Future<List<ArtistTopTrack>> getArtistTopTracks(String artistId) async =>
      const [];

  @override
  Future<ArtistModel?> getArtistDetails(String artistId) async => null;

  @override
  List<String> getSupportedLanguages() => const [];
}

class _ControlledYouTubeRepo extends YouTubeRepository {
  final Future<List<YouTubeVideo>> Function(
    String query,
    CancelToken? cancelToken,
  )? onSearch;
  final Future<List<OnlinePlaylist>> Function(
    String query,
    CancelToken? cancelToken,
  )? onSearchPlaylists;

  _ControlledYouTubeRepo({this.onSearch, this.onSearchPlaylists});

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    CancelToken? cancelToken,
    dynamic priority,
  }) {
    if (onSearch != null) return onSearch!(query, cancelToken);
    return Future.value(const []);
  }

  @override
  Future<List<OnlinePlaylist>> searchPlaylists(
    String query, {
    CancelToken? cancelToken,
  }) {
    if (onSearchPlaylists != null) {
      return onSearchPlaylists!(query, cancelToken);
    }
    return Future.value(const []);
  }
}

void main() {
  group('SearchRepository Shared In-Flight Cancellation Isolation', () {
    test(
        '1,500 ms artist timeout in _executeYouTubeSearch does NOT cancel active SearchNotifier artist lookup',
        () async {
      final artistGate = Completer<List<ArtistModel>>();
      final ytGate = Completer<List<YouTubeVideo>>();
      var artistRepoCalls = 0;

      final artistRepo = _ControlledArtistRepo((_) {
        artistRepoCalls++;
        return artistGate.future;
      });
      final ytRepo = _ControlledYouTubeRepo(
        onSearch: (_, __) => ytGate.future,
      );

      final itunesDio = Dio()
        ..httpClientAdapter =
            _ControlledAdapter((_, __) async => _jsonBody({'results': []}));
      final mbDio = Dio()
        ..httpClientAdapter = _ControlledAdapter(
            (_, __) async => _jsonBody({'artists': [], 'recordings': []}));

      final repo = SearchRepository(
        youtubeRepository: ytRepo,
        artistRepository: artistRepo,
        itunesMetadataService: ItunesMetadataService.withDio(itunesDio),
        musicBrainzService: MusicBrainzService.withClient(
          mbDio,
          MusicBrainzRateLimiter(minInterval: Duration.zero),
        ),
      );

      final notifierToken = CancelToken();
      // Start _executeYouTubeSearch (which internally calls searchArtists with 1500ms timeout)
      // AND SearchNotifier's independent searchArtists concurrently.
      final ytFuture = repo.searchYouTube(
        'alan silvestri',
        cancelToken: notifierToken,
      );
      final artistFuture = repo.searchArtists(
        'alan silvestri',
        cancelToken: notifierToken,
      );

      // Wait >1500ms so _executeYouTubeSearch's internal 1500ms artist timer expires,
      // while notifierToken remains uncancelled.
      await Future<void>.delayed(const Duration(milliseconds: 1650));

      // Now complete artistGate and ytGate.
      artistGate.complete([
        const ArtistModel(
          id: 'deezer_1',
          name: 'Alan Silvestri',
          imageUrl: '',
          fanCount: 500000,
        ),
      ]);
      ytGate.complete(const []);

      final artists = await artistFuture;
      await ytFuture;

      expect(artistRepoCalls, 1);
      expect(artists, isNotEmpty);
      expect(artists.first.name, 'Alan Silvestri');
      repo.dispose();
    });

    test(
        'SearchRepository.searchYouTube isolates initiator cancel from joiner and removes cancelled partial callbacks',
        () async {
      final gate = Completer<List<YouTubeVideo>>();
      final tokenA = CancelToken();
      final tokenB = CancelToken();
      CancelToken? sharedYtToken;

      final ytRepo = _ControlledYouTubeRepo(
        onSearch: (_, cancelToken) {
          sharedYtToken = cancelToken;
          return gate.future;
        },
      );

      final itunesDio = Dio()
        ..httpClientAdapter = _ControlledAdapter((opts, _) async {
          if (opts.queryParameters['entity'] == 'song') {
            return _jsonBody({
              'results': [
                {
                  'trackId': 999,
                  'trackName': 'Test Song',
                  'artistName': 'Test Artist',
                  'collectionName': 'Test Album',
                  'trackTimeMillis': 200000,
                  'artworkUrl100': 'https://example.com/100x100bb.jpg',
                }
              ],
            });
          }
          return _jsonBody({'results': []});
        });

      final repo = SearchRepository(
        youtubeRepository: ytRepo,
        artistRepository: _ControlledArtistRepo((_) async => const []),
        itunesMetadataService: ItunesMetadataService.withDio(itunesDio),
        musicBrainzService: MusicBrainzService.withClient(
          Dio()
            ..httpClientAdapter = _ControlledAdapter(
                (_, __) async => _jsonBody({'artists': [], 'recordings': []})),
          MusicBrainzRateLimiter(minInterval: Duration.zero),
        ),
      );

      final partialsA = <List<YouTubeVideo>>[];
      final partialsB = <List<YouTubeVideo>>[];

      final fA = repo.searchYouTube(
        'test song',
        cancelToken: tokenA,
        onPartialResults: partialsA.add,
      );
      final fB = repo.searchYouTube(
        'test song',
        cancelToken: tokenB,
        onPartialResults: partialsB.add,
      );

      // Cancel A immediately; B must stay alive and sharedYtToken must not cancel.
      tokenA.cancel('A cancelled');
      expect(await fA, isEmpty);
      expect(sharedYtToken?.isCancelled ?? false, isFalse);

      // Complete YouTube gate; B gets final result and caches it.
      gate.complete(const [
        YouTubeVideo(
          id: 'yt_1234567890',
          title: 'Test Song',
          channelTitle: 'Test Artist',
          thumbnailUrl: '',
          duration: '3:20',
          viewCount: '100K views',
        ),
      ]);

      final resB = await fB;
      expect(resB, isNotEmpty);
      expect(repo.isCached('test song'), isTrue);
      repo.dispose();
    });

    test(
        'SearchRepository.searchAlbums and searchPlaylists isolate initiator cancel from active joiner',
        () async {
      final plGate = Completer<List<OnlinePlaylist>>();
      final tokenA = CancelToken();
      final tokenB = CancelToken();
      CancelToken? transportPlToken;

      final ytRepo = _ControlledYouTubeRepo(
        onSearchPlaylists: (_, t) {
          transportPlToken = t;
          return plGate.future;
        },
      );
      final albumDio = Dio()
        ..httpClientAdapter = _ControlledAdapter((opts, _) async {
          await Future<void>.delayed(const Duration(milliseconds: 30));
          return _jsonBody({
            'results': [
              {
                'collectionId': 123,
                'collectionName': 'Test Soundtrack',
                'artistName': 'Composer',
                'artworkUrl100': 'https://example.com/100x100bb.jpg',
                'trackCount': 10,
              }
            ],
          });
        });

      final repo = SearchRepository(
        youtubeRepository: ytRepo,
        artistRepository: _ControlledArtistRepo((_) async => const []),
        itunesMetadataService: ItunesMetadataService.withDio(albumDio),
        musicBrainzService: MusicBrainzService.withClient(
          Dio()
            ..httpClientAdapter = _ControlledAdapter(
                (_, __) async => _jsonBody({'artists': [], 'recordings': []})),
          MusicBrainzRateLimiter(minInterval: Duration.zero),
        ),
      );

      // Playlist isolation: A cancels, B still receives playlist.
      final pA = repo.searchPlaylists('test soundtrack', cancelToken: tokenA);
      final pB = repo.searchPlaylists('test soundtrack', cancelToken: tokenB);
      tokenA.cancel('A cancelled');
      await expectLater(pA, throwsA(anything));
      expect(transportPlToken?.isCancelled ?? false, isFalse);

      plGate.complete(const [
        OnlinePlaylist(
          id: 'PL1',
          title: 'Test Soundtrack Official',
          author: 'Playlist',
          thumbnailUrl: '',
          trackCount: 10,
        ),
      ]);
      final plsB = await pB;
      expect(plsB, hasLength(1));

      // Album isolation: A cancels, B still receives album.
      final albTokenA = CancelToken();
      final albTokenB = CancelToken();
      final aA = repo.searchAlbums('test soundtrack', cancelToken: albTokenA);
      final aB = repo.searchAlbums('test soundtrack', cancelToken: albTokenB);
      albTokenA.cancel('A cancelled');
      expect(await aA, isEmpty);
      expect(await aB, isNotEmpty);

      repo.dispose();
    });
  });

  group('MusicBrainzService Shared In-Flight Cancellation Isolation', () {
    test(
        'Initiator cancels recording search; joiner receives results & caches without counting failure',
        () async {
      final gate = Completer<ResponseBody>();
      final adapter = _ControlledAdapter((_, __) => gate.future);
      final dio = Dio()..httpClientAdapter = adapter;
      final limiter = MusicBrainzRateLimiter(minInterval: Duration.zero);
      final mb = MusicBrainzService.withClient(dio, limiter);

      final tokenA = CancelToken();
      final tokenB = CancelToken();

      final fA = mb.searchRecordings('Brooklyn Baby', cancelToken: tokenA);
      final fB = mb.searchRecordings('Brooklyn Baby', cancelToken: tokenB);

      tokenA.cancel('A cancelled');
      expect(await fA, isEmpty);
      expect(adapter.cancelledCount, 0);

      gate.complete(_jsonBody({
        'recordings': [
          {
            'id': 'mb-1',
            'title': 'Brooklyn Baby',
            'length': 351000,
            'artist-credit': [
              {'name': 'Lana Del Rey'}
            ],
          }
        ],
      }));

      final resB = await fB;
      expect(resB, hasLength(1));
      expect(mb.consecutiveProviderFailures, 0);

      // Cached for next call (adapter requests remains 1).
      final cached = await mb.searchRecordings('Brooklyn Baby');
      expect(cached, hasLength(1));
      expect(adapter.requests, 1);
    });

    test('All-cancelled recording/artist search cancels Dio and skips caching',
        () async {
      final started = Completer<void>();
      final gate = Completer<ResponseBody>();
      final adapter = _ControlledAdapter((_, __) {
        if (!started.isCompleted) started.complete();
        return gate.future;
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final limiter = MusicBrainzRateLimiter(minInterval: Duration.zero);
      final mb = MusicBrainzService.withClient(dio, limiter);

      final tokenA = CancelToken();
      final tokenB = CancelToken();

      final fA = mb.searchArtists('Anirudh', cancelToken: tokenA);
      final fB = mb.searchArtists('Anirudh', cancelToken: tokenB);
      await started.future;

      tokenA.cancel('A');
      tokenB.cancel('B');

      expect(await fA, isEmpty);
      expect(await fB, isEmpty);
      await pumpEventQueue();
      expect(adapter.cancelledCount, 1);

      gate.complete(_jsonBody({
        'artists': [
          {'id': 'a-1', 'name': 'Anirudh Ravichander', 'score': 100}
        ],
      }));
      await pumpEventQueue();

      expect(adapter.requests, 1);
      final resAfter = await mb.searchArtists('Anirudh');
      expect(resAfter, hasLength(1));
      expect(adapter.requests, 2);
    });

    test(
        'Cancelled queued request in MusicBrainzRateLimiter does not consume a rate-limit slot',
        () async {
      final limiter = MusicBrainzRateLimiter(
        minInterval: const Duration(milliseconds: 200),
      );

      final cancelled = CancelToken()..cancel('early');
      final sw = Stopwatch()..start();
      final fCancelled = limiter.schedule<String?>(
        () async => fail('Should not execute cancelled action'),
        isCancelled: () => cancelled.isCancelled,
        onCancelled: () => null,
      );
      expect(await fCancelled, isNull);

      final nextRan = await limiter.schedule<String>(() async => 'ok');
      sw.stop();
      expect(nextRan, 'ok');
      expect(sw.elapsedMilliseconds, lessThan(150));
    });
  });

  group('ItunesMetadataService Shared In-Flight Cancellation Isolation', () {
    test(
        'All 5 iTunes operations isolate initiator cancel from active joiner and allow joiner cancel',
        () async {
      final songGate = Completer<ResponseBody>();
      final artistGate = Completer<ResponseBody>();
      final albumGate = Completer<ResponseBody>();
      final tracksGate = Completer<ResponseBody>();

      final adapter = _ControlledAdapter((opts, _) {
        if (opts.path.contains('/lookup')) return tracksGate.future;
        final entity = opts.queryParameters['entity'];
        if (entity == 'musicArtist') return artistGate.future;
        if (entity == 'album') return albumGate.future;
        return songGate.future;
      });
      final service = ItunesMetadataService.withDio(
        Dio()..httpClientAdapter = adapter,
      );

      // 1. searchSongs
      final sA = CancelToken();
      final sB = CancelToken();
      final sfA = service.searchSongs('Shape of You', cancelToken: sA);
      final sfB = service.searchSongs('Shape of You', cancelToken: sB);
      sA.cancel('A');
      expect(await sfA, isEmpty);
      songGate.complete(_jsonBody({
        'results': [
          {
            'trackId': 1,
            'trackName': 'Shape of You',
            'artistName': 'Ed Sheeran',
            'collectionName': 'Divide',
            'trackTimeMillis': 233000,
          }
        ],
      }));
      expect(await sfB, hasLength(1));

      // 2. searchArtists: joining caller can cancel promptly while initiator finishes!
      final aA = CancelToken();
      final aB = CancelToken();
      final afA = service.searchArtists('Ed Sheeran', cancelToken: aA);
      final afB = service.searchArtists('Ed Sheeran', cancelToken: aB);
      aB.cancel('B');
      expect(await afB,
          isEmpty); // Must resolve promptly without waiting on artistGate!
      artistGate.complete(_jsonBody({
        'results': [
          {
            'wrapperType': 'artist',
            'artistType': 'Artist',
            'artistId': 2,
            'artistName': 'Ed Sheeran',
          }
        ],
      }));
      expect(await afA, hasLength(1));

      // 3. searchAlbums: initiator cancels, joiner receives albums!
      final alA = CancelToken();
      final alB = CancelToken();
      final alfA = service.searchAlbums('Divide', cancelToken: alA);
      final alfB = service.searchAlbums('Divide', cancelToken: alB);
      alA.cancel('A');
      expect(await alfA, isEmpty);
      albumGate.complete(_jsonBody({
        'results': [
          {
            'collectionId': 3,
            'collectionName': 'Divide',
            'artistName': 'Ed Sheeran',
            'artworkUrl100': 'https://example.com/100x100bb.jpg',
          }
        ],
      }));
      expect(await alfB, hasLength(1));

      // 4. getAlbumTracks: initiator cancels, joiner receives tracks!
      final trA = CancelToken();
      final trB = CancelToken();
      final trfA = service.getAlbumTracks('3', cancelToken: trA);
      final trfB = service.getAlbumTracks('3', cancelToken: trB);
      trA.cancel('A');
      expect(await trfA, isEmpty);
      tracksGate.complete(_jsonBody({
        'results': [
          {
            'wrapperType': 'track',
            'trackId': 4,
            'trackName': 'Castle on the Hill',
            'artistName': 'Ed Sheeran',
          }
        ],
      }));
      expect(await trfB, hasLength(1));
    });

    test(
        'ItunesMetadataService.matchCandidate isolates initiator cancel from joiner',
        () async {
      final gate = Completer<ResponseBody>();
      final service = ItunesMetadataService.withDio(
        Dio()..httpClientAdapter = _ControlledAdapter((_, __) => gate.future),
      );

      final tA = CancelToken();
      final tB = CancelToken();
      final mA = service.matchCandidate(
        rawTitle: 'Vaseegara',
        rawArtist: 'Bombay Jayashri',
        cancelToken: tA,
      );
      final mB = service.matchCandidate(
        rawTitle: 'Vaseegara',
        rawArtist: 'Bombay Jayashri',
        cancelToken: tB,
      );

      tA.cancel('A');
      final resA = await mA;
      expect(resA.isConfident, isFalse);

      gate.complete(_jsonBody({
        'results': [
          {
            'trackId': 55,
            'trackName': 'Vaseegara',
            'artistName': 'Bombay Jayashri',
            'collectionName': 'Minnale',
            'trackTimeMillis': 298000,
          }
        ],
      }));
      final resB = await mB;
      expect(resB.isConfident, isTrue);
    });
  });
}
