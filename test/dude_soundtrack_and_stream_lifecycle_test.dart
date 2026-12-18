import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'package:Miee/core/audio/youtube_audio_service.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/features/media/domain/models.dart';
import 'package:Miee/features/metadata/data/itunes_metadata_service.dart';
import 'package:Miee/features/metadata/data/musicbrainz_service.dart';
import 'package:Miee/features/metadata/domain/itunes_song.dart';
import 'package:Miee/features/metadata/domain/metadata_match_result.dart';
import 'package:Miee/features/metadata/domain/musicbrainz_models.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/search/data/local_search_service.dart';
import 'package:Miee/features/search/data/search_repository.dart';
import 'package:Miee/features/search/domain/online_playlist.dart';
import 'package:Miee/features/search/domain/query_relevance_evaluator.dart';
import 'package:Miee/features/search/domain/search_diagnostics.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/music_result_classifier.dart';
import 'package:Miee/features/youtube/domain/youtube_metadata_cleaner.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/track.dart';

class _StubYouTubeRepo extends YouTubeRepository {
  Map<String, List<YouTubeVideo>> searchResponses = {};
  List<OnlinePlaylist> playlistSearchResults = const [];
  Map<String, List<YouTubeVideo>> playlistVideos = {};
  int playlistFetchCalls = 0;
  int playlistSearchCalls = 0;
  CancelToken? lastPlaylistSearchCancelToken;
  CancelToken? lastPlaylistVideosCancelToken;
  Completer<List<OnlinePlaylist>>? pendingPlaylistSearch;
  Completer<List<YouTubeVideo>>? pendingPlaylistVideos;
  Completer<void>? playlistVideoStarted;

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    dynamic cancelToken,
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async {
    return searchResponses[query] ??
        searchResponses[query.toLowerCase()] ??
        const [];
  }

  @override
  Future<List<OnlinePlaylist>> searchPlaylists(String query,
      {int limit = 10, CancelToken? cancelToken}) async {
    playlistSearchCalls++;
    lastPlaylistSearchCancelToken = cancelToken;
    if (pendingPlaylistSearch != null) return pendingPlaylistSearch!.future;
    return playlistSearchResults;
  }

  @override
  Future<List<YouTubeVideo>> getPlaylistVideos(String playlistId,
      {int limit = 50, CancelToken? cancelToken}) async {
    playlistFetchCalls++;
    lastPlaylistVideosCancelToken = cancelToken;
    if (playlistVideoStarted != null && !playlistVideoStarted!.isCompleted) {
      playlistVideoStarted!.complete();
    }
    if (pendingPlaylistVideos != null) return pendingPlaylistVideos!.future;
    return playlistVideos[playlistId] ?? const [];
  }
}

