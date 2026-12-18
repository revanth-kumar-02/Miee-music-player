import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';

import '../../artwork/data/artwork_match_validator.dart';
import '../../youtube/domain/youtube_metadata_cleaner.dart';
import '../../youtube/domain/youtube_model.dart';
import '../../onboarding/domain/artist_model.dart';
import '../../onboarding/data/artist_discovery_repository.dart';
import '../../../shared/models/track.dart';
import '../domain/itunes_song.dart';
import '../domain/metadata_match_result.dart';

/// Primary metadata service leveraging the Apple iTunes Search API
/// (`https://itunes.apple.com/search`) for canonical song titles, artists,
/// album collections, and high-resolution studio artwork.
///
/// Follows Miee's core architecture principle:
/// Separation of music metadata (Apple iTunes) from audio streaming (YouTube).
class ItunesMetadataService {
  static final ItunesMetadataService _instance =
      ItunesMetadataService._internal();
  factory ItunesMetadataService({Dio? dio}) {
    if (dio != null) {
      return ItunesMetadataService.withDio(dio);
    }
    return _instance;
  }

  ItunesMetadataService._internal()
      : _dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 6),
            receiveTimeout: const Duration(seconds: 6),
            headers: {
              'Accept': 'application/json',
              'User-Agent': 'MieeMusic/2.0 (Mobile; Audio)',
            },
          ),
        );

  ItunesMetadataService.withDio(Dio dio) : _dio = dio;

  final Dio _dio;

  /// Bounded LRU in-memory cache for raw iTunes search term queries.
  final Map<String, List<ItunesSong>> _termSearchCache = {};
  static const int _maxTermCache = 250;

  /// Bounded LRU in-memory cache for evaluated matching results.
  final Map<String, MetadataMatchResult> _matchCache = {};
  static const int _maxMatchCache = 600;

  /// Bounded LRU in-memory cache for album tracklists.
  final Map<String, List<ItunesSong>> _albumTracksCache = {};
  static const int _maxAlbumTracksCache = 100;

  /// Bounded LRU in-memory caches for artist & album searches.
  final Map<String, List<ArtistModel>> _artistSearchCache = {};
  final Map<String, List<ArtistAlbum>> _albumSearchCache = {};
  static const int _maxEntityCache = 100;

  /// In-flight request deduplication map for song searches.
  final Map<String, Future<List<ItunesSong>>> _inFlightSongSearches = {};

  /// In-flight request deduplication maps for artist and album searches.
  final Map<String, Future<List<ArtistModel>>> _inFlightArtistSearches = {};
  final Map<String, Future<List<ArtistAlbum>>> _inFlightAlbumSearches = {};

  /// In-flight request deduplication map for matching.
  final Map<String, Future<MetadataMatchResult>> _inFlightMatches = {};

  /// In-flight request deduplication map for album tracklists.
  final Map<String, Future<List<ItunesSong>>> _inFlightAlbumTracks = {};

  /// Short cooldown after Apple iTunes returns HTTP 403/429 rate limiting so
  /// concurrent/subsequent searches degrade cleanly without compounding blocks.
  DateTime? _rateLimitedUntil;
  static const Duration _rateLimitCooldown = Duration(seconds: 25);

  bool get isRateLimited =>
      _rateLimitedUntil != null && DateTime.now().isBefore(_rateLimitedUntil!);

  void noteRateLimited([Duration cooldown = _rateLimitCooldown]) {
    final until = DateTime.now().add(cooldown);
    if (_rateLimitedUntil == null || until.isAfter(_rateLimitedUntil!)) {
      _rateLimitedUntil = until;
    }
  }

  void _checkRateLimitError(Object error) {
    if (error is DioException) {
      final code = error.response?.statusCode;
      if (code == 403 || code == 429) {
        noteRateLimited();
        debugPrint(
            '[ItunesMetadataService] HTTP $code rate-limit detected; cooling down ${_rateLimitCooldown.inSeconds}s');
      }
    }
  }

  /// Version tags that indicate specialized audio recordings.
  static const List<String> _specializedVersionTags = [
    'remix',
    'live',
    'acoustic',
    'instrumental',
    'orchestral',
    'cover',
    'karaoke',
    'slowed',
    'reverb',
    'sped up',
    'deluxe',
    'unplugged',
    'reprise',
    'extended',
    'radio edit',
  ];

  /// Promotional / video fluff tags stripped before iTunes querying.
  static final RegExp _videoFluffPattern = RegExp(
    r'\b(official\s*(music)?\s*video|music\s*video|official\s*audio|official\s*lyric\s*video|lyric\s*video|lyrical\s*video|lyrical|lyrics|full\s*video\s*song|video\s*song|visualizer|mv|4k|hd|1080p|audio\s*track|audio\s*song|teaser|trailer|promo|video|audio)\b',
    caseSensitive: false,
  );

  /// Performs raw iTunes Search API query with parameters:
  /// `term`, `entity=song`, `media=music`, `limit`.
  Future<List<ItunesSong>> searchSongs(
    String term, {
    int limit = 10,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) return const [];
    final cleanTerm = term.trim();
    if (cleanTerm.isEmpty) return const [];

    final cacheKey = '${cleanTerm.toLowerCase()}_$limit';
    if (!forceRefresh && _termSearchCache.containsKey(cacheKey)) {
      return _termSearchCache[cacheKey]!;
    }

    if (!forceRefresh && _inFlightSongSearches.containsKey(cacheKey)) {
      final inFlight = _inFlightSongSearches[cacheKey]!;
      if (cancelToken == null) return await inFlight;
      return await Future.any([
        inFlight,
        cancelToken.whenCancel.then((_) => const <ItunesSong>[]),
      ]);
    }

    final future = _executeSearchSongs(cleanTerm, limit, cacheKey, cancelToken);
    _inFlightSongSearches[cacheKey] = future;
    try {
      final results = await future;
      return (cancelToken?.isCancelled ?? false) ? const [] : results;
    } finally {
      if (identical(_inFlightSongSearches[cacheKey], future)) {
        // ignore: unawaited_futures
        _inFlightSongSearches.remove(cacheKey);
      }
    }
  }

  Future<List<ItunesSong>> _executeSearchSongs(
    String cleanTerm,
    int limit,
    String cacheKey,
    CancelToken? cancelToken,
  ) async {
    if (isRateLimited || (cancelToken?.isCancelled ?? false)) return const [];
    try {
      final response = await _dio.get<dynamic>(
        'https://itunes.apple.com/search',
        queryParameters: {
          'term': cleanTerm,
          'entity': 'song',
          'media': 'music',
          'limit': limit,
        },
        cancelToken: cancelToken,
      );

      if (cancelToken?.isCancelled ?? false) return const [];

      if (response.statusCode == 403 || response.statusCode == 429) {
        noteRateLimited();
        return const [];
      }
      if (response.statusCode != 200 || response.data == null) {
        return const [];
      }

      final Map<String, dynamic> data;
      if (response.data is String) {
        data = jsonDecode(response.data as String) as Map<String, dynamic>;
      } else if (response.data is Map) {
        data = Map<String, dynamic>.from(response.data as Map);
      } else {
        return const [];
      }

      final rawResults = data['results'] as List<dynamic>? ?? const [];
      final songs = <ItunesSong>[];

      for (final item in rawResults) {
        if (item is Map) {
          final song = ItunesSong.fromJson(Map<String, dynamic>.from(item));
          if (song.trackId > 0 && song.trackName.isNotEmpty) {
            songs.add(song);
          }
        }
      }

      // Maintain cache capacity
      if (_termSearchCache.length >= _maxTermCache) {
        _termSearchCache.remove(_termSearchCache.keys.first);
      }
      if (!(cancelToken?.isCancelled ?? false)) {
        _termSearchCache[cacheKey] = songs;
      }

      return songs;
    } catch (e) {
      _checkRateLimitError(e);
      debugPrint(
          '[ItunesMetadataService] Search API error for "$cleanTerm": $e');
      return const [];
    }
  }

  /// Searches verified music artists on Apple iTunes catalogue (`entity=musicArtist&media=music`).
  Future<List<ArtistModel>> searchArtists(
    String term, {
    int limit = 10,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) return const [];
    final cleanTerm = term.trim();
    if (cleanTerm.isEmpty) return const [];

    final cacheKey = '${cleanTerm.toLowerCase()}_$limit';
    if (_artistSearchCache.containsKey(cacheKey)) {
      return _artistSearchCache[cacheKey]!;
    }
    if (_inFlightArtistSearches.containsKey(cacheKey)) {
      return await _inFlightArtistSearches[cacheKey]!;
    }
    if (isRateLimited) return const [];

    final future = () async {
      try {
        final response = await _dio.get<dynamic>(
          'https://itunes.apple.com/search',
          queryParameters: {
            'term': cleanTerm,
            'entity': 'musicArtist',
            'media': 'music',
            'limit': limit,
          },
          cancelToken: cancelToken,
        );

        if (cancelToken?.isCancelled ?? false) {
          return const <ArtistModel>[];
        }

        if (response.statusCode == 403 || response.statusCode == 429) {
          noteRateLimited();
          return const <ArtistModel>[];
        }
        if (response.statusCode != 200 || response.data == null) {
          return const <ArtistModel>[];
        }

        final Map<String, dynamic> data;
        if (response.data is String) {
          data = jsonDecode(response.data as String) as Map<String, dynamic>;
        } else if (response.data is Map) {
          data = Map<String, dynamic>.from(response.data as Map);
        } else {
          return const <ArtistModel>[];
        }

        final rawResults = data['results'] as List<dynamic>? ?? const [];
        final artists = <ArtistModel>[];

        for (final item in rawResults) {
          if (item is Map) {
            final wrapperType = item['wrapperType']?.toString().toLowerCase();
            final artistType = item['artistType']?.toString().toLowerCase();
            final name = (item['artistName'] ?? '').toString().trim();
            final artistId = (item['artistId'] ?? '').toString().trim();
            final genre = (item['primaryGenreName'] ?? '').toString().trim();

            if (name.isNotEmpty &&
                (wrapperType == 'artist' || artistType == 'artist')) {
              final curated = DeezerArtistRepository.findCuratedByName(name);
              final imageUrl = curated?.imageUrl ?? '';
              final fanCount = curated?.fanCount ?? 0;
              final languages = curated?.languages ??
                  (genre.isNotEmpty ? [genre] : const <String>[]);

              artists.add(
                ArtistModel(
                  id: 'itunes_$artistId',
                  name: name,
                  imageUrl: imageUrl,
                  fanCount: fanCount,
                  genres: genre.isNotEmpty ? [genre] : const [],
                  languages: languages,
                  provider: 'itunes',
                  entityType: artistType ?? wrapperType ?? 'Artist',
                  verified: curated != null,
                ),
              );
            }
          }
        }
        if (_artistSearchCache.length >= _maxEntityCache) {
          _artistSearchCache.remove(_artistSearchCache.keys.first);
        }
        if (!(cancelToken?.isCancelled ?? false)) {
          _artistSearchCache[cacheKey] = artists;
        }
        return artists;
      } catch (e) {
        _checkRateLimitError(e);
        debugPrint(
            '[ItunesMetadataService] searchArtists error for "$cleanTerm": $e');
        return const <ArtistModel>[];
      } finally {
        // ignore: unawaited_futures
        _inFlightArtistSearches.remove(cacheKey);
      }
    }();
    _inFlightArtistSearches[cacheKey] = future;
    return await future;
  }

  /// Searches verified music albums on Apple iTunes catalogue (`entity=album&media=music`).
  Future<List<ArtistAlbum>> searchAlbums(
    String term, {
    int limit = 10,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) return const [];
    final cleanTerm = term.trim();
    if (cleanTerm.isEmpty) return const [];

    final cacheKey = '${cleanTerm.toLowerCase()}_$limit';
    if (_albumSearchCache.containsKey(cacheKey)) {
      return _albumSearchCache[cacheKey]!;
    }
    if (_inFlightAlbumSearches.containsKey(cacheKey)) {
      return await _inFlightAlbumSearches[cacheKey]!;
    }
    if (isRateLimited) return const [];

    final future = () async {
      try {
        final response = await _dio.get<dynamic>(
          'https://itunes.apple.com/search',
          queryParameters: {
            'term': cleanTerm,
            'entity': 'album',
            'media': 'music',
            'limit': limit,
          },
          cancelToken: cancelToken,
        );

        if (cancelToken?.isCancelled ?? false) {
          return const <ArtistAlbum>[];
        }

        if (response.statusCode == 403 || response.statusCode == 429) {
          noteRateLimited();
          return const <ArtistAlbum>[];
        }
        if (response.statusCode != 200 || response.data == null) {
          return const <ArtistAlbum>[];
        }

        final Map<String, dynamic> data;
        if (response.data is String) {
          data = jsonDecode(response.data as String) as Map<String, dynamic>;
        } else if (response.data is Map) {
          data = Map<String, dynamic>.from(response.data as Map);
        } else {
          return const <ArtistAlbum>[];
        }

        final rawResults = data['results'] as List<dynamic>? ?? const [];
        final albums = <ArtistAlbum>[];

        for (final item in rawResults) {
          if (item is Map) {
            final collectionId = (item['collectionId'] ?? '').toString();
            final collectionName =
                (item['collectionName'] ?? '').toString().trim();
            final artistName = (item['artistName'] ?? '').toString().trim();
            final artwork100 =
                (item['artworkUrl100'] ?? item['artworkUrl60'] ?? '')
                    .toString();
            final highResCover = artwork100.isNotEmpty
                ? artwork100
                    .replaceAll('100x100bb', '600x600bb')
                    .replaceAll('60x60bb', '600x600bb')
                : '';
            final releaseDate = (item['releaseDate'] ?? '').toString();
            final trackCount = (item['trackCount'] as int?) ?? 0;

            if (collectionId.isNotEmpty && collectionName.isNotEmpty) {
              albums.add(
                ArtistAlbum(
                  id: 'itunes_$collectionId',
                  title: collectionName,
                  coverUrl: highResCover,
                  releaseDate: releaseDate,
                  trackCount: trackCount,
                  artistName: artistName,
                ),
              );
            }
          }
        }
        if (_albumSearchCache.length >= _maxEntityCache) {
          _albumSearchCache.remove(_albumSearchCache.keys.first);
        }
        if (!(cancelToken?.isCancelled ?? false)) {
          _albumSearchCache[cacheKey] = albums;
        }
        return albums;
      } catch (e) {
        _checkRateLimitError(e);
        debugPrint(
            '[ItunesMetadataService] searchAlbums error for "$cleanTerm": $e');
        return const <ArtistAlbum>[];
      } finally {
        // ignore: unawaited_futures
        _inFlightAlbumSearches.remove(cacheKey);
      }
    }();
    _inFlightAlbumSearches[cacheKey] = future;
    return await future;
  }

  /// Fetches verified tracks for an album/collection from Apple iTunes catalogue
  /// using the lookup endpoint (`https://itunes.apple.com/lookup?id={collectionId}&entity=song`).
  Future<List<ItunesSong>> getAlbumTracks(String collectionId,
      {CancelToken? cancelToken}) async {
    if (cancelToken?.isCancelled ?? false) return const [];
    final cleanId = collectionId.trim().replaceAll(RegExp(r'[^0-9]'), '');
    if (cleanId.isEmpty) return const [];

    if (_albumTracksCache.containsKey(cleanId)) {
      return _albumTracksCache[cleanId]!;
    }

    if (_inFlightAlbumTracks.containsKey(cleanId)) {
      final inFlight = _inFlightAlbumTracks[cleanId]!;
      if (cancelToken == null) return await inFlight;
      return await Future.any([
        inFlight,
        cancelToken.whenCancel.then((_) => const <ItunesSong>[]),
      ]);
    }

    late final Future<List<ItunesSong>> future;
    future = _fetchAlbumTracksInternal(cleanId, cancelToken).whenComplete(() {
      if (identical(_inFlightAlbumTracks[cleanId], future)) {
        _inFlightAlbumTracks.remove(cleanId);
      }
    });

    _inFlightAlbumTracks[cleanId] = future;
    final results = await future;
    if (cancelToken?.isCancelled ?? false) return const [];

    if (_albumTracksCache.length >= _maxAlbumTracksCache) {
      _albumTracksCache.remove(_albumTracksCache.keys.first);
    }
    if (!(cancelToken?.isCancelled ?? false)) {
      _albumTracksCache[cleanId] = results;
    }

    return results;
  }

  Future<List<ItunesSong>> _fetchAlbumTracksInternal(
      String collectionId, CancelToken? cancelToken) async {
    if (isRateLimited || (cancelToken?.isCancelled ?? false)) return const [];
    try {
      final response = await _dio.get<dynamic>(
        'https://itunes.apple.com/lookup',
        queryParameters: {
          'id': collectionId,
          'entity': 'song',
        },
        cancelToken: cancelToken,
      );

      if (cancelToken?.isCancelled ?? false) return const [];

      if (response.statusCode == 403 || response.statusCode == 429) {
        noteRateLimited();
        return const [];
      }
      if (response.statusCode != 200 || response.data == null) {
        return const [];
      }

      final Map<String, dynamic> data;
      if (response.data is String) {
        data = jsonDecode(response.data as String) as Map<String, dynamic>;
      } else if (response.data is Map) {
        data = Map<String, dynamic>.from(response.data as Map);
      } else {
        return const [];
      }

      final rawResults = data['results'] as List<dynamic>? ?? const [];
      final songs = <ItunesSong>[];
      final seenTrackIds = <int>{};

      for (final item in rawResults) {
        if (item is Map) {
          final wrapperType = item['wrapperType']?.toString().toLowerCase();
          if (wrapperType == 'track') {
            final song = ItunesSong.fromJson(Map<String, dynamic>.from(item));
            if (song.trackId > 0 && song.trackName.isNotEmpty) {
              if (seenTrackIds.add(song.trackId)) {
                songs.add(song);
              }
            }
          }
        }
      }

      return songs;
    } catch (e) {
      _checkRateLimitError(e);
      debugPrint(
          '[ItunesMetadataService] getAlbumTracks error for "$collectionId": $e');
      return const [];
    }
  }

  /// Evaluates and matches a song candidate against iTunes catalogue entries
  /// using normalized title, artist, album, duration, and version guards.
  Future<MetadataMatchResult> matchCandidate({
    required String rawTitle,
    required String rawArtist,
    String? durationStr,
    String? album,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      return MetadataMatchResult.noMatch('Metadata lookup cancelled');
    }
    final cacheKey =
        _buildMatchCacheKey(rawTitle, rawArtist, durationStr, album);
    if (!forceRefresh && _matchCache.containsKey(cacheKey)) {
      return _matchCache[cacheKey]!;
    }

    if (!forceRefresh && _inFlightMatches.containsKey(cacheKey)) {
      final inFlight = _inFlightMatches[cacheKey]!;
      if (cancelToken == null) return inFlight;
      return await Future.any([
        inFlight,
        cancelToken.whenCancel.then(
          (_) => MetadataMatchResult.noMatch('Metadata lookup cancelled'),
        ),
      ]);
    }

    late final Future<MetadataMatchResult> future;
    future = _evaluateMatchInternal(
      rawTitle: rawTitle,
      rawArtist: rawArtist,
      durationStr: durationStr,
      album: album,
      forceRefresh: forceRefresh,
      cancelToken: cancelToken,
    ).whenComplete(() {
      if (identical(_inFlightMatches[cacheKey], future)) {
        _inFlightMatches.remove(cacheKey);
      }
    });

    _inFlightMatches[cacheKey] = future;
    final result = await future;

    if (cancelToken?.isCancelled ?? false) {
      return MetadataMatchResult.noMatch('Metadata lookup cancelled');
    }

    if (_matchCache.length >= _maxMatchCache) {
      _matchCache.remove(_matchCache.keys.first);
    }
    _matchCache[cacheKey] = result;

    return result;
  }

  Future<MetadataMatchResult> _evaluateMatchInternal({
    required String rawTitle,
    required String rawArtist,
    String? durationStr,
    String? album,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    // 1. Initial cleanup using universal YouTube metadata cleaner
    final cleaned = YouTubeMetadataCleaner.clean(
      rawTitle: rawTitle,
      rawChannel: rawArtist,
    );

    // 2. Strip video-specific fluff words from search query
    String queryTitle = cleaned.title.replaceAll(_videoFluffPattern, ' ');
    // Strip language tags from search query title (e.g. [Tamil] or (Tamil))
    queryTitle = queryTitle.replaceAll(
      RegExp(
          r'\s*[\(\[]\s*(tamil|telugu|hindi|kannada|malayalam|english|punjabi)\s*[\)\]]',
          caseSensitive: false),
      ' ',
    );
    queryTitle = queryTitle.replaceAll(RegExp(r'\s+'), ' ').trim();

    String queryArtist = cleaned.artist.replaceAll(_videoFluffPattern, ' ');
    queryArtist = queryArtist.replaceAll(RegExp(r'\s+'), ' ').trim();

    // Primary artist decomposition
    final primaryArtist = queryArtist
            .split(RegExp(r'\s*(?:,|&|\band\b|\bfeat\.?\b|\bft\.?\b|\/)\s*',
                caseSensitive: false))
            .firstOrNull
            ?.trim() ??
        queryArtist;

    // 3. Formulate search term
    String primaryTerm;
    if (queryArtist.isNotEmpty &&
        !queryArtist.toLowerCase().contains('unknown') &&
        !queryArtist.toLowerCase().contains('various')) {
      primaryTerm = '$queryTitle $queryArtist';
    } else {
      primaryTerm = queryTitle;
    }

    // 4. Query iTunes
    if (cancelToken?.isCancelled ?? false) {
      return MetadataMatchResult.noMatch('Metadata lookup cancelled');
    }
    var candidates = await searchSongs(primaryTerm,
        limit: 8, forceRefresh: forceRefresh, cancelToken: cancelToken);

    // If no candidates, try title + primary artist
    if (candidates.isEmpty &&
        primaryArtist.isNotEmpty &&
        primaryArtist != queryArtist) {
      candidates = await searchSongs('$queryTitle $primaryArtist',
          limit: 8, forceRefresh: forceRefresh, cancelToken: cancelToken);
    }

    // If still no candidates, try clean title alone
    if (candidates.isEmpty && queryTitle.isNotEmpty) {
      candidates = await searchSongs(queryTitle,
          limit: 6, forceRefresh: forceRefresh, cancelToken: cancelToken);
    }

    if (candidates.isEmpty) {
      return MetadataMatchResult.noMatch(
          'No candidates found in iTunes catalogue');
    }

    // 5. Evaluate candidates against confidence criteria
    final int? targetDurationMs = _parseDurationToMs(durationStr);

    ItunesSong? bestSong;
    double highestScore = 0.0;
    String? bestDiagnostic;

    for (final candidate in candidates) {
      final scoreData = _scoreCandidate(
        queryTitle: queryTitle.isNotEmpty ? queryTitle : cleaned.title,
        queryArtist: queryArtist.isNotEmpty ? queryArtist : cleaned.artist,
        queryAlbum: album,
        targetDurationMs: targetDurationMs,
        candidate: candidate,
      );

      if (scoreData.score > highestScore) {
        highestScore = scoreData.score;
        bestSong = candidate;
        bestDiagnostic = scoreData.reason;
      }
    }

    // Strict confidence threshold: >= 0.80
    if (highestScore >= 0.80 && bestSong != null) {
      return MetadataMatchResult(
        isConfident: true,
        confidence: highestScore,
        itunesSong: bestSong,
        diagnosticReason: bestDiagnostic ?? 'Confident studio metadata match',
      );
    }

    return MetadataMatchResult.unconfident(
      confidence: highestScore,
      candidate: bestSong,
      reason: bestDiagnostic ??
          'Top candidate score (${highestScore.toStringAsFixed(2)}) fell below threshold 0.80',
    );
  }

  ({double score, String reason}) _scoreCandidate({
    required String queryTitle,
    required String queryArtist,
    String? queryAlbum,
    int? targetDurationMs,
    required ItunesSong candidate,
  }) {
    // 1. Version Compatibility Guard
    // If query has "remix" and candidate does not, or vice-versa, reject completely
    if (!_areVersionsCompatible(queryTitle, candidate.trackName)) {
      return (
        score: 0.0,
        reason: 'Incompatible version: remix/live/acoustic mismatch'
      );
    }

    final normQueryTitle = ArtworkMatchValidator.normalize(queryTitle);
    final normCandTitle = ArtworkMatchValidator.normalize(candidate.trackName);
    final normQueryArtist = ArtworkMatchValidator.normalize(queryArtist);
    final normCandArtist =
        ArtworkMatchValidator.normalize(candidate.artistName);

    // 2. Title Similarity
    final titleSim = _calculateSimilarity(normQueryTitle, normCandTitle);
    if (titleSim < 0.65) {
      return (
        score: 0.0,
        reason: 'Title similarity too low (${titleSim.toStringAsFixed(2)})'
      );
    }

    // 3. Artist Matching
    final missingArtist = ArtworkMatchValidator.isMissingArtist(queryArtist);
    final artistSim =
        _calculateArtistSimilarity(normQueryArtist, normCandArtist);
    if (!missingArtist && artistSim < 0.60) {
      // Check if candidate artist appears in the query title (common in movie/soundtrack tracks)
      final candInTitle = normQueryTitle.contains(normCandArtist) ||
          normCandArtist
              .split(' ')
              .any((t) => t.length > 3 && normQueryTitle.contains(t));
      if (!candInTitle) {
        return (
          score: 0.0,
          reason: 'Artist mismatch ("$normQueryArtist" vs "$normCandArtist")'
        );
      }
    }
    if (missingArtist && titleSim < 0.85) {
      return (
        score: 0.0,
        reason:
            'Missing artist requires high title similarity (${titleSim.toStringAsFixed(2)})'
      );
    }

    // 4. Duration Check
    double durationMultiplier = 1.0;
    if (targetDurationMs != null && candidate.trackTimeMillis != null) {
      final diffSeconds =
          (targetDurationMs - candidate.trackTimeMillis!).abs() / 1000;
      if (diffSeconds > 40) {
        // Discrepancy greater than 40s strongly suggests an extended video, medley or different version
        return (
          score: 0.0,
          reason:
              'Duration discrepancy exceeds 40s (${diffSeconds.toStringAsFixed(0)}s)'
        );
      } else if (diffSeconds > 15) {
        durationMultiplier = 0.85;
      }
    }

    // 5. Album Boost
    double albumBoost = 0.0;
    if (queryAlbum != null &&
        queryAlbum.isNotEmpty &&
        candidate.collectionName != null &&
        candidate.collectionName!.isNotEmpty) {
      final albumSim = _calculateSimilarity(
        ArtworkMatchValidator.normalize(queryAlbum),
        ArtworkMatchValidator.normalize(candidate.collectionName!),
      );
      if (albumSim > 0.75) {
        albumBoost = 0.08;
      }
    }

    // Final weighted score
    final effectiveArtistSim = artistSim > 0.60 ? artistSim : 0.75;
    double rawScore =
        (titleSim * 0.60) + (effectiveArtistSim * 0.40) + albumBoost;
    rawScore = (rawScore * durationMultiplier).clamp(0.0, 1.0);

    return (
      score: rawScore,
      reason:
          'Title: ${titleSim.toStringAsFixed(2)}, Artist: ${effectiveArtistSim.toStringAsFixed(2)}',
    );
  }

  /// Matches a [YouTubeVideo] result and returns enriched metadata.
  Future<MetadataMatchResult> matchYouTubeVideo(YouTubeVideo video,
      {CancelToken? cancelToken}) {
    return matchCandidate(
      rawTitle: video.rawTitle ?? video.title,
      rawArtist: video.rawChannelTitle ?? video.channelTitle,
      durationStr: video.duration,
      cancelToken: cancelToken,
    );
  }

  /// Enriches a single [YouTubeVideo] with canonical iTunes metadata if confidently matched.
  Future<YouTubeVideo> enrichYouTubeVideo(YouTubeVideo video,
      {CancelToken? cancelToken}) async {
    try {
      if (cancelToken?.isCancelled ?? false) return video;
      final match = await matchYouTubeVideo(video, cancelToken: cancelToken);
      if (cancelToken?.isCancelled ?? false) return video;
      if (match.isConfident && match.itunesSong != null) {
        final song = match.itunesSong!;
        return video.copyWith(
          canonicalTitle: _nonEmptyValue(video.canonicalTitle) ??
              _nonEmptyValue(song.trackName),
          canonicalArtist: _nonEmptyValue(video.canonicalArtist) ??
              _nonEmptyValue(song.artistName),
          albumName: _nonEmptyValue(video.albumName) ??
              _nonEmptyValue(song.collectionName),
          highResArtworkUrl: _nonEmptyValue(video.highResArtworkUrl) ??
              _nonEmptyValue(song.highResArtworkUrl),
          metadataProvider: 'itunes',
          metadataIdentifier: song.trackId.toString(),
        );
      }
    } catch (e) {
      debugPrint(
          '[ItunesMetadataService] Enrichment error for "${video.title}": $e');
    }
    return video;
  }

  /// Concurrently enriches a list of [YouTubeVideo] results with controlled parallelism.
  Future<List<YouTubeVideo>> enrichYouTubeResults(
    List<YouTubeVideo> videos, {
    int maxConcurrent = 5,
    CancelToken? cancelToken,
  }) async {
    if (videos.isEmpty || (cancelToken?.isCancelled ?? false)) return videos;

    final enriched = List<YouTubeVideo>.from(videos);
    final chunks = <List<int>>[];
    for (int i = 0; i < videos.length; i += maxConcurrent) {
      final end = (i + maxConcurrent < videos.length)
          ? i + maxConcurrent
          : videos.length;
      chunks.add(List.generate(end - i, (index) => i + index));
    }

    for (final chunk in chunks) {
      await Future.wait(
        chunk.map((idx) async {
          if (!(cancelToken?.isCancelled ?? false)) {
            enriched[idx] = await enrichYouTubeVideo(
              videos[idx],
              cancelToken: cancelToken,
            );
          }
        }),
      );
    }

    return cancelToken?.isCancelled ?? false ? videos : enriched;
  }

  static String? _nonEmptyValue(String? value) =>
      value == null || value.trim().isEmpty ? null : value;

  /// Enriches an existing [Track] with iTunes canonical metadata if confidently matched.
  Future<Track> enrichTrack(Track track) async {
    // If track already has iTunes metadata, return unchanged
    if (track.metadataProvider == 'itunes' &&
        track.albumName != null &&
        track.albumArtworkUrl != null) {
      return track;
    }

    try {
      final match = await matchCandidate(
        rawTitle: track.rawTitle ?? track.title,
        rawArtist: track.rawArtist ?? track.artist,
        durationStr: track.duration,
        album: track.albumName,
      );

      if (match.isConfident && match.itunesSong != null) {
        final song = match.itunesSong!;
        return track.copyWith(
          title: song.trackName,
          artist: song.artistName,
          albumName: song.collectionName,
          albumArtworkUrl:
              song.highResArtworkUrl.isNotEmpty ? song.highResArtworkUrl : null,
          imageUrl: song.highResArtworkUrl.isNotEmpty
              ? song.highResArtworkUrl
              : track.imageUrl,
          metadataProvider: 'itunes',
          metadataIdentifier: song.trackId.toString(),
          artworkSource: 'itunes',
          artworkMatchConfidence: match.confidence,
          sourceProvider:
              track.sourceProvider ?? (track.isYoutube ? 'youtube' : 'local'),
          sourceId: track.sourceId ??
              (track.isYoutube ? track.id.replaceFirst('youtube_', '') : null),
        );
      }
    } catch (_) {}

    return track;
  }

  bool _areVersionsCompatible(String queryTitle, String candidateTitle) {
    final qLower = queryTitle.toLowerCase();
    final cLower = candidateTitle.toLowerCase();

    for (final tag in _specializedVersionTags) {
      final pattern = RegExp(
        '(^|[^\\p{L}\\p{N}])${RegExp.escape(tag)}([^\\p{L}\\p{N}]|\$)',
        unicode: true,
      );
      final qHas = pattern.hasMatch(qLower);
      final cHas = pattern.hasMatch(cLower);
      if (qHas != cHas) {
        return false;
      }
    }
    return true;
  }

  bool _matchTokens(Set<String> setA, Set<String> setB) {
    if (setA.isEmpty || setB.isEmpty) return false;
    if (setA.containsAll(setB) || setB.containsAll(setA)) return true;
    final intersection = setA.intersection(setB).length;
    final union = setA.union(setB).length;
    return union > 0 && (intersection / union) >= 0.50;
  }

  double _calculateArtistSimilarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;

    final tokensA = a.split(' ').where((t) => t.length > 1).toSet();
    final tokensB = b.split(' ').where((t) => t.length > 1).toSet();

    if (_matchTokens(tokensA, tokensB)) return 0.95;

    // Check composite artist decomposition (e.g. "Sai Abhyankkar, Tippu & Arun Srinivasan" vs "Sai Abhyankkar & Rokesh")
    final primaryA = a
            .split(RegExp(r'\s*(?:,|&|\band\b|\bfeat\.?\b|\bft\.?\b|\/)\s*'))
            .firstOrNull
            ?.trim() ??
        a;
    final primaryB = b
            .split(RegExp(r'\s*(?:,|&|\band\b|\bfeat\.?\b|\bft\.?\b|\/)\s*'))
            .firstOrNull
            ?.trim() ??
        b;
    if (primaryA.isNotEmpty && primaryB.isNotEmpty && primaryA == primaryB) {
      return 0.90;
    }

    return _calculateSimilarity(a, b);
  }

  double _calculateSimilarity(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;

    final tokensA = a.split(' ').where((t) => t.isNotEmpty).toSet();
    final tokensB = b.split(' ').where((t) => t.isNotEmpty).toSet();

    final intersection = tokensA.intersection(tokensB).length;
    final union = tokensA.union(tokensB).length;
    final jaccard = union == 0 ? 0.0 : intersection / union;

    final maxLen = a.length > b.length ? a.length : b.length;
    final lev = _levenshtein(a, b);
    final levSim = maxLen == 0 ? 1.0 : 1.0 - (lev / maxLen);

    return (jaccard * 0.4) + (levSim * 0.6);
  }

  int _levenshtein(String s, String t) {
    if (s == t) return 0;
    if (s.isEmpty) return t.length;
    if (t.isEmpty) return s.length;

    List<int> v0 = List<int>.filled(t.length + 1, 0);
    List<int> v1 = List<int>.filled(t.length + 1, 0);

    for (int i = 0; i < v0.length; i++) {
      v0[i] = i;
    }

    for (int i = 0; i < s.length; i++) {
      v1[0] = i + 1;
      for (int j = 0; j < t.length; j++) {
        final cost = (s.codeUnitAt(i) == t.codeUnitAt(j)) ? 0 : 1;
        final a = v1[j] + 1;
        final b = v0[j + 1] + 1;
        final c = v0[j] + cost;
        v1[j + 1] = a < b ? (a < c ? a : c) : (b < c ? b : c);
      }
      for (int j = 0; j < v0.length; j++) {
        v0[j] = v1[j];
      }
    }

    return v1[t.length];
  }

  int? _parseDurationToMs(String? duration) {
    if (duration == null || duration.trim().isEmpty) return null;
    final parts = duration.trim().split(':');
    if (parts.length == 2) {
      final mins = int.tryParse(parts[0]) ?? 0;
      final secs = int.tryParse(parts[1]) ?? 0;
      return ((mins * 60) + secs) * 1000;
    } else if (parts.length == 3) {
      final hrs = int.tryParse(parts[0]) ?? 0;
      final mins = int.tryParse(parts[1]) ?? 0;
      final secs = int.tryParse(parts[2]) ?? 0;
      return ((hrs * 3600) + (mins * 60) + secs) * 1000;
    }
    return null;
  }

  String _buildMatchCacheKey(
      String title, String artist, String? duration, String? album) {
    return '${title.trim().toLowerCase()}_${artist.trim().toLowerCase()}_${duration ?? ''}_${album ?? ''}';
  }

  /// Clears in-memory caches.
  void clearCache() {
    _termSearchCache.clear();
    _matchCache.clear();
    _albumTracksCache.clear();
    _artistSearchCache.clear();
    _albumSearchCache.clear();
    _rateLimitedUntil = null;
  }
}
