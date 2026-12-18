import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';

import '../domain/musicbrainz_models.dart';
import 'musicbrainz_rate_limiter.dart';
import '../../onboarding/domain/artist_model.dart';
import '../../onboarding/data/artist_discovery_repository.dart';

/// Primary metadata service leveraging the open-source, non-commercial
/// MusicBrainz Web Service v2 API (`https://musicbrainz.org/ws/2/`) and
/// Cover Art Archive (`https://coverartarchive.org/`).
///
/// Features:
/// - Enforces strict 1 req/sec rate limiting via [MusicBrainzRateLimiter].
/// - Descriptive User-Agent header with application name, version, and maintainer contact.
/// - Bounded LRU in-memory caching with TTL expiration.
/// - In-flight query deduplication.
/// - Shared circuit breaker for provider 503s and network timeouts.
class MusicBrainzService {
  static final MusicBrainzService _instance = MusicBrainzService._internal();
  factory MusicBrainzService({Dio? dio, MusicBrainzRateLimiter? rateLimiter}) {
    if (dio != null || rateLimiter != null) {
      return MusicBrainzService.withClient(
        dio ?? Dio(),
        rateLimiter ?? MusicBrainzRateLimiter(),
      );
    }
    return _instance;
  }

  MusicBrainzService._internal()
      : _dio = Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 5),
            receiveTimeout: const Duration(seconds: 5),
            headers: {
              'Accept': 'application/json',
              'User-Agent': 'Miee/3.0.0 ( support@mieemusic.app )',
            },
            followRedirects: true,
            maxRedirects: 5,
          ),
        ),
        _rateLimiter = MusicBrainzRateLimiter(),
        _failureThreshold = 2,
        _circuitCooldown = const Duration(seconds: 35),
        _now = DateTime.now;

  @visibleForTesting
  MusicBrainzService.withClient(Dio dio, MusicBrainzRateLimiter rateLimiter)
      : _dio = dio,
        _rateLimiter = rateLimiter,
        _failureThreshold = 2,
        _circuitCooldown = const Duration(seconds: 35),
        _now = DateTime.now;

  @visibleForTesting
  MusicBrainzService.withTestOptions(
    Dio dio,
    MusicBrainzRateLimiter rateLimiter, {
    int failureThreshold = 2,
    Duration circuitCooldown = const Duration(seconds: 35),
    DateTime Function()? now,
  })  : _dio = dio,
        _rateLimiter = rateLimiter,
        _failureThreshold = failureThreshold,
        _circuitCooldown = circuitCooldown,
        _now = now ?? DateTime.now;

  final Dio _dio;
  final MusicBrainzRateLimiter _rateLimiter;
  final int _failureThreshold;
  final Duration _circuitCooldown;
  final DateTime Function() _now;
  int _consecutiveProviderFailures = 0;
  DateTime? _circuitOpenUntil;
  bool _halfOpenProbeInFlight = false;

  @visibleForTesting
  int get consecutiveProviderFailures => _consecutiveProviderFailures;

  @visibleForTesting
  bool get isCircuitOpen =>
      _circuitOpenUntil != null && _now().isBefore(_circuitOpenUntil!);

  @visibleForTesting
  bool get isHalfOpenProbeInFlight => _halfOpenProbeInFlight;

  /// Bounded LRU in-memory cache for recording searches.
  final Map<String, _CachedEntry<List<MusicBrainzRecording>>> _recordingCache =
      {};
  static const int _maxRecordingCache = 250;
  static const Duration _recordingTtl = Duration(minutes: 15);

  /// Bounded LRU in-memory cache for artist searches.
  final Map<String, _CachedEntry<List<MusicBrainzArtist>>> _artistCache = {};
  static const int _maxArtistCache = 150;
  static const Duration _artistTtl = Duration(minutes: 20);

  /// Bounded LRU in-memory cache for resolved Cover Art Archive URLs.
  final Map<String, String> _coverArtCache = {};
  static const int _maxCoverCache = 500;

  /// In-flight request deduplication map.
  final Map<String, Future<List<MusicBrainzRecording>>> _inFlightRecordings =
      {};
  final Map<String, Future<List<MusicBrainzArtist>>> _inFlightArtists = {};

  /// Searches MusicBrainz for recordings matching [query] using the Lucene query syntax.
  Future<List<MusicBrainzRecording>> searchRecordings(
    String query, {
    int limit = 10,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) return const [];
    final clean = _sanitizeQuery(query);
    if (clean.isEmpty) return const [];

    final cacheKey = '${clean.toLowerCase()}_$limit';
    if (!forceRefresh && _recordingCache.containsKey(cacheKey)) {
      final entry = _recordingCache[cacheKey]!;
      if (!entry.isExpired(_recordingTtl)) {
        return entry.data;
      }
      _recordingCache.remove(cacheKey);
    }

    if (!forceRefresh && _inFlightRecordings.containsKey(cacheKey)) {
      final inFlight = _inFlightRecordings[cacheKey]!;
      if (cancelToken == null) return await inFlight;
      return await Future.any([
        inFlight,
        cancelToken.whenCancel.then((_) => const <MusicBrainzRecording>[]),
      ]);
    }

    late final Future<List<MusicBrainzRecording>> future;
    future =
        _executeRecordingSearch(clean, limit, cancelToken).whenComplete(() {
      if (identical(_inFlightRecordings[cacheKey], future)) {
        _inFlightRecordings.remove(cacheKey);
      }
    });

    _inFlightRecordings[cacheKey] = future;
    final results = await future;

    if ((cancelToken?.isCancelled ?? false)) return const [];
    if (results.isNotEmpty) {
      if (_recordingCache.length >= _maxRecordingCache) {
        _recordingCache.remove(_recordingCache.keys.first);
      }
      _recordingCache[cacheKey] = _CachedEntry(results, DateTime.now());
    }

    return results;
  }

  Future<List<MusicBrainzRecording>> _executeRecordingSearch(
    String clean,
    int limit,
    CancelToken? cancelToken,
  ) async {
    try {
      final response = await _providerGet(
        'recording',
        {
          'query': _buildLuceneRecordingQuery(clean),
          'fmt': 'json',
          'limit': limit,
        },
        cancelToken,
      );
      if (response == null || response.data == null) return const [];

      final Map<String, dynamic> data;
      if (response.data is String) {
        data = jsonDecode(response.data as String) as Map<String, dynamic>;
      } else if (response.data is Map) {
        data = Map<String, dynamic>.from(response.data as Map);
      } else {
        return const [];
      }

      final rawRecordings = data['recordings'] as List<dynamic>? ?? const [];
      final recordings = <MusicBrainzRecording>[];
      for (final item in rawRecordings) {
        if (item is Map) {
          final recording =
              MusicBrainzRecording.fromJson(Map<String, dynamic>.from(item));
          if (recording.mbid.isNotEmpty && recording.title.isNotEmpty) {
            recordings.add(recording);
          }
        }
      }
      return _rankRecordings(recordings, clean);
    } catch (error) {
      debugPrint(
          '[MusicBrainzService] Recording search error for "$clean": $error');
      return const [];
    }
  }

  /// Searches MusicBrainz for artist entities matching [query].
  Future<List<MusicBrainzArtist>> searchArtists(
    String query, {
    int limit = 10,
    bool forceRefresh = false,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) return const [];
    final clean = _sanitizeQuery(query);
    if (clean.isEmpty) return const [];

    final cacheKey = '${clean.toLowerCase()}_$limit';
    if (!forceRefresh && _artistCache.containsKey(cacheKey)) {
      final entry = _artistCache[cacheKey]!;
      if (!entry.isExpired(_artistTtl)) {
        return entry.data;
      }
      _artistCache.remove(cacheKey);
    }

    if (!forceRefresh && _inFlightArtists.containsKey(cacheKey)) {
      final inFlight = _inFlightArtists[cacheKey]!;
      if (cancelToken == null) return await inFlight;
      return await Future.any([
        inFlight,
        cancelToken.whenCancel.then((_) => const <MusicBrainzArtist>[]),
      ]);
    }

    late final Future<List<MusicBrainzArtist>> future;
    future = _executeArtistSearch(clean, limit, cancelToken).whenComplete(() {
      if (identical(_inFlightArtists[cacheKey], future)) {
        _inFlightArtists.remove(cacheKey);
      }
    });

    _inFlightArtists[cacheKey] = future;
    final results = await future;

    if ((cancelToken?.isCancelled ?? false)) return const [];
    if (results.isNotEmpty) {
      if (_artistCache.length >= _maxArtistCache) {
        _artistCache.remove(_artistCache.keys.first);
      }
      _artistCache[cacheKey] = _CachedEntry(results, DateTime.now());
    }

    return results;
  }

  Future<List<MusicBrainzArtist>> _executeArtistSearch(
    String clean,
    int limit,
    CancelToken? cancelToken,
  ) async {
    try {
      final response = await _providerGet(
        'artist',
        {
          'query': 'artist:"$clean"^3 OR artist:$clean',
          'fmt': 'json',
          'limit': limit,
        },
        cancelToken,
      );
      if (response == null || response.data == null) return const [];

      final Map<String, dynamic> data = response.data is String
          ? jsonDecode(response.data as String) as Map<String, dynamic>
          : Map<String, dynamic>.from(response.data as Map);
      final rawArtists = data['artists'] as List<dynamic>? ?? const [];
      final artists = <MusicBrainzArtist>[];
      for (final item in rawArtists) {
        if (item is Map) {
          final artist =
              MusicBrainzArtist.fromJson(Map<String, dynamic>.from(item));
          if (artist.mbid.isNotEmpty && artist.name.isNotEmpty) {
            artists.add(artist);
          }
        }
      }
      return artists;
    } catch (error) {
      debugPrint(
          '[MusicBrainzService] Artist search error for "$clean": $error');
      return const [];
    }
  }

  /// Converts MusicBrainz artists to Miee's core [ArtistModel], enriching with curated portraits.
  Future<List<ArtistModel>> searchArtistsAsArtistModels(String query,
      {int limit = 10, CancelToken? cancelToken}) async {
    final mbArtists =
        await searchArtists(query, limit: limit, cancelToken: cancelToken);
    final models = <ArtistModel>[];
    final cleanQuery = query.trim().toLowerCase();

    for (final a in mbArtists) {
      final curated = DeezerArtistRepository.findCuratedByName(a.name);
      final isExactName = a.name.trim().toLowerCase() == cleanQuery;

      // Filter out low-confidence Lucene hits and non-musical character entities
      if (curated == null) {
        if (a.type?.toLowerCase() == 'character') continue;
        if (a.score < 70 && !isExactName) continue;
      }

      final imageUrl = curated?.imageUrl ?? '';
      // Never fabricate fanCount from Lucene match score (e.g. score * 100 -> "10K fans")
      final fanCount =
          curated != null && curated.fanCount > 0 ? curated.fanCount : 0;
      final languages = curated?.languages ?? const <String>[];

      models.add(
        ArtistModel(
          id: 'mb_${a.mbid}',
          name: a.name,
          imageUrl: imageUrl,
          fanCount: fanCount,
          genres: a.genres,
          languages: languages,
          bio: a.disambiguation,
          provider: 'musicbrainz',
          entityType: a.type ?? 'Artist',
          country: a.country,
          verified: curated != null,
        ),
      );
    }

    return models;
  }

  Future<Response<dynamic>?> _providerGet(
    String entity,
    Map<String, Object?> queryParameters,
    CancelToken? cancelToken,
  ) async {
    try {
      return await _rateLimiter.schedule(() async {
        if (cancelToken?.isCancelled ?? false) return null;
        final permit = _acquireCircuitPermit();
        if (permit == null) return null;

        try {
          final response = await _dio.get<dynamic>(
            'https://musicbrainz.org/ws/2/$entity',
            queryParameters: queryParameters,
            cancelToken: cancelToken,
          );
          if (cancelToken?.isCancelled ?? false) return null;
          if (response.statusCode != null &&
              response.statusCode! >= 200 &&
              response.statusCode! < 300) {
            _recordProviderSuccess();
          } else if (response.statusCode == 503) {
            _recordProviderFailure();
          }
          return response;
        } on DioException catch (error) {
          if (!_isCallerCancellation(error, cancelToken) &&
              _isProviderFailure(error)) {
            _recordProviderFailure();
          }
          rethrow;
        } finally {
          if (permit.isHalfOpen) _halfOpenProbeInFlight = false;
        }
      });
    } catch (error) {
      if (error is! DioException ||
          !_isCallerCancellation(error, cancelToken)) {
        debugPrint('[MusicBrainzService] $entity request failed: $error');
      }
      return null;
    }
  }

  _CircuitPermit? _acquireCircuitPermit() {
    final openUntil = _circuitOpenUntil;
    if (openUntil == null) return const _CircuitPermit(false);
    if (_now().isBefore(openUntil)) return null;
    if (_halfOpenProbeInFlight) return null;
    _halfOpenProbeInFlight = true;
    return const _CircuitPermit(true);
  }

  bool _isCallerCancellation(DioException error, CancelToken? cancelToken) =>
      CancelToken.isCancel(error) || (cancelToken?.isCancelled ?? false);

  bool _isProviderFailure(DioException error) {
    if (error.response?.statusCode == 503) return true;
    return error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.receiveTimeout;
  }

  void _recordProviderSuccess() {
    _consecutiveProviderFailures = 0;
    _circuitOpenUntil = null;
  }

  void _recordProviderFailure() {
    _consecutiveProviderFailures++;
    if (_consecutiveProviderFailures >= _failureThreshold) {
      _circuitOpenUntil = _now().add(_circuitCooldown);
      debugPrint(
        '[MusicBrainzService] Provider circuit opened for ${_circuitCooldown.inSeconds}s after $_consecutiveProviderFailures consecutive failures',
      );
    }
  }

  /// Generates the standard Cover Art Archive front cover image URL.
  String? buildCoverArtArchiveUrl({
    String? releaseMbid,
    String? releaseGroupMbid,
    int size = 500,
  }) {
    if (releaseMbid != null && releaseMbid.isNotEmpty) {
      return 'https://coverartarchive.org/release/$releaseMbid/front-$size';
    }
    if (releaseGroupMbid != null && releaseGroupMbid.isNotEmpty) {
      return 'https://coverartarchive.org/release-group/$releaseGroupMbid/front-$size';
    }
    return null;
  }

  /// Resolves authenticated Cover Art Archive front cover image for a recording.
  Future<String?> resolveCoverArtUrl(MusicBrainzRecording recording) async {
    final candidateReleaseMbid = recording.releaseMbid;
    final candidateRgMbid = recording.releaseGroupMbid;

    if (candidateReleaseMbid != null &&
        _coverArtCache.containsKey(candidateReleaseMbid)) {
      return _coverArtCache[candidateReleaseMbid];
    }
    if (candidateRgMbid != null &&
        _coverArtCache.containsKey(candidateRgMbid)) {
      return _coverArtCache[candidateRgMbid];
    }

    // Try Release Front Cover
    if (candidateReleaseMbid != null && candidateReleaseMbid.isNotEmpty) {
      final url =
          'https://coverartarchive.org/release/$candidateReleaseMbid/front-500';
      final isValid = await _verifyImageAvailability(url);
      if (isValid) {
        _cacheCover(candidateReleaseMbid, url);
        return url;
      }
    }

    // Try Release Group Front Cover
    if (candidateRgMbid != null && candidateRgMbid.isNotEmpty) {
      final url =
          'https://coverartarchive.org/release-group/$candidateRgMbid/front-500';
      final isValid = await _verifyImageAvailability(url);
      if (isValid) {
        _cacheCover(candidateRgMbid, url);
        return url;
      }
    }

    return null;
  }

  Future<bool> _verifyImageAvailability(String url) async {
    try {
      final res = await _dio.head<dynamic>(
        url,
        options: Options(
          followRedirects: true,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 400,
        ),
      );
      return res.statusCode == 200 || res.statusCode == 307;
    } catch (_) {
      return false;
    }
  }

  void _cacheCover(String id, String url) {
    if (_coverArtCache.length >= _maxCoverCache) {
      _coverArtCache.remove(_coverArtCache.keys.first);
    }
    _coverArtCache[id] = url;
  }

  /// Lucene query syntax construction.
  String _buildLuceneRecordingQuery(String clean) {
    // If query has hyphen or 'by', parse artist and title
    final cleanLower = clean.toLowerCase();
    if (clean.contains(' - ')) {
      final parts = clean.split(' - ');
      final a = parts[0].trim();
      final t = parts[1].trim();
      return '(recording:"$t" AND artist:"$a") OR (recording:"$t"^2) OR ("$clean")';
    } else if (cleanLower.contains(' by ')) {
      final parts = clean.split(RegExp(r'\s+by\s+', caseSensitive: false));
      final t = parts[0].trim();
      final a = parts[1].trim();
      return '(recording:"$t" AND artist:"$a") OR (recording:"$t"^2) OR ("$clean")';
    }

    return 'recording:"$clean"^3 OR "$clean"';
  }

  List<MusicBrainzRecording> _rankRecordings(
      List<MusicBrainzRecording> list, String query) {
    final qLower = query.toLowerCase().trim();
    final tributeBands = [
      'vitamin string quartet',
      'string quartet',
      'rockabye baby',
      'twinkle twinkle little rock star',
      'lullaby',
      'karaoke',
      'caitlin de ville',
      'tribute',
    ];

    bool isTribute(MusicBrainzRecording r) {
      final a = r.artistCredit.toLowerCase();
      final alb = (r.albumTitle ?? '').toLowerCase();
      return tributeBands.any((t) => a.contains(t)) ||
          alb.contains('performs') ||
          alb.contains('tribute') ||
          alb.contains('covers collection');
    }

    final queryWantsTribute = qLower.contains('tribute') ||
        qLower.contains('cover') ||
        qLower.contains('quartet') ||
        qLower.contains('lullaby') ||
        qLower.contains('karaoke');

    list.sort((a, b) {
      if (!queryWantsTribute) {
        final aTrib = isTribute(a);
        final bTrib = isTribute(b);
        if (!aTrib && bTrib) return -1;
        if (aTrib && !bTrib) return 1;
      }

      final aExactTitle = a.title.toLowerCase() == qLower;
      final bExactTitle = b.title.toLowerCase() == qLower;
      if (aExactTitle && !bExactTitle) return -1;
      if (!aExactTitle && bExactTitle) return 1;

      final aStarts = a.title.toLowerCase().startsWith(qLower);
      final bStarts = b.title.toLowerCase().startsWith(qLower);
      if (aStarts && !bStarts) return -1;
      if (!aStarts && bStarts) return 1;

      return b.score.compareTo(a.score);
    });
    return list;
  }

  String _sanitizeQuery(String query) {
    return query
        .replaceAll(RegExp(r'[\/\\#\$\^]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  void clearCache() {
    _recordingCache.clear();
    _artistCache.clear();
    _coverArtCache.clear();
    _inFlightRecordings.clear();
    _inFlightArtists.clear();
  }
}

class _CachedEntry<T> {
  final T data;
  final DateTime timestamp;

  const _CachedEntry(this.data, this.timestamp);

  bool isExpired(Duration ttl) => DateTime.now().difference(timestamp) > ttl;
}

class _CircuitPermit {
  const _CircuitPermit(this.isHalfOpen);

  final bool isHalfOpen;
}
