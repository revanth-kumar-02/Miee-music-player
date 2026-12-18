import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/features/metadata/data/itunes_metadata_service.dart';
import 'package:Miee/features/metadata/data/musicbrainz_service.dart';
import 'package:Miee/features/metadata/domain/itunes_song.dart';
import 'package:Miee/features/metadata/domain/musicbrainz_models.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/search/data/local_search_service.dart';
import 'package:Miee/features/search/data/search_repository.dart';
import 'package:Miee/features/search/domain/online_playlist.dart';
import 'package:Miee/features/search/providers/search_providers.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

class _RecordingYouTubeRepository implements YouTubeRepository {
  final List<String> searchQueries = [];
  final List<String> playlistQueries = [];
  final Map<String, List<YouTubeVideo>> videosByQuery;

  _RecordingYouTubeRepository({this.videosByQuery = const {}});

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    NetworkPriority priority = NetworkPriority.userSearch,
    CancelToken? cancelToken,
  }) async {
    searchQueries.add(query);
    return videosByQuery[query] ?? const [];
  }

  @override
  Future<List<OnlinePlaylist>> searchPlaylists(
    String query, {
    CancelToken? cancelToken,
    Duration? timeout,
    bool forceRefresh = false,
  }) async {
    playlistQueries.add(query);
    return const [];
  }

  @override
  Future<List<YouTubeVideo>> getPlaylistVideos(
    String playlistId, {
    int limit = 25,
    CancelToken? cancelToken,
  }) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingItunesService implements ItunesMetadataService {
  final List<String> songQueries = [];
  final List<String> artistQueries = [];
  final List<String> albumQueries = [];
  final Map<String, List<ArtistAlbum>> albumsByQuery;

  _RecordingItunesService({this.albumsByQuery = const {}});

  @override
  Future<List<ItunesSong>> searchSongs(
    String query, {
    int limit = 10,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    songQueries.add(query);
    return const [];
  }

  @override
  Future<List<ArtistModel>> searchArtists(
    String query, {
    int limit = 6,
    CancelToken? cancelToken,
  }) async {
    artistQueries.add(query);
    return const [];
  }

  @override
  Future<List<ArtistAlbum>> searchAlbums(
    String query, {
    int limit = 6,
    CancelToken? cancelToken,
  }) async {
    albumQueries.add(query);
    return albumsByQuery[query] ?? const [];
  }

  @override
  Future<List<ItunesSong>> getAlbumTracks(
    String collectionId, {
    CancelToken? cancelToken,
  }) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingMusicBrainzService implements MusicBrainzService {
  final List<String> recordingQueries = [];
  final List<String> artistQueries = [];

  @override
  Future<List<MusicBrainzRecording>> searchRecordings(
    String query, {
    int limit = 10,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    recordingQueries.add(query);
    return const [];
  }

  @override
  Future<List<MusicBrainzArtist>> searchArtists(
    String query, {
    int limit = 6,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    artistQueries.add(query);
    return const [];
  }

  @override
  Future<List<ArtistModel>> searchArtistsAsArtistModels(
    String query, {
    int limit = 10,
    CancelToken? cancelToken,
  }) async {
    artistQueries.add(query);
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingArtistRepository implements ArtistRepository {
  final List<String> artistQueries = [];

  @override
  Future<List<ArtistModel>> searchArtists(String query,
      {String? language}) async {
    artistQueries.add(query);
    return const [];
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

class _InMemoryHistorySearchRepository extends SearchRepository {
  final List<String> savedHistory = [];

  _InMemoryHistorySearchRepository({
    required super.localSearch,
    required super.youtubeRepository,
    required super.artistRepository,
    required super.itunesMetadataService,
    required super.musicBrainzService,
  });

  @override
  List<String> getRecentSearches() => List.unmodifiable(savedHistory);

  @override
  Future<void> addRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    savedHistory.removeWhere((e) => e.toLowerCase() == trimmed.toLowerCase());
    savedHistory.insert(0, trimmed);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Live search primary query construction', () {
    for (final testQuery in const [
      'Interstellar',
      'Avengers Main Theme',
      'Vaseegara',
    ]) {
      test(
          'passes "$testQuery" verbatim to every primary provider without metadata concatenation',
          () async {
        final yt = _RecordingYouTubeRepository(
          videosByQuery: {
            testQuery: [
              YouTubeVideo(
                id: 'vid_$testQuery',
                title: testQuery,
                channelTitle: 'Some Channel',
                thumbnailUrl: 'https://example.com/t.jpg',
                duration: '3:30',
                viewCount: '1M views',
                rawTitle: testQuery,
                rawChannelTitle: 'Some Channel',
              ),
            ],
          },
        );
        final itunes = _RecordingItunesService(
          albumsByQuery: {
            testQuery: [
              ArtistAlbum(
                id: 'alb_1',
                title: testQuery,
                coverUrl: 'https://example.com/a.jpg',
                releaseDate: '2020-01-01',
                artistName: 'Hans Zimmer',
              ),
            ],
          },
        );
        final mb = _RecordingMusicBrainzService();
        final artists = _RecordingArtistRepository();
        final repo = SearchRepository(
          localSearch: LocalSearchService(),
          youtubeRepository: yt,
          artistRepository: artists,
          itunesMetadataService: itunes,
          musicBrainzService: mb,
        );

        await repo.searchYouTube(testQuery);
        await repo.searchArtists(testQuery);
        await repo.searchAlbums(testQuery);

        expect(yt.searchQueries, isNotEmpty);
        expect(yt.searchQueries, everyElement(equals(testQuery)));
        if (yt.playlistQueries.isNotEmpty) {
          expect(yt.playlistQueries, everyElement(equals(testQuery)));
        }
        expect(itunes.songQueries, isNotEmpty);
        expect(itunes.songQueries, everyElement(equals(testQuery)));
        expect(itunes.artistQueries, isNotEmpty);
        expect(itunes.artistQueries, everyElement(equals(testQuery)));
        expect(itunes.albumQueries, isNotEmpty);
        expect(itunes.albumQueries, everyElement(equals(testQuery)));
        if (mb.recordingQueries.isNotEmpty) {
          expect(mb.recordingQueries, everyElement(equals(testQuery)));
        }
        expect(mb.artistQueries, isNotEmpty);
        expect(mb.artistQueries, everyElement(equals(testQuery)));
        expect(artists.artistQueries, isNotEmpty);
        expect(artists.artistQueries, everyElement(equals(testQuery)));
      });
    }

    test(
        'searchAlbums falls back to core entity only when primary query returns empty',
        () async {
      final yt = _RecordingYouTubeRepository();
      final itunes = _RecordingItunesService(
        albumsByQuery: {
          'avengers main': const [
            ArtistAlbum(
              id: 'alb_avengers',
              title: 'Avengers Main Theme (Soundtrack)',
              coverUrl: 'https://example.com/a.jpg',
              releaseDate: '2012-05-01',
              artistName: 'Alan Silvestri',
            ),
          ],
        },
      );
      final mb = _RecordingMusicBrainzService();
      final artists = _RecordingArtistRepository();
      final repo = SearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: artists,
        itunesMetadataService: itunes,
        musicBrainzService: mb,
      );

      final albums = await repo.searchAlbums('Avengers Main Theme');
      expect(itunes.albumQueries.first, 'Avengers Main Theme');
      expect(itunes.albumQueries, contains('avengers main'));
      expect(albums, isNotEmpty);
    });

    test(
        'SearchNotifier preserves original user query, normalizedQuery, and search history independently of onboarding/previous artists',
        () async {
      final yt = _RecordingYouTubeRepository();
      final itunes = _RecordingItunesService();
      final mb = _RecordingMusicBrainzService();
      final artists = _RecordingArtistRepository();
      final repo = _InMemoryHistorySearchRepository(
        localSearch: LocalSearchService(),
        youtubeRepository: yt,
        artistRepository: artists,
        itunesMetadataService: itunes,
        musicBrainzService: mb,
      );

      final container = ProviderContainer(
        overrides: [
          searchRepositoryProvider.overrideWithValue(repo),
          currentUserProfileProvider.overrideWithValue(
            UserProfile(
              uid: 'u1',
              email: 'u1@example.com',
              displayName: 'Listener',
              selectedArtists: const [
                ArtistSummary(id: 'ar1', name: 'A.R. Rahman', imageUrl: ''),
                ArtistSummary(
                    id: 'ar2', name: 'Anirudh Ravichander', imageUrl: ''),
              ],
              preferredLanguages: const ['Tamil'],
              createdAt: DateTime(2026),
              updatedAt: DateTime(2026),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(searchNotifierProvider.notifier);

      // First search: an artist search (simulating a previously searched artist).
      notifier.searchNow('Hans Zimmer');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Second search: unrelated song with extra spacing; must NOT include Hans Zimmer or onboarding artists.
      notifier.searchNow('  Avengers   Main   Theme  ');
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final stateAfterSearchNow = container.read(searchNotifierProvider);
      expect(stateAfterSearchNow.query, 'Avengers   Main   Theme');
      expect(stateAfterSearchNow.normalizedQuery, 'Avengers Main Theme');
      expect(repo.savedHistory.first, 'Avengers   Main   Theme');

      expect(yt.searchQueries.last, 'Avengers Main Theme');
      expect(itunes.songQueries.last, 'Avengers Main Theme');
      expect(mb.recordingQueries.last, 'Avengers Main Theme');
      expect(yt.searchQueries.last, isNot(contains('Hans Zimmer')));
      expect(yt.searchQueries.last, isNot(contains('A.R. Rahman')));
      expect(yt.searchQueries.last, isNot(contains('Anirudh')));

      // updateQuery preserves raw query while storing normalizedQuery.
      notifier.updateQuery('  Vaseegara  ');
      final stateAfterUpdate = container.read(searchNotifierProvider);
      expect(stateAfterUpdate.query, '  Vaseegara  ');
      expect(stateAfterUpdate.normalizedQuery, 'Vaseegara');
    });
  });
}
