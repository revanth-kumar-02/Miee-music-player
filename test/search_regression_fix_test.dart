import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/media/domain/models.dart';
import 'package:Miee/features/metadata/data/itunes_metadata_service.dart';
import 'package:Miee/features/metadata/data/musicbrainz_service.dart';
import 'package:Miee/features/metadata/domain/itunes_song.dart';
import 'package:Miee/features/metadata/domain/musicbrainz_models.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/search/data/local_search_service.dart';
import 'package:Miee/features/search/data/search_repository.dart';
import 'package:Miee/features/search/domain/search_deduplicator.dart';
import 'package:Miee/features/search/domain/search_diagnostics.dart';
import 'package:Miee/features/youtube/domain/music_result_classifier.dart';
import 'package:Miee/features/search/domain/online_playlist.dart';
import 'package:Miee/features/search/domain/query_relevance_evaluator.dart';
import 'package:Miee/features/search/domain/top_result_selector.dart';
import 'package:Miee/features/search/domain/music_suggestion.dart';
import 'package:Miee/features/search/providers/search_providers.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';

class _FakeItunesService implements ItunesMetadataService {
  final List<ItunesSong> songs;
  final List<ArtistAlbum> albums;
  final Map<String, List<ItunesSong>> albumTracks;
  int getAlbumTracksCalls = 0;

  _FakeItunesService({
    this.songs = const [],
    this.albums = const [],
    this.albumTracks = const {},
  });