class _StubArtistRepo implements ArtistRepository {
  @override
  Future<List<ArtistModel>> searchArtists(String query,
          {String? language}) async =>
      const [];

  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubItunesService implements ItunesMetadataService {
  List<ItunesSong> songs = const [];
  List<ArtistModel> artists = const [];
  List<ArtistAlbum> albums = const [];
  Map<String, List<ItunesSong>> albumTracks = const {};

  @override
  bool get isRateLimited => false;

  @override
  void noteRateLimited([Duration cooldown = const Duration(seconds: 25)]) {}

  @override
  Future<List<ItunesSong>> searchSongs(String term,
          {int limit = 10,
          bool forceRefresh = false,
          CancelToken? cancelToken}) async =>
      songs;

  @override
  Future<List<ArtistModel>> searchArtists(String term,
          {int limit = 10, CancelToken? cancelToken}) async =>
      artists;

  @override
  Future<List<ArtistAlbum>> searchAlbums(String term,
          {int limit = 10, CancelToken? cancelToken}) async =>
      albums;

  @override
  Future<List<ItunesSong>> getAlbumTracks(String collectionId,
          {CancelToken? cancelToken}) async =>
      albumTracks[collectionId] ?? const [];

  @override
  Future<MetadataMatchResult> matchCandidate({
    required String rawTitle,
    required String rawArtist,
    String? durationStr,
    String? album,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async =>
      const MetadataMatchResult(isConfident: false, confidence: 0.0);

  @override
  Future<Track> enrichTrack(Track track) async => track;

  @override
  void clearCache() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubMusicBrainzService implements MusicBrainzService {
  @override
  Future<List<MusicBrainzRecording>> searchRecordings(String query,
          {int limit = 20,
          bool forceRefresh = false,
          CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<List<ArtistModel>> searchArtistsAsArtistModels(String query,
          {int limit = 10, CancelToken? cancelToken}) async =>
      const [];

  @override
  Future<String?> resolveCoverArtUrl(MusicBrainzRecording recording) async =>
      null;

  @override
  void clearCache() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TrackingHttpClient extends http.BaseClient {
  bool closed = false;
  int closeCount = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (closed) {
      throw HttpClientClosedException();
    }
    throw UnimplementedError('Network blocked in deterministic unit test');
  }

  @override
  void close() {
    closed = true;
    closeCount++;
    super.close();
  }
}

class _TrackingStreamClient extends StreamClient {
  final _TrackingHttpClient httpClient;
  final Future<StreamManifest> Function(
    String videoId,
    List<YoutubeApiClient>? ytClients,
    _TrackingHttpClient client,
  ) handler;

  _TrackingStreamClient(this.httpClient, this.handler)
      : super(YoutubeHttpClient(httpClient));

  @override
  Future<StreamManifest> getManifest(
    dynamic videoId, {
    @Deprecated('Use `requireWatchPage` instead') bool fullManifest = false,
    List<YoutubeApiClient>? ytClients,
    bool requireWatchPage = true,
  }) {
    if (httpClient.closed) {
      return Future.error(HttpClientClosedException());
    }
    return handler(videoId.toString(), ytClients, httpClient);
  }
}

class _TrackingVideoClient extends VideoClient {
  final StreamClient _streamsClient;

  @override
  StreamClient get streamsClient => _streamsClient;

  _TrackingVideoClient(this._streamsClient, YoutubeHttpClient httpClient)
      : super(httpClient);
}

class _FakeExplodeClient implements YoutubeExplode {
  final _TrackingHttpClient trackingHttp;
  @override
  final VideoClient videos;

  _FakeExplodeClient(
    this.trackingHttp,
    Future<StreamManifest> Function(
      String videoId,
      List<YoutubeApiClient>? ytClients,
      _TrackingHttpClient client,
    ) handler,
  ) : videos = _TrackingVideoClient(
          _TrackingStreamClient(trackingHttp, handler),
          YoutubeHttpClient(trackingHttp),
        );

  @override
  void close() {
    trackingHttp.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

StreamManifest _fakeManifest(String videoId, String streamUrl) {
  final info = AudioOnlyStreamInfo.fromJson({
    'videoId': {'value': videoId},
    'tag': 140,
    'url': streamUrl,
    'container': {'name': 'mp4'},
    'size': {'totalBytes': 3000000},
    'bitrate': {'bitsPerSecond': 128000},
    'audioCodec': 'mp4a.40.2',
    'qualityLabel': 'medium',
    'fragments': const <dynamic>[],
    'codec': 'audio/mp4',
    'audioTrack': null,
  });
  return StreamManifest([info]);
}

YouTubeVideo _cleanedYt({
  required String id,
  required String rawTitle,
  required String rawChannel,
  required String duration,
  required String views,
  int rawViews = 1000000,
}) {
  final cleaned = YouTubeMetadataCleaner.clean(
    rawTitle: rawTitle,
    rawChannel: rawChannel,
  );
  return YouTubeVideo(
    id: id,
    title: cleaned.title,
    channelTitle: cleaned.artist,
    thumbnailUrl: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
    duration: duration,
    viewCount: views,
    rawTitle: rawTitle,
    rawChannelTitle: rawChannel,
    rawViewCount: rawViews,
  );
}

class _RateLimitedAdapter implements HttpClientAdapter {
  int requests = 0;
  final int statusCode;
  final Map<String, dynamic>? payload;
  final Completer<void>? gate;

  _RateLimitedAdapter({
    required this.statusCode,
    this.payload,
    this.gate,
  });

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests++;
    if (gate != null) {
      await gate!.future;
    }
    if (statusCode >= 400) {
      return ResponseBody.fromString('Forbidden', statusCode);
    }
    final json =
        '{"resultCount":${(payload?['results'] as List?)?.length ?? 0},"results":${payload?['raw'] ?? '[]'}}';
    return ResponseBody.fromString(
      json,
      statusCode,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('miee_dude_qa_test_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group(
      'Phase 1 & 2 — Result merging, English homonyms, and soundtrack filtering',
      () {
    late _StubYouTubeRepo ytRepo;
    late _StubItunesService itunes;
    late SearchRepository repo;

    setUp(() {
      ytRepo = _StubYouTubeRepo();
      itunes = _StubItunesService();
      repo = SearchRepository(
        youtubeRepository: ytRepo,
        itunesMetadataService: itunes,
        musicBrainzService: _StubMusicBrainzService(),
        artistRepository: _StubArtistRepo(),
      );
      SearchDiagnostics().clearDecisions();
    });

    test(
        '1. >= 5 English iTunes homonyms do NOT suppress regional YouTube Dude tracks, and Tamil preference elevates them',
        () async {
      itunes.songs = const [
        ItunesSong(
            trackId: 1,
            trackName: 'Dude (feat. Ms. Thing)',
            artistName: 'Beenie Man',
            collectionName: 'Back to Basics',
            artworkUrl100: 'https://img/1.jpg',
            trackTimeMillis: 255000,
            releaseDate: '2004-01-01',
            primaryGenreName: 'Reggae',
            isrc: ''),
        ItunesSong(
            trackId: 2,
            trackName: 'Dude',
            artistName: 'Lake Street Dive',
            collectionName: 'Bad Self Portraits',
            artworkUrl100: 'https://img/2.jpg',
            trackTimeMillis: 333000,
            releaseDate: '2014-01-01',
            primaryGenreName: 'Pop',
            isrc: ''),
        ItunesSong(
            trackId: 3,
            trackName: 'Dude',
            artistName: 'Circle Jerks',
            collectionName: 'Group Sex',
            artworkUrl100: 'https://img/3.jpg',
            trackTimeMillis: 144000,
            releaseDate: '1980-01-01',
            primaryGenreName: 'Punk',
            isrc: ''),
        ItunesSong(
            trackId: 4,
            trackName: 'Dude (Looks Like a Lady)',
            artistName: 'Aerosmith',
            collectionName: 'Permanent Vacation',
            artworkUrl100: 'https://img/4.jpg',
            trackTimeMillis: 264000,
            releaseDate: '1987-01-01',
            primaryGenreName: 'Rock',
            isrc: ''),
        ItunesSong(
            trackId: 5,
            trackName: 'Dude (I Totally Miss You)',
            artistName: 'Tenacious D',
            collectionName: 'Pick of Destiny',
            artworkUrl100: 'https://img/5.jpg',
            trackTimeMillis: 173000,
            releaseDate: '2006-01-01',
            primaryGenreName: 'Rock',
            isrc: ''),
      ];

      ytRepo.searchResponses['Dude'] = [
        _cleanedYt(
          id: 'CdwNrYUVs9Q',
          rawTitle: 'Dude – Orchestral Suite',
          rawChannel: 'Sai Abhyankkar',
          duration: '2:06',
          views: '7.8M views',
          rawViews: 7824568,
        ),
        _cleanedYt(
          id: '4Bsc2uI_LsM',
          rawTitle:
              'Oorum Blood | Dude | Pradeep Ranganathan, Mamitha | Sai Abhyankkar| Keerthiswaran|Paal Dabba| Mythri',
          rawChannel: 'Think Music India',
          duration: '4:29',
          views: '287M views',
          rawViews: 287865800,
        ),
      ];

      // Without preferredLanguages: both regional YouTube songs AND English homonyms remain eligible
      final globalResults = await repo.searchYouTube('Dude');
      expect(globalResults.any((r) => r.id == 'CdwNrYUVs9Q'), isTrue);
      expect(globalResults.any((r) => r.id == '4Bsc2uI_LsM'), isTrue);
      expect(
          globalResults.any((r) => r.canonicalArtist == 'Beenie Man'), isTrue);

      // With Tamil preferred language: Dude regional tracks outrank unrelated English homonyms
      final tamilResults = await repo.searchYouTube(
        'Dude',
        preferredLanguages: const ['Tamil'],
      );
      expect(
        tamilResults.first.canonicalArtist ?? tamilResults.first.channelTitle,
        contains('Sai Abhyankkar'),
      );
    });

    test(
        '2. Cleaned pipe-delimited soundtrack tracks survive relevance across Dude queries & record diagnostics',
        () async {
      final oorumBlood = _cleanedYt(
        id: '4Bsc2uI_LsM',
        rawTitle:
            'Oorum Blood | Dude | Pradeep Ranganathan, Mamitha | Sai Abhyankkar| Keerthiswaran|Paal Dabba| Mythri',
        rawChannel: 'Think Music India',
        duration: '4:29',
        views: '287M views',
        rawViews: 287865800,
      );
      final nallaruPo = _cleanedYt(
        id: 'QxWoYkrgpJE',
        rawTitle:
            'Nallaru Po | Dude | Pradeep Ranganathan | @SaiAbhyankkar | Tippu | Mohit Chauhan | Keerthiswaran',
        rawChannel: 'Think Music India',
        duration: '4:01',
        views: '74M views',
        rawViews: 74935803,
      );
      final jukebox = _cleanedYt(
        id: 'a7essAiXYLk',
        rawTitle:
            'Dude - Jukebox | Pradeep Ranganathan, Mamitha Baiju | @SaiAbhyankkar | Keerthiswaran',
        rawChannel: 'Think Music India',
        duration: '28:50',
        views: '4.3M views',
        rawViews: 4325336,
      );
      final loop30 = _cleanedYt(
        id: 'rNkUDAFaFbM',
        rawTitle: 'DUDE 30 Min Loop | Orchestral Suite • Metro Proposal',
        rawChannel: 'Zontyx',
        duration: '29:42',
        views: '1.4M views',
        rawViews: 1478662,
      );
      final unrelated = _cleanedYt(
        id: 'shape_1',
        rawTitle: 'Shape of You (Official Music Video)',
        rawChannel: 'Ed Sheeran',
        duration: '3:53',
        views: '1000M views',
        rawViews: 1000000000,
      );

      final classified = MusicResultClassifier.filterAndRankMusicTracks(
        [oorumBlood, nallaruPo, jukebox, loop30],
        query: 'Dude Tamil songs',
        individualOnly: true,
        traceDiagnostics: true,
      );
      expect(classified.map((v) => v.id),
          containsAll(['4Bsc2uI_LsM', 'QxWoYkrgpJE']));
      expect(classified.map((v) => v.id), isNot(contains('a7essAiXYLk')));
      expect(classified.map((v) => v.id), isNot(contains('rNkUDAFaFbM')));

      for (final q in const [
        'Dude',
        'Dude Tamil songs',
        'Dude movie songs',
        'Dude 2025 songs',
        'Dude soundtrack',
        'Dude movie BGM',
        'Dude title song',
      ]) {
        expect(
          QueryRelevanceEvaluator.evaluateSongRelevance(oorumBlood, query: q)
              .accepted,
          isTrue,
          reason: 'Expected Oorum Blood to match "$q"',
        );
        expect(
          QueryRelevanceEvaluator.evaluateSongRelevance(unrelated, query: q)
              .accepted,
          isFalse,
          reason: 'Unrelated track must be rejected for "$q"',
        );
      }

      // Confirm candidate-level diagnostics recorded rejections with video IDs and reasons
      final jukeboxRecord = SearchDiagnostics().recentDecisions.firstWhere(
            (d) => d.videoId == 'a7essAiXYLk',
          );
      expect(jukeboxRecord.accepted, isFalse);
      expect(jukeboxRecord.rejectionReason, isNotNull);
    });
  });

  group('Phase 3 — Safe Playlist Expansion & Deduplication', () {
    late _StubYouTubeRepo ytRepo;
    late SearchRepository repo;

    setUp(() {
      ytRepo = _StubYouTubeRepo();
      repo = SearchRepository(
        youtubeRepository: ytRepo,
        itunesMetadataService: _StubItunesService(),
        musicBrainzService: _StubMusicBrainzService(),
        artistRepository: _StubArtistRepo(),
      );
    });

    test(
        'Expands high-confidence soundtrack playlists when direct songs < 5 and validates every track individually',
        () async {
      ytRepo.searchResponses['Dude title song'] = const [];
      ytRepo.playlistSearchResults = const [
        OnlinePlaylist(
          id: 'PLCsuqbR8ZoiCp35gPfnH7epDs7kcHc25Z',
          title: 'Battles // Dude Perfect',
          author: 'Dude Perfect',
          trackCount: 117,
          thumbnailUrl: '',
        ),
        OnlinePlaylist(
          id: 'PL0FrqbrTz7x7duA810YQHm0cApCgHdG3h',
          title: 'Dude TAMIL OST',
          author: 'Music Fan',
          trackCount: 12,
          thumbnailUrl: '',
        ),
      ];
      ytRepo.playlistVideos['PL0FrqbrTz7x7duA810YQHm0cApCgHdG3h'] = [
        _cleanedYt(
          id: '4Bsc2uI_LsM',
          rawTitle: 'Oorum Blood | Dude | Sai Abhyankkar',
          rawChannel: 'Think Music India',
          duration: '4:29',
          views: '287M views',
        ),
        // Valid soundtrack track without "Dude" in video title (same composer Sai Abhyankkar)
        _cleanedYt(
          id: 'kEeZ2C6D9Xk',
          rawTitle: "Please don't forget me",
          rawChannel: 'Sai Abhyankkar',
          duration: '1:12',
          views: '5.6M views',
        ),
        // Duplicate of Oorum Blood across upload
        _cleanedYt(
          id: 'dup_oorum',
          rawTitle: 'Oorum Blood',
          rawChannel: 'Sai Abhyankkar',
          duration: '4:29',
          views: '1M views',
        ),
        // Jukebox inside playlist must be rejected
        _cleanedYt(
          id: 'pl_jukebox',
          rawTitle: 'Dude - Jukebox Full Songs',
          rawChannel: 'Think Music India',
          duration: '28:50',
          views: '4M views',
        ),
        // Unrelated song slipped into fan playlist by another artist must be rejected
        _cleanedYt(
          id: 'pl_unrelated',
          rawTitle: 'Why This Kolaveri Di',
          rawChannel: 'Sony Music India',
          duration: '4:10',
          views: '400M views',
        ),
      ];

      final results = await repo.searchYouTube(
        'Dude title song',
        preferredLanguages: const ['Tamil'],
      );

      expect(ytRepo.playlistFetchCalls, equals(1));
      expect(results.map((r) => r.id), contains('4Bsc2uI_LsM'));
      expect(results.map((r) => r.id), contains('kEeZ2C6D9Xk'));
      expect(results.map((r) => r.id), isNot(contains('dup_oorum')));
      expect(results.map((r) => r.id), isNot(contains('pl_jukebox')));
      expect(results.map((r) => r.id), isNot(contains('pl_unrelated')));
    });

    test(
        'Does NOT run playlist expansion when direct search already found >= 5 tracks',
        () async {
      ytRepo.searchResponses['Dude Tamil songs'] = List.generate(
        5,
        (i) => _cleanedYt(
          id: 'vid_$i',
          rawTitle: 'Track $i | Dude | Sai Abhyankkar',
          rawChannel: 'Think Music India',
          duration: '3:30',
          views: '10M views',
        ),
      );
      ytRepo.playlistSearchResults = const [
        OnlinePlaylist(
          id: 'PL_unused',
          title: 'Dude TAMIL OST',
          author: 'Music Fan',
          trackCount: 10,
          thumbnailUrl: '',
        ),
      ];

      final results = await repo.searchYouTube('Dude Tamil songs');
      expect(results.length, equals(5));
      expect(ytRepo.playlistFetchCalls, equals(0));
    });

    test('keeps direct YouTube tracks first and omits playlist duplicates',
        () async {
      ytRepo.searchResponses['Dude title song'] = [
        _cleanedYt(
          id: 'direct_oorum',
          rawTitle: 'Oorum Blood | Dude | Sai Abhyankkar',
          rawChannel: 'Sai Abhyankkar',
          duration: '4:29',
          views: '287M views',
        ),
      ];
      ytRepo.playlistSearchResults = const [
        OnlinePlaylist(
          id: 'PL_dude_theme',
          title: 'Dude TAMIL OST',
          author: 'Music Fan',
          trackCount: 12,
          thumbnailUrl: '',
        ),
      ];
      ytRepo.playlistVideos['PL_dude_theme'] = [
        _cleanedYt(
          id: 'playlist_oorum_duplicate',
          rawTitle: 'Oorum Blood | Dude | Sai Abhyankkar',
          rawChannel: 'Sai Abhyankkar',
          duration: '4:29',
          views: '1M views',
        ),
        _cleanedYt(
          id: 'playlist_other_track',
          rawTitle: "Please don't forget me",
          rawChannel: 'Sai Abhyankkar',
          duration: '1:12',
          views: '5.6M views',
        ),
      ];

      final results = await repo.searchYouTube('Dude title song');

      expect(results, isNotEmpty);
      expect(results.first.id, 'direct_oorum');
      expect(
          results.map((video) => video.id), contains('playlist_other_track'));
      expect(
        results.map((video) => video.id),
        isNot(contains('playlist_oorum_duplicate')),
      );
    });

    test('forwards caller cancellation through playlist search and retrieval',
        () async {
      ytRepo.playlistSearchResults = const [
        OnlinePlaylist(
          id: 'PL_cancel_test',
          title: 'Dude TAMIL OST',
          author: 'Music Fan',
          trackCount: 12,
          thumbnailUrl: '',
        ),
      ];
      ytRepo.playlistVideoStarted = Completer<void>();
      ytRepo.pendingPlaylistVideos = Completer<List<YouTubeVideo>>();
      final token = CancelToken();

      final search = repo.searchYouTube(
        'Dude title song',
        cancelToken: token,
      );
      await ytRepo.playlistVideoStarted!.future;
      expect(ytRepo.lastPlaylistSearchCancelToken, isNotNull);
      expect(ytRepo.lastPlaylistVideosCancelToken, isNotNull);

      token.cancel('superseded');
      await Future<void>.delayed(Duration.zero);
      expect(ytRepo.lastPlaylistSearchCancelToken!.isCancelled, isTrue);
      expect(ytRepo.lastPlaylistVideosCancelToken!.isCancelled, isTrue);
      ytRepo.pendingPlaylistVideos!.complete([
        _cleanedYt(
          id: 'late_playlist_result',
          rawTitle: 'Oorum Blood | Dude | Sai Abhyankkar',
          rawChannel: 'Sai Abhyankkar',
          duration: '4:29',
          views: '1M views',
        ),
      ]);

      expect(await search, isEmpty);
      expect(repo.isCached('Dude title song'), isFalse);
    });

    test('coalesces identical playlist searches and isolates waiter cancel',
        () async {
      ytRepo.pendingPlaylistSearch = Completer<List<OnlinePlaylist>>();
      final firstToken = CancelToken();
      final secondToken = CancelToken();
      final first = repo.searchPlaylists('Dude OST', cancelToken: firstToken);
      final second = repo.searchPlaylists('Dude OST', cancelToken: secondToken);
      final secondCancellation = expectLater(
        second,
        throwsA(isA<DioException>()),
      );

      secondToken.cancel('second caller cancelled');
      await secondCancellation;
      expect(ytRepo.playlistSearchCalls, 1);
      expect(firstToken.isCancelled, isFalse);

      ytRepo.pendingPlaylistSearch!.complete(const []);
      expect(await first, isEmpty);
    });
  });

  group('Phase 4 — Stream Resolution Timeout & Client Lifecycle Safety', () {
    late YouTubeAudioService service;

    setUp(() {
      service = YouTubeAudioService();
      service.clearCache();
      service.resetTestingHooks();
      service.fallbackReadabilityValidatorForTesting = (_, __) async => true;
    });

    tearDown(() {
      service.resetTestingHooks();
      service.clearCache();
      service.dispose();
    });

    test(
        'Active client is never closed prematurely during concurrent resolution + forceRefresh recycle',
        () async {
      final clients = <_FakeExplodeClient>[];
      final vid1Gate = Completer<void>();

      service.explodeClientFactoryForTesting = () {
        final httpClient = _TrackingHttpClient();
        late _FakeExplodeClient fake;
        fake = _FakeExplodeClient(httpClient, (videoId, ytClients, hc) async {
          if (videoId == 'vidConcurrent1') {
            await vid1Gate.future;
            if (hc.closed) {
              throw HttpClientClosedException();
            }
            return _fakeManifest(
              videoId,
              'https://rr1.googlevideo.com/videoplayback?c=VISIONOS&expire=2524608000',
            );
          }
          if (videoId == 'vidFailing2') {
            throw VideoUnavailableException('Unavailable');
          }
          return _fakeManifest(
            videoId,
            'https://rr2.googlevideo.com/videoplayback?c=VISIONOS&expire=2524608000',
          );
        });
        clients.add(fake);
        return fake;
      };

      // Start vidConcurrent1 and keep it suspended mid-request
      final vid1Future = service.getAudioStream('vidConcurrent1');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(service.activeExplodeRefsForTesting, equals(1));

      // Failing forceRefresh call triggers client recycle while vid1Future is STILL active
      final failResult =
          await service.getAudioStream('vidFailing2', forceRefresh: true);
      expect(failResult, isNull);
      expect(clients.length, equals(2));
      // Old client must remain OPEN until vid1Future releases its ref!
      expect(clients.first.trackingHttp.closed, isFalse);

      // Now unblock vidConcurrent1 — must succeed without HttpClientClosedException and then close retired client
      vid1Gate.complete();
      final vid1Stream = await vid1Future;
      expect(vid1Stream, isNotNull);
      expect(clients.first.trackingHttp.closed, isTrue);

      // Subsequent resolution uses the healthy new client cleanly
      final vid3Stream = await service.getAudioStream('vidHealthy3');
      expect(vid3Stream, isNotNull);
      expect(clients.last.trackingHttp.closed, isFalse);
    });
  });

  group('Phase 5 — iTunes HTTP 403 Cooldown, Cache & Deduplication', () {
    test(
        'HTTP 403 activates cooldown and skips flooding iTunes across artists/albums/songs',
        () async {
      final adapter = _RateLimitedAdapter(statusCode: 403);
      final dio = Dio()..httpClientAdapter = adapter;
      final itunes = ItunesMetadataService(dio: dio);

      expect(itunes.isRateLimited, isFalse);
      final albums = await itunes.searchAlbums('dude');
      expect(albums, isEmpty);
      expect(itunes.isRateLimited, isTrue);

      final callsAfter403 = adapter.requests;
      await itunes.searchSongs('dude');
      await itunes.searchArtists('dude');
      await itunes.getAlbumTracks('12345');
      expect(adapter.requests, equals(callsAfter403));
    });

    test('searchAlbums deduplicates identical concurrent requests', () async {
      final gate = Completer<void>();
      final adapter = _RateLimitedAdapter(
        statusCode: 200,
        payload: {'results': <dynamic>[], 'raw': '[]'},
        gate: gate,
      );
      final dio = Dio()..httpClientAdapter = adapter;
      final itunes = ItunesMetadataService(dio: dio);

      final f1 = itunes.searchAlbums('dude');
      final f2 = itunes.searchAlbums('dude');
      gate.complete();
      await Future.wait([f1, f2]);
      expect(adapter.requests, equals(1));
    });
  });

  group(
      'Phase 6B & Local Regression — Multilingual songs & LocalSearchService intact',
      () {
    test(
        'Global & multilingual songs (Brooklyn Baby, Munbe Vaa, Aathiram, Tum Hi Ho) + LocalSearchService behave normally',
        () {
      const queries = [
        ('Brooklyn Baby', 'Lana Del Rey', 'Brooklyn Baby'),
        ('Munbe Vaa', 'A.R. Rahman', 'Munbe Vaa (From "Sillunu Oru Kaadhal")'),
        ('Aathiram', 'Sushin Shyam', 'Aathiram (From "Scene")'),
        ('Tum Hi Ho', 'Arijit Singh', 'Tum Hi Ho (From "Aashiqui 2")'),
      ];
      for (final item in queries) {
        final v = _cleanedYt(
          id: item.$1.replaceAll(' ', '_'),
          rawTitle: '${item.$3} | ${item.$2}',
          rawChannel: 'Official Music',
          duration: '4:05',
          views: '50M views',
        );
        expect(QueryRelevanceEvaluator.isCandidateRelevant(v, query: item.$1),
            isTrue);
      }

      final localService = LocalSearchService();
      final localHits = localService.searchSongs(
        [
          const MediaSong(
            id: 'local_1',
            title: 'The Metro Proposal',
            artist: 'Sai Abhyankkar',
            album: 'Dude - Side A (Original Score)',
            duration: '2:42',
            durationMs: 162000,
            filePath: '/storage/emulated/0/Music/metro.mp3',
            artworkPath: '',
          ),
        ],
        'Dude',
      );
      expect(localHits.length, equals(1));
      expect(localHits.first.title, equals('The Metro Proposal'));
    });

    test(
        'Cancelled in-flight search is never joined by subsequent searchNow call',
        () async {
      final slowYt = _SlowCancelAwareYouTubeRepo();
      final itunes = _SlowItunesService();
      final repo = SearchRepository(
        youtubeRepository: slowYt,
        itunesMetadataService: itunes,
        musicBrainzService: _StubMusicBrainzService(),
        artistRepository: _StubArtistRepo(),
      );

      final token1 = CancelToken();
      final f1 = repo.searchYouTube(
        'Dude Tamil songs',
        cancelToken: token1,
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Simulate SearchNotifier.searchNow cancelling token1 before invoking searchYouTube
      token1.cancel('superseded');
      final token2 = CancelToken();
      final f2 = repo.searchYouTube(
        'Dude Tamil songs',
        cancelToken: token2,
      );

      final res2 = await f2;
      final res1 = await f1;
      expect(res1, isEmpty);
      expect(slowYt.searchCalls, equals(2));
      expect(res2, isNotEmpty);
      expect(res2.first.title, contains('Oorum Blood'));
    });
  });
}

class _SlowItunesService extends _StubItunesService {
  @override
  Future<List<ItunesSong>> searchSongs(String term,
      {int limit = 10,
      bool forceRefresh = false,
      CancelToken? cancelToken}) async {
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return const [
      ItunesSong(
        trackId: 10,
        trackName: 'Oorum Blood (From "Dude")',
        artistName: 'Sai Abhyankkar',
        collectionName: 'Dude',
        artworkUrl100: 'https://img/10.jpg',
        trackTimeMillis: 240000,
        releaseDate: '2025-10-01',
        primaryGenreName: 'Tamil',
        isrc: '',
      ),
    ];
  }
}

class _SlowCancelAwareYouTubeRepo extends _StubYouTubeRepo {
  int searchCalls = 0;

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    dynamic cancelToken,
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async {
    searchCalls++;
    await Future<void>.delayed(const Duration(milliseconds: 50));
    return [
      _cleanedYt(
        id: '4Bsc2uI_LsM',
        rawTitle: 'Oorum Blood | Dude | Sai Abhyankkar',
        rawChannel: 'Think Music India',
        duration: '4:00',
        views: '10M views',
      ),
    ];
  }
}