  @override
  Future<List<ItunesSong>> searchSongs(
    String query, {
    int limit = 10,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async =>
      songs;

  @override
  Future<List<ArtistAlbum>> searchAlbums(String query,
          {int limit = 6, CancelToken? cancelToken}) async =>
      albums;

  @override
  Future<List<ItunesSong>> getAlbumTracks(String collectionId,
      {CancelToken? cancelToken}) async {
    getAlbumTracksCalls++;
    return albumTracks[collectionId] ?? const [];
  }

  @override
  Future<List<ArtistModel>> searchArtists(String query,
          {int limit = 6, CancelToken? cancelToken}) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PendingItunesService extends _FakeItunesService {
  final Completer<List<ItunesSong>> songsCompleter = Completer();

  @override
  Future<List<ItunesSong>> searchSongs(String query,
          {int limit = 10,
          bool forceRefresh = false,
          CancelToken? cancelToken}) =>
      songsCompleter.future;
}

class _PendingMusicBrainzService extends _FakeMusicBrainzService {
  final Completer<List<ArtistModel>> artistsCompleter = Completer();

  @override
  Future<List<ArtistModel>> searchArtistsAsArtistModels(String query,
          {int limit = 10, CancelToken? cancelToken}) =>
      artistsCompleter.future;
}

class _FailingItunesService extends _FakeItunesService {
  @override
  Future<List<ItunesSong>> searchSongs(String query,
          {int limit = 10,
          bool forceRefresh = false,
          CancelToken? cancelToken}) =>
      Future.error(StateError('iTunes unavailable'));
}

class _FakeMusicBrainzService implements MusicBrainzService {
  @override
  Future<List<MusicBrainzRecording>> searchRecordings(
    String query, {
    int limit = 10,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async =>
      const [];

  @override
  Future<List<MusicBrainzArtist>> searchArtists(
    String query, {
    int limit = 6,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async =>
      const [];

  @override
  Future<List<ArtistModel>> searchArtistsAsArtistModels(
    String query, {
    int limit = 10,
    CancelToken? cancelToken,
  }) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeArtistRepo extends DeezerArtistRepository {
  final List<ArtistModel> artists;

  _FakeArtistRepo({this.artists = const []});

  @override
  Future<List<ArtistModel>> searchArtists(
    String query, {
    String? language,
  }) async =>
      artists;

  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async => const [];
}

class _FakeYouTubeRepo extends YouTubeRepository {
  final Map<String, List<YouTubeVideo>> responses;
  int searchCalls = 0;

  _FakeYouTubeRepo({this.responses = const {}});

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    dynamic cancelToken,
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async {
    searchCalls++;
    return responses[query.trim().toLowerCase()] ?? const [];
  }

  @override
  Future<List<OnlinePlaylist>> searchPlaylists(
    String query, {
    NetworkPriority priority = NetworkPriority.userSearch,
    CancelToken? cancelToken,
  }) async =>
      const [];
}

class _FakeSearchRepo extends SearchRepository {
  int youtubeSearchCalls = 0;
  final Map<String, Completer<List<YouTubeVideo>>> pending = {};

  _FakeSearchRepo({
    required super.youtubeRepository,
    required super.itunesMetadataService,
    required super.musicBrainzService,
    required super.artistRepository,
  });

  @override
  List<String> getRecentSearches() => const [];

  @override
  Future<void> addRecentSearch(String query) async {}

  @override
  Future<List<YouTubeVideo>> searchYouTube(
    String query, {
    SearchRankingConfig? config,
    bool enrichSynchronously = false,
    CancelToken? cancelToken,
    void Function(List<YouTubeVideo>)? onPartialResults,
    List<String> preferredLanguages = const [],
  }) async {
    youtubeSearchCalls++;
    final clean = query.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    if (pending.containsKey(clean)) {
      return pending[clean]!.future;
    }
    return super.searchYouTube(
      query,
      config: config,
      enrichSynchronously: enrichSynchronously,
      cancelToken: cancelToken,
      onPartialResults: onPartialResults,
    );
  }
}

void main() {
  group('Progressive search aggregation', () {
    test('publishes valid YouTube results before iTunes completes', () async {
      final itunes = _PendingItunesService();
      final youtube = _FakeYouTubeRepo(responses: {
        'imagine john lennon': const [
          YouTubeVideo(
            id: 'yt_imagine',
            title: 'Imagine',
            channelTitle: 'John Lennon - Topic',
            thumbnailUrl: '',
            duration: '3:03',
            viewCount: '1M',
          ),
        ],
      });
      final repo = SearchRepository(
        youtubeRepository: youtube,
        itunesMetadataService: itunes,
        musicBrainzService: _FakeMusicBrainzService(),
        artistRepository: _FakeArtistRepo(),
      );
      final partials = <List<YouTubeVideo>>[];
      final search = repo.searchYouTube(
        'Imagine John Lennon',
        onPartialResults: partials.add,
      );

      await Future<void>.delayed(Duration.zero);
      expect(partials, isNotEmpty);
      expect(partials.last.single.id, 'yt_imagine');
      expect(itunes.songsCompleter.isCompleted, isFalse);

      itunes.songsCompleter.complete(const []);
      await search;
    });

    test('publishes YouTube results before MusicBrainz artist lookup completes',
        () async {
      final musicBrainz = _PendingMusicBrainzService();
      final repo = SearchRepository(
        youtubeRepository: _FakeYouTubeRepo(responses: {
          'imagine john lennon': const [
            YouTubeVideo(
              id: 'yt_imagine_mb',
              title: 'Imagine',
              channelTitle: 'John Lennon - Topic',
              thumbnailUrl: '',
              duration: '3:03',
              viewCount: '1M',
            ),
          ],
        }),
        itunesMetadataService: _FakeItunesService(),
        musicBrainzService: musicBrainz,
        artistRepository: _FakeArtistRepo(),
      );
      final partials = <List<YouTubeVideo>>[];
      final search = repo.searchYouTube('Imagine John Lennon',
          onPartialResults: partials.add);

      await Future<void>.delayed(Duration.zero);
      expect(partials, isNotEmpty);
      expect(partials.last.single.id, 'yt_imagine_mb');
      musicBrainz.artistsCompleter.completeError(
        StateError('MusicBrainz unavailable'),
      );
      await search;
    });

    test('iTunes failure does not suppress valid YouTube results', () async {
      final repo = SearchRepository(
        youtubeRepository: _FakeYouTubeRepo(responses: {
          'imagine john lennon': const [
            YouTubeVideo(
              id: 'yt_imagine_after_error',
              title: 'Imagine',
              channelTitle: 'John Lennon - Topic',
              thumbnailUrl: '',
              duration: '3:03',
              viewCount: '1M',
            ),
          ],
        }),
        itunesMetadataService: _FailingItunesService(),
        musicBrainzService: _FakeMusicBrainzService(),
        artistRepository: _FakeArtistRepo(),
      );
      final partials = <List<YouTubeVideo>>[];

      final results = await repo.searchYouTube(
        'Imagine John Lennon',
        onPartialResults: partials.add,
      );

      expect(partials, isNotEmpty);
      expect(
          results.any((video) => video.id == 'yt_imagine_after_error'), isTrue);
    });

    test('enrichment merge preserves order and existing metadata by video ID',
        () {
      const first = YouTubeVideo(
        id: 'yt_1',
        title: 'One',
        channelTitle: 'Uploader',
        thumbnailUrl: '',
        duration: '3:00',
        viewCount: '1K',
        albumName: 'Known Album',
      );
      const second = YouTubeVideo(
        id: 'yt_2',
        title: 'Two',
        channelTitle: 'Uploader',
        thumbnailUrl: '',
        duration: '3:00',
        viewCount: '1K',
      );
      const enrichedSecond = YouTubeVideo(
        id: 'yt_2',
        title: 'Changed title must not replace identity',
        channelTitle: 'Changed uploader',
        thumbnailUrl: '',
        duration: '3:00',
        viewCount: '1K',
        albumName: 'Album Two',
        canonicalArtist: 'Artist Two',
      );
      final merged = SearchRepository.mergeEnrichedResults(
        const [first, second],
        const [enrichedSecond],
      );

      expect(merged.map((video) => video.id), ['yt_1', 'yt_2']);
      expect(merged.first.albumName, 'Known Album');
      expect(merged.last.title, 'Two');
      expect(merged.last.channelTitle, 'Uploader');
      expect(merged.last.albumName, 'Album Two');
      expect(merged.last.canonicalArtist, 'Artist Two');
    });

    test('late metadata duplicate keeps one playable YouTube entry', () {
      const itunesOnly = YouTubeVideo(
        id: 'itunes_22',
        title: 'Imagine',
        channelTitle: 'John Lennon',
        thumbnailUrl: 'itunes-art',
        duration: '3:03',
        viewCount: '0',
        metadataProvider: 'itunes',
        albumName: 'Imagine',
      );
      const youtube = YouTubeVideo(
        id: 'youtube_22',
        title: 'Imagine',
        channelTitle: 'John Lennon - Topic',
        thumbnailUrl: 'youtube-art',
        duration: '3:03',
        viewCount: '1M',
      );

      final merged = SearchRepository.mergeProgressiveResults(
        const [itunesOnly],
        const [youtube],
      );

      expect(merged, hasLength(1));
      expect(merged.single.id, 'youtube_22');
      expect(merged.single.albumName, 'Imagine');
    });
  });

  group('Movie & Album Search Discovery', () {
    test(
        'QueryRelevanceEvaluator treats movie/soundtrack terms as collection stopwords',
        () {
      expect(QueryRelevanceEvaluator.isCollectionQuery('Scene movie songs'),
          isTrue);
      expect(QueryRelevanceEvaluator.isCollectionQuery('Vikram soundtrack'),
          isTrue);
      expect(QueryRelevanceEvaluator.extractCoreEntity('Scene movie songs'),
          'scene');
      expect(QueryRelevanceEvaluator.extractCoreEntity('Vikram movie songs'),
          'vikram');

      const track = YouTubeVideo(
        id: 'yt_1',
        title: 'Aeroplane (From "Scene")',
        channelTitle: 'Sushin Shyam',
        canonicalTitle: 'Aeroplane (From "Scene")',
        canonicalArtist: 'Sushin Shyam',
        albumName: 'Scene (Original Motion Picture Soundtrack)',
        thumbnailUrl: '',
        duration: '2:45',
        viewCount: '1M',
      );
      expect(
        QueryRelevanceEvaluator.isCandidateRelevant(
          track,
          query: 'Scene movie songs',
        ),
        isTrue,
      );
    });

    test(
        'SearchRepository bridges album tracks for movie queries without targetedArtist',
        () async {
      final itunes = _FakeItunesService(
        songs: const [],
        albums: const [
          ArtistAlbum(
            id: 'itunes_999',
            title: 'Scene (Original Motion Picture Soundtrack)',
            artistName: 'Sushin Shyam',
            coverUrl: 'https://example.com/scene.jpg',
            releaseDate: '2024',
          ),
        ],
        albumTracks: {
          '999': const [
            ItunesSong(
              trackId: 101,
              trackName: 'Aathiram',
              artistName: 'Sushin Shyam',
              collectionName: 'Scene (Original Motion Picture Soundtrack)',
              artworkUrl100: 'https://example.com/a.jpg',
              trackTimeMillis: 118000,
            ),
            ItunesSong(
              trackId: 102,
              trackName: "Killin' 'em",
              artistName: 'Sushin Shyam & Yung Raja',
              collectionName: 'Scene (Original Motion Picture Soundtrack)',
              artworkUrl100: 'https://example.com/k.jpg',
              trackTimeMillis: 94000,
            ),
          ],
        },
      );
      final repo = SearchRepository(
        youtubeRepository: _FakeYouTubeRepo(),
        itunesMetadataService: itunes,
        musicBrainzService: _FakeMusicBrainzService(),
        artistRepository: _FakeArtistRepo(),
      );

      final results = await repo.searchYouTube('Scene movie songs');
      expect(itunes.getAlbumTracksCalls, 1);
      expect(results.map((r) => r.title),
          containsAll(['Aathiram', "Killin' 'em"]));
    });
  });

  group('Trailing Space, Whitespace Normalization & Stale Response Protection',
      () {
    test('LocalSearchService collapses repeated internal spaces', () {
      final service = LocalSearchService();
      const songs = [
        MediaSong(
          id: '1',
          title: "Killin' 'em",
          artist: 'Sushin Shyam',
          album: 'Scene',
          duration: '1:34',
          durationMs: 94000,
          filePath: '',
          artworkPath: '',
        ),
      ];
      expect(service.searchSongs(songs, '  sushin   shyam  ').length, 1);
    });

    test('Apostrophes and punctuation match normalized queries', () {
      const track = YouTubeVideo(
        id: 'yt_k',
        title: "Killin' 'em",
        channelTitle: 'Sushin Shyam',
        canonicalTitle: "Killin' 'em",
        canonicalArtist: 'Sushin Shyam',
        thumbnailUrl: '',
        duration: '1:34',
        viewCount: '1M',
      );
      expect(
          QueryRelevanceEvaluator.isCandidateRelevant(track,
              query: 'killin em'),
          isTrue);
      expect(
          QueryRelevanceEvaluator.isCandidateRelevant(track,
              query: "Killin 'em "),
          isTrue);
    });

    test(
        'SearchNotifier preserves results on trailing/repeated spaces without re-querying',
        () async {
      final repo = _FakeSearchRepo(
        youtubeRepository: _FakeYouTubeRepo(
          responses: {
            'killin': const [
              YouTubeVideo(
                id: 'yt_1',
                title: 'Killin It',
                channelTitle: 'Artist',
                thumbnailUrl: '',
                duration: '2:10',
                viewCount: '100K',
                metadataProvider: 'itunes',
              ),
            ],
          },
        ),
        itunesMetadataService: _FakeItunesService(),
        musicBrainzService: _FakeMusicBrainzService(),
        artistRepository: _FakeArtistRepo(),
      );

      final container = ProviderContainer(
        overrides: [
          searchRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(searchNotifierProvider.notifier);
      notifier.updateQuery('killin');
      await Future<void>.delayed(const Duration(milliseconds: 350));

      expect(container.read(searchNotifierProvider).youtubeResults.length, 1);
      final callsBeforeSpace = repo.youtubeSearchCalls;

      // Trailing space & repeated spaces must NOT wipe results or re-fetch
      notifier.updateQuery('killin ');
      notifier.updateQuery('  killin   ');
      await Future<void>.delayed(const Duration(milliseconds: 350));

      final stateAfterSpace = container.read(searchNotifierProvider);
      expect(stateAfterSpace.youtubeResults.length, 1);
      expect(stateAfterSpace.isYouTubeLoading, isFalse);
      expect(repo.youtubeSearchCalls, callsBeforeSpace);
    });

    test('Stale out-of-order responses do not overwrite newer queries',
        () async {
      final slowCompleter = Completer<List<YouTubeVideo>>();
      final fastCompleter = Completer<List<YouTubeVideo>>();
      final repo = _FakeSearchRepo(
        youtubeRepository: _FakeYouTubeRepo(),
        itunesMetadataService: _FakeItunesService(),
        musicBrainzService: _FakeMusicBrainzService(),
        artistRepository: _FakeArtistRepo(),
      );
      repo.pending['first'] = slowCompleter;
      repo.pending['second'] = fastCompleter;

      final container = ProviderContainer(
        overrides: [
          searchRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(searchNotifierProvider.notifier);
      notifier.searchNow('first');
      notifier.searchNow('second');

      fastCompleter.complete(const [
        YouTubeVideo(
          id: 'new_1',
          title: 'Second Song',
          channelTitle: 'Artist B',
          thumbnailUrl: '',
          duration: '3:00',
          viewCount: '1M',
          metadataProvider: 'itunes',
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      slowCompleter.complete(const [
        YouTubeVideo(
          id: 'old_1',
          title: 'First Song',
          channelTitle: 'Artist A',
          thumbnailUrl: '',
          duration: '3:00',
          viewCount: '1M',
          metadataProvider: 'itunes',
        ),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final finalResults =
          container.read(searchNotifierProvider).youtubeResults;
      expect(finalResults.length, 1);
      expect(finalResults.first.id, 'new_1');
    });
  });

  group('Category-Aware Relevance & False-Positive Elimination', () {
    test(
        'Rejects unrelated fuzzy albums (e.g. Athiran for aathiram/athiram) while keeping matching albums',
        () async {
      SearchDiagnostics().clearDecisions();
      final itunes = _FakeItunesService(
        albums: const [
          ArtistAlbum(
            id: 'itunes_1',
            title: 'Pavizha Mazha (From "Athiran")',
            artistName: 'P.S. Jayhari',
            coverUrl: '',
            releaseDate: '2019',
          ),
          ArtistAlbum(
            id: 'itunes_2',
            title: 'Aattuthottil (From "Athiran")',
            artistName: 'P.S. Jayhari',
            coverUrl: '',
            releaseDate: '2019',
          ),
          ArtistAlbum(
            id: 'itunes_3',
            title: 'Aathiram - Single',
            artistName: 'Sushin Shyam',
            coverUrl: '',
            releaseDate: '2024',
          ),
        ],
      );
      final repo = SearchRepository(
        youtubeRepository: _FakeYouTubeRepo(),
        itunesMetadataService: itunes,
        musicBrainzService: _FakeMusicBrainzService(),
        artistRepository: _FakeArtistRepo(),
      );

      final albums = await repo.searchAlbums('aathiram');
      expect(albums.map((a) => a.title).toList(), ['Aathiram - Single']);
      expect(
        SearchDiagnostics()
            .recentDecisions
            .any((d) => d.category == 'album' && !d.accepted),
        isTrue,
      );
    });

    test(
        'Rejects food/ambiguous single-token playlists without music cues while keeping genuine music playlists',
        () {
      SearchDiagnostics().clearDecisions();
      final playlists = [
        const OnlinePlaylist(
          id: 'pl_food',
          title: 'Athiram',
          author: 'Healthy Food Kitchen',
          thumbnailUrl: '',
          trackCount: 21,
        ),
        const OnlinePlaylist(
          id: 'pl_clip',
          title: 'Athiram',
          author: 'Random Clips',
          thumbnailUrl: '',
          trackCount: 10,
        ),
        const OnlinePlaylist(
          id: 'pl_music',
          title: 'Aathiram Hits Playlist',
          author: 'Sushin Shyam Music',
          thumbnailUrl: '',
          trackCount: 15,
        ),
      ];

      final filtered = MusicResultClassifier.filterAndRankMusicPlaylists(
        playlists,
        query: 'athiram',
      );
      expect(filtered.map((p) => p.id).toList(), ['pl_music']);
      expect(
        SearchDiagnostics()
            .recentDecisions
            .where((d) => d.category == 'playlist' && !d.accepted)
            .length,
        2,
      );
    });

    test(
        'aeroplane regression: exact song match beats unrelated artist-name match and preserves live suggestions',
        () async {
      const aeroplaneSong = YouTubeVideo(
        id: 'scene_aero_1',
        title: 'Aeroplane (From "Scene")',
        channelTitle: 'Sushin Shyam, Gana Bala',
        canonicalTitle: 'Aeroplane (From "Scene")',
        canonicalArtist: 'Sushin Shyam, Gana Bala',
        thumbnailUrl: 'https://example.com/scene.jpg',
        duration: '3:15',
        viewCount: '2500000',
        metadataProvider: 'itunes',
      );
      const unrelatedArtist22k = ArtistModel(
        id: '123456',
        name: 'Aeroplane',
        imageUrl: 'https://cdn-images.dzcdn.net/aeroplane.jpg',
        fanCount: 22000,
        provider: 'deezer',
        verified: true,
      );
      const unrelatedArtist60k = ArtistModel(
        id: '123457',
        name: 'Aeroplane',
        imageUrl: 'https://cdn-images.dzcdn.net/aeroplane2.jpg',
        fanCount: 60000,
        provider: 'deezer',
        verified: true,
      );

      // 1. TopResultSelector must pick the exact song match over 22K or 60K homonym artist
      final sel22k = TopResultSelector.select(
        query: 'aeroplane',
        filter: 'All',
        artists: const [unrelatedArtist22k],
        songs: const [aeroplaneSong],
      );
      expect(sel22k.kind, TopResultKind.song);
      expect(sel22k.song?.id, 'scene_aero_1');

      final sel60k = TopResultSelector.select(
        query: 'aeroplane',
        filter: 'All',
        artists: const [unrelatedArtist60k],
        songs: const [aeroplaneSong],
      );
      expect(sel60k.kind, TopResultKind.song);
      expect(sel60k.song?.id, 'scene_aero_1');

      // 2. While songs are still loading, a 22K homonym artist must not flash as Top Result
      final selLoading = TopResultSelector.select(
        query: 'aeroplane',
        filter: 'All',
        artists: const [unrelatedArtist22k],
        songs: const [],
        isSongsLoading: true,
      );
      expect(selLoading.kind, TopResultKind.none);

      // 3. Live music suggestions must not drop "Aeroplane (From \"Scene\")" due to homonym artist
      final ytRepo = _FakeYouTubeRepo(
        responses: {
          'aeroplane': const [aeroplaneSong]
        },
      );
      final artistRepo = _FakeArtistRepo(
        artists: const [unrelatedArtist22k],
      );
      final repo = SearchRepository(
        youtubeRepository: ytRepo,
        itunesMetadataService: _FakeItunesService(),
        musicBrainzService: _FakeMusicBrainzService(),
        artistRepository: artistRepo,
      );

      final suggestions =
          await repo.getLiveMusicSuggestions(query: 'aeroplane');
      expect(
        suggestions.any((s) =>
            s.type == SuggestionType.song && s.title.contains('Aeroplane')),
        isTrue,
      );
      // Legitimate artist whose name matches song title is still preserved
      expect(
        suggestions.any(
            (s) => s.type == SuggestionType.artist && s.title == 'Aeroplane'),
        isTrue,
      );
    });

    test(
        'aeroplane regression: deduplicates cross-provider duplicates while preserving distinct same-name artists and provider IDs',
        () {
      // Cross-provider same artist: Deezer + imageless MusicBrainz + iTunes -> merges to 1, preserves all provider IDs
      const deezerAero = ArtistModel(
        id: '123456',
        name: 'Aeroplane',
        imageUrl: 'https://cdn-images.dzcdn.net/aeroplane.jpg',
        fanCount: 22000,
        provider: 'deezer',
        verified: true,
      );
      const mbAeroSame = ArtistModel(
        id: 'mb_1111',
        name: 'Aeroplane',
        imageUrl: '',
        fanCount: 0,
        genres: ['nu-disco'],
        provider: 'musicbrainz',
      );
      const itunesAeroSame = ArtistModel(
        id: 'itunes_999',
        name: 'Aeroplane',
        imageUrl: '',
        fanCount: 0,
        provider: 'itunes',
      );

      final crossMerged = SearchRepository.mergeAndDeduplicateArtists(
        curatedAndDeezer: const [deezerAero, mbAeroSame],
        itunesArtists: const [itunesAeroSame],
        query: 'aeroplane',
      );
      expect(crossMerged.length, 1);
      expect(crossMerged.first.id, '123456');
      expect(crossMerged.first.alternateProviderIds['deezer'], '123456');
      expect(crossMerged.first.alternateProviderIds['musicbrainz'], 'mb_1111');
      expect(crossMerged.first.alternateProviderIds['itunes'], 'itunes_999');
      expect(crossMerged.first.genres, contains('nu-disco'));

      // Distinct same-name artists with conflicting identity evidence must NOT be collapsed
      const mbBelgian = ArtistModel(
        id: 'mb_be',
        name: 'Aeroplane',
        imageUrl: '',
        fanCount: 0,
        bio: 'Belgian nu-disco duo',
        country: 'BE',
        genres: ['electronic'],
        provider: 'musicbrainz',
      );
      const mbJapanese = ArtistModel(
        id: 'mb_jp',
        name: 'Aeroplane',
        imageUrl: '',
        fanCount: 0,
        bio: 'Japanese rock band',
        country: 'JP',
        genres: ['rock'],
        provider: 'musicbrainz',
      );
      final distinctMerged = SearchRepository.mergeAndDeduplicateArtists(
        curatedAndDeezer: const [mbBelgian, mbJapanese],
        query: 'aeroplane',
      );
      expect(distinctMerged.length, 2);
      expect(distinctMerged.map((a) => a.id).toSet(), {'mb_be', 'mb_jp'});
    });
  });
}
