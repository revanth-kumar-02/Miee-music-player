import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../../features/youtube/domain/youtube_model.dart';
import '../../features/youtube/domain/music_result_classifier.dart';
import '../../features/search/data/playback_source_resolver.dart';
import 'playback_diagnostics.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Client Constants
// ─────────────────────────────────────────────────────────────────────────────

/// The Apple Vision Pro client definition (based on InterTune / yt-dlp).
/// Exempt from YouTube's GVS proof-of-origin (PoToken) token requirements,
/// avoiding the ~1MB cap and HTTP 403 response on media playback.
const String kYouTubeVisionOsUserAgent =
    'com.google.ios.youtube/1.02 (RealityDevice17,1; U; visionOS 2_3)';

const YoutubeApiClient kVisionOsClient = YoutubeApiClient({
  'context': {
    'client': {
      'clientName': 'VISIONOS',
      'clientVersion': '1.02',
      'userAgent': kYouTubeVisionOsUserAgent,
      'hl': 'en',
      'timeZone': 'UTC',
      'utcOffsetMinutes': 0,
      'osName': 'visionOS',
      'osVersion': '2.3.21O5565d',
      'deviceMake': 'Apple',
      'deviceModel': 'RealityDevice17,1',
    },
  },
}, 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false');

/// The Android client version used for `androidSdkless` requests (fallback).
const String kYouTubeAndroidClientVersion = '20.10.38';

/// The Android user-agent header matching [kYouTubeAndroidClientVersion].
const String kYouTubeAndroidUserAgent =
    'com.google.android.youtube/$kYouTubeAndroidClientVersion (Linux; U; Android 11) gzip';

/// The iOS user-agent header matching [YoutubeApiClient.ios] in `youtube_explode_dart`.
const String kYouTubeIosUserAgent =
    'com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';

/// Based on yt-dlp's `android_sdkless` client definition.
const YoutubeApiClient kAndroidSdklessClient = YoutubeApiClient({
  'context': {
    'client': {
      'clientName': 'ANDROID',
      'clientVersion': kYouTubeAndroidClientVersion,
      'userAgent': kYouTubeAndroidUserAgent,
      'hl': 'en',
      'timeZone': 'UTC',
      'utcOffsetMinutes': 0,
      'osName': 'Android',
      'osVersion': '11',
    },
  },
}, 'https://www.youtube.com/youtubei/v1/player?prettyPrint=false');

// ─────────────────────────────────────────────────────────────────────────────
// Resolved stream & cache entry
// ─────────────────────────────────────────────────────────────────────────────

/// Represents a resolved YouTube audio stream alongside the exact client identity
/// and `User-Agent` header required when fetching media bytes from `googlevideo.com`.
class ResolvedYouTubeStream {
  final String url;
  final String userAgent;
  final String clientName;

  const ResolvedYouTubeStream({
    required this.url,
    required this.userAgent,
    required this.clientName,
  });

  Map<String, String> get headers => {'User-Agent': userAgent};
}

class _ExplodeClientHandle {
  final YoutubeExplode client;
  int _activeRefs = 0;
  bool _retired = false;

  _ExplodeClientHandle(this.client);

  int get activeRefs => _activeRefs;

  void acquire() {
    _activeRefs++;
  }

  void release() {
    if (_activeRefs > 0) _activeRefs--;
    if (_retired && _activeRefs == 0) {
      client.close();
    }
  }

  void retire() {
    _retired = true;
    if (_activeRefs == 0) {
      client.close();
    }
  }
}

class _ResolveCancellationToken {
  bool isCancelled = false;
  void cancel() => isCancelled = true;
}

class _CachedStream {
  final String url;
  final String userAgent;
  final String clientName;
  final DateTime expiresAt;
  const _CachedStream({
    required this.url,
    required this.userAgent,
    required this.clientName,
    required this.expiresAt,
  });
  bool get isExpired => DateTime.now().isAfter(expiresAt);
  ResolvedYouTubeStream toResolved() => ResolvedYouTubeStream(
        url: url,
        userAgent: userAgent,
        clientName: clientName,
      );
}

// ─────────────────────────────────────────────────────────────────────────────
// YouTubeAudioService
// ─────────────────────────────────────────────────────────────────────────────

/// Resolves direct audio-only stream URLs for YouTube video IDs using `youtube_explode_dart`
/// with Android-compatible clients as primary resolvers on Android.
///
/// Guarantees:
///   • Fast resolution (~1-2 seconds on cache miss, <1ms on cache hit).
///   • Audio-only streams preferred (AAC/M4A).
///   • In-memory stream URL cache bounded with safe expiration.
///   • Concurrent calls for the same video ID are deduplicated.
///   • Bounded per-attempt timeouts to prevent indefinite hanging.
class YouTubeAudioService {
  static final YouTubeAudioService _instance = YouTubeAudioService._internal();
  factory YouTubeAudioService() => _instance;
  YouTubeAudioService._internal();

  static const int _maxCacheSize = 100;
  static const Duration _cacheTtl = Duration(hours: 1);

  // ── Cache & in-flight deduplication ───────────────────────────────────────
  final Map<String, _CachedStream> _urlCache = {};
  final Map<String, Future<ResolvedYouTubeStream?>> _inFlight = {};
  final Map<String, _ResolveCancellationToken> _inFlightTokens = {};
  final Map<String, YouTubeVideo> _queryCandidateCache = {};
  final Map<String, DateTime> _failedVideoIds = {};
  static const Duration _failedVideoTtl = Duration(minutes: 5);

  /// Records [videoIdOrUrl] as recently failed so alternate resolution paths
  /// avoid re-selecting the same failing video ID.
  void markVideoFailed(String videoIdOrUrl) {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId == null || videoId.isEmpty) return;
    _failedVideoIds[videoId] = DateTime.now().add(_failedVideoTtl);
    _urlCache.remove(videoId);
  }

  /// Returns true if [videoIdOrUrl] recently failed stream resolution or playback.
  bool isVideoRecentlyFailed(String videoIdOrUrl) {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId == null || videoId.isEmpty) return false;
    final exp = _failedVideoIds[videoId];
    if (exp == null) return false;
    if (DateTime.now().isAfter(exp)) {
      _failedVideoIds.remove(videoId);
      return false;
    }
    return true;
  }

  /// Returns all currently active recently-failed YouTube video IDs.
  Set<String> getRecentlyFailedVideoIds() {
    if (_failedVideoIds.isEmpty) return const {};
    final now = DateTime.now();
    _failedVideoIds.removeWhere((_, exp) => now.isAfter(exp));
    return _failedVideoIds.keys.toSet();
  }

  // ── youtube_explode_dart client ───────────────────────────────────────────
  _ExplodeClientHandle? _ytHandle;

  _ExplodeClientHandle _acquireExplodeHandle() {
    final handle = _ytHandle ??= _ExplodeClientHandle(
      explodeClientFactoryForTesting?.call() ?? YoutubeExplode(),
    );
    handle.acquire();
    return handle;
  }

  @visibleForTesting
  YoutubeExplode Function()? explodeClientFactoryForTesting;

  @visibleForTesting
  int get activeExplodeRefsForTesting => _ytHandle?.activeRefs ?? 0;

  @visibleForTesting
  Future<StreamManifest?> Function(
    String videoId,
    List<YoutubeApiClient>? ytClients,
  )? manifestFetcherForTesting;

  @visibleForTesting
  Future<bool> Function(String url, String userAgent)?
      fallbackReadabilityValidatorForTesting;

  @visibleForTesting
  Duration clientTimeoutForTesting = const Duration(seconds: 4);

  @visibleForTesting
  Duration overallTimeoutForTesting = const Duration(seconds: 20);

  @visibleForTesting
  TargetPlatform? platformOverrideForTesting;

  @visibleForTesting
  Future<List<YouTubeVideo>> Function(String query)? searchFetcherForTesting;

  @visibleForTesting
  void resetTestingHooks() {
    manifestFetcherForTesting = null;
    fallbackReadabilityValidatorForTesting = null;
    clientTimeoutForTesting = const Duration(seconds: 4);
    overallTimeoutForTesting = const Duration(seconds: 20);
    platformOverrideForTesting = null;
    searchFetcherForTesting = null;
    explodeClientFactoryForTesting = null;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Public API
  // ─────────────────────────────────────────────────────────────────────────

  /// Checks if a valid, unexpired stream URL is currently cached for [videoIdOrUrl].
  bool isCached(String videoIdOrUrl) {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId == null) return false;
    final cached = _urlCache[videoId];
    return cached != null && !cached.isExpired && isUrlValid(cached.url);
  }

  @visibleForTesting
  void cacheUrlForTesting(
    String videoId,
    String url, {
    String userAgent = kYouTubeVisionOsUserAgent,
    String clientName = 'VISIONOS',
  }) =>
      _cacheUrl(videoId, url, userAgent: userAgent, clientName: clientName);

  /// Infers the appropriate `User-Agent` when only a raw stream URL is available.
  static String inferUserAgentForUrl(String url) {
    final uri = Uri.tryParse(url);
    final client = uri?.queryParameters['c']?.toUpperCase();
    if (client == 'ANDROID' || client == 'ANDROID_VR') {
      return kYouTubeAndroidUserAgent;
    }
    if (client == 'IOS') {
      return kYouTubeIosUserAgent;
    }
    return kYouTubeVisionOsUserAgent;
  }

  /// Resolves an audio-only stream together with its matching `User-Agent`.
  ///
  /// Serves from cache if valid; deduplicates concurrent calls for the same ID.
  /// Pass [forceRefresh]=true to bypass cache (e.g. after a playback error).
  Future<ResolvedYouTubeStream?> getAudioStream(
    String videoIdOrUrl, {
    bool forceRefresh = false,
    String? title,
    String? artist,
  }) {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId == null || videoId.isEmpty) {
      debugPrint('[YouTubeAudioService] Invalid video ID: "$videoIdOrUrl"');
      return Future.value(null);
    }

    // A forced refresh supersedes older work so retries cannot reuse its result.
    if (forceRefresh) {
      _inFlightTokens.remove(videoId)?.cancel();
      _inFlight.remove(videoId);
    }

    // Serve valid cache entry unless caller forces refresh
    if (!forceRefresh && _urlCache.containsKey(videoId)) {
      final cached = _urlCache[videoId]!;
      if (!cached.isExpired && isUrlValid(cached.url)) {
        debugPrint(
            '[StreamCache] HIT for $videoId (client=${cached.clientName})');
        PlaybackDiagnostics().recordStreamResolutionEnd(
          videoId,
          fromCache: true,
          success: true,
        );
        return Future.value(cached.toResolved());
      }
      debugPrint('[StreamCache] EXPIRED for $videoId, evicting');
      _urlCache.remove(videoId);
    }

    // Deduplicate concurrent in-flight resolution calls
    if (!forceRefresh && _inFlight.containsKey(videoId)) {
      debugPrint('[YouTubeAudioService] In-flight dedup for $videoId');
      return _inFlight[videoId]!;
    }

    final cancelToken = _ResolveCancellationToken();
    late final Future<ResolvedYouTubeStream?> future;
    future = _resolveStream(
      videoId,
      title: title,
      artist: artist,
      cancelToken: cancelToken,
    ).timeout(
      overallTimeoutForTesting,
      onTimeout: () {
        cancelToken.cancel();
        debugPrint(
            '[YouTubeAudioService] Overall stream resolution timed out for $videoId');
        return null;
      },
    ).then((resolved) {
      if ((resolved == null || resolved.url.isEmpty) && forceRefresh) {
        cancelToken.cancel();
        _recycleExplodeClient();
      }
      PlaybackDiagnostics().recordStreamResolutionEnd(
        videoId,
        fromCache: false,
        success: resolved != null && resolved.url.isNotEmpty,
      );
      return resolved;
    }).whenComplete(() {
      if (identical(_inFlight[videoId], future)) {
        _inFlight.remove(videoId);
        _inFlightTokens.remove(videoId);
      }
    });

    _inFlight[videoId] = future;
    _inFlightTokens[videoId] = cancelToken;
    return future;
  }

  /// Returns an audio-only stream URL for [videoIdOrUrl].
  ///
  /// Kept for backward compatibility; prefer [getAudioStream] to preserve client
  /// `User-Agent` matching on fallback streams.
  Future<String?> getAudioStreamUrl(
    String videoIdOrUrl, {
    bool forceRefresh = false,
    String? title,
    String? artist,
  }) async {
    final resolved = await getAudioStream(
      videoIdOrUrl,
      forceRefresh: forceRefresh,
      title: title,
      artist: artist,
    );
    return resolved?.url;
  }

  /// Predictively preheats and caches the stream URL for [videoIdOrUrl] in the background.
  ///
  /// Safe to call concurrently; silently catches any errors so current playback is unaffected.
  Future<void> prefetchStreamUrl(String videoIdOrUrl) async {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId == null || videoId.isEmpty) return;
    if (isCached(videoId) || _inFlight.containsKey(videoId)) return;

    try {
      debugPrint(
          '[StreamCache] Predictive prefetch started for next track: $videoId');
      await getAudioStreamUrl(videoId);
    } catch (e) {
      debugPrint(
          '[StreamCache] Predictive prefetch error for $videoId (ignored): $e');
    }
  }

  /// Returns true if [url] is non-empty, parseable, and not past its `expire` param.
  bool isUrlValid(String url) {
    if (url.isEmpty) return false;
    try {
      final uri = Uri.parse(url);
      if (!uri.hasScheme || !uri.hasAuthority) return false;
      final exp = uri.queryParameters['expire'];
      if (exp != null) {
        final secs = int.tryParse(exp);
        if (secs != null) {
          return DateTime.now()
              .isBefore(DateTime.fromMillisecondsSinceEpoch(secs * 1000));
        }
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Evicts [videoIdOrUrl] from the URL cache.
  void invalidateCache(String videoIdOrUrl) {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId != null && _urlCache.containsKey(videoId)) {
      _urlCache.remove(videoId);
      debugPrint('[StreamCache] INVALIDATED $videoId');
    }
  }

  void clearCache() {
    _urlCache.clear();
    for (final token in _inFlightTokens.values) {
      token.cancel();
    }
    _inFlightTokens.clear();
    _inFlight.clear();
    _queryCandidateCache.clear();
    _failedVideoIds.clear();
    debugPrint('[StreamCache] Cache cleared');
  }

  void _cacheCandidate(String cacheKey, YouTubeVideo candidate) {
    if (!_queryCandidateCache.containsKey(cacheKey) &&
        _queryCandidateCache.length >= _maxCacheSize) {
      final oldestKey = _queryCandidateCache.keys.first;
      _queryCandidateCache.remove(oldestKey);
    }
    _queryCandidateCache[cacheKey] = candidate;
  }

  void _recycleExplodeClient() {
    _ytHandle?.retire();
    _ytHandle = _ExplodeClientHandle(
      explodeClientFactoryForTesting?.call() ?? YoutubeExplode(),
    );
    debugPrint('[YouTubeAudioService] Recycled YoutubeExplode client');
  }

  void dispose() {
    _ytHandle?.retire();
    _ytHandle = null;
    debugPrint('[YouTubeAudioService] Disposed');
  }

  @visibleForTesting
  void injectCachedCandidate(String query, YouTubeVideo candidate) {
    final cleanQuery = query.trim().toLowerCase();
    _cacheCandidate(cleanQuery, candidate);
  }

  @visibleForTesting
  YouTubeVideo? getCachedCandidateForTesting(String query) =>
      _queryCandidateCache[query.trim().toLowerCase()];

  @visibleForTesting
  int get cachedCandidateCountForTesting => _queryCandidateCache.length;

  /// Resolves a verified [YouTubeVideo] candidate for a track [query] (e.g. "West Coast Lana Del Rey").
  ///
  /// Uses [MusicResultClassifier.isValidIndividualSong] plus the shared
  /// [PlaybackSourceResolver] title-token and duration validation rules so unrelated
  /// recordings sharing the same artist or album are never substituted blindly.
  Future<YouTubeVideo?> resolveCandidateForQuery(
    String query, {
    String? expectedTitle,
    String? expectedArtist,
    String? expectedDuration,
    String? expectedAlbum,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return null;

    final hasStructuredContext =
        (expectedTitle != null && expectedTitle.trim().isNotEmpty) ||
            (expectedArtist != null && expectedArtist.trim().isNotEmpty) ||
            (expectedDuration != null && expectedDuration.trim().isNotEmpty);
    final cacheKey = hasStructuredContext
        ? '${cleanQuery.toLowerCase()}|t=${(expectedTitle ?? '').trim().toLowerCase()}|a=${(expectedArtist ?? '').trim().toLowerCase()}|d=${(expectedDuration ?? '').trim()}'
        : cleanQuery.toLowerCase();

    if (_queryCandidateCache.containsKey(cacheKey)) {
      final cached = _queryCandidateCache[cacheKey]!;
      debugPrint(
          '[YouTubeAudioService] Query candidate cache HIT for "$cleanQuery" -> ${cached.id}');
      return cached;
    }

    final candidates = <YouTubeVideo>[];
    if (searchFetcherForTesting != null) {
      try {
        candidates.addAll(await searchFetcherForTesting!(cleanQuery));
      } catch (e) {
        debugPrint(
            '[YouTubeAudioService] Test search fetcher failed for "$cleanQuery": $e');
      }
    } else if (kIsWeb) {
      final webProxies = [
        'http://127.0.0.1:8089',
        if (Uri.base.host.isNotEmpty && Uri.base.host != '127.0.0.1')
          'http://${Uri.base.host}:8089',
        '',
      ];
      for (final baseUrl in webProxies) {
        try {
          final dio = Dio(BaseOptions(
            connectTimeout: const Duration(seconds: 6),
            receiveTimeout: const Duration(seconds: 6),
          ));
          final res = await dio.get<dynamic>(
            '$baseUrl/api/yt/search',
            queryParameters: {'q': cleanQuery, 'limit': 10},
          );
          if (res.statusCode == 200 && res.data != null) {
            final data = res.data is String
                ? jsonDecode(res.data as String) as Map<String, dynamic>
                : Map<String, dynamic>.from(res.data as Map);
            final list = data['results'] as List<dynamic>? ?? [];
            for (final raw in list) {
              if (raw is Map) {
                final id = (raw['id'] ?? '').toString();
                final title = (raw['title'] ?? '').toString();
                final artist = (raw['artist'] ?? '').toString();
                final duration = (raw['duration'] ?? '').toString();
                if (PlaybackSourceResolver.isValidYouTubeVideoId(id)) {
                  candidates.add(YouTubeVideo(
                    id: id,
                    title: title,
                    channelTitle: artist,
                    thumbnailUrl: '',
                    duration: duration,
                    viewCount: '',
                    rawTitle: title,
                    rawChannelTitle: artist,
                  ));
                }
              }
            }
            if (candidates.isNotEmpty) break;
          }
        } catch (e) {
          debugPrint(
              '[YouTubeAudioService] Web proxy query search failed at $baseUrl for "$cleanQuery": $e');
        }
      }
    } else {
      final handle = _acquireExplodeHandle();
      try {
        final results = await handle.client.search.search(cleanQuery);
        for (final video in results) {
          candidates.add(YouTubeVideo(
            id: video.id.value,
            title: video.title,
            channelTitle: video.author,
            thumbnailUrl: video.thumbnails.highResUrl,
            duration: video.duration != null
                ? '${video.duration!.inMinutes}:${(video.duration!.inSeconds % 60).toString().padLeft(2, '0')}'
                : '',
            viewCount: '',
            rawTitle: video.title,
            rawChannelTitle: video.author,
          ));
        }
      } catch (e) {
        debugPrint(
            '[YouTubeAudioService] Native query search failed for "$cleanQuery": $e');
      } finally {
        handle.release();
      }
    }

    if (candidates.isEmpty) {
      return null;
    }

    final queryForShortCheck = (expectedTitle ?? cleanQuery).toLowerCase();
    final isShortForm = queryForShortCheck.contains('intro') ||
        queryForShortCheck.contains('interlude') ||
        queryForShortCheck.contains('skit') ||
        queryForShortCheck.contains('prelude') ||
        queryForShortCheck.contains('outro') ||
        queryForShortCheck.contains('theme');

    // Step 1: Retain music-only screening via MusicResultClassifier.isValidIndividualSong
    final validMusicCandidates = <YouTubeVideo>[];
    for (final candidate in candidates) {
      if (!PlaybackSourceResolver.isValidYouTubeVideoId(candidate.id)) {
        continue;
      }
      final candSec =
          MusicResultClassifier.parseDurationSeconds(candidate.duration);
      // Skip ultra-short non-musical clips (< 20s) unless short-form markers or compatible target duration exist
      if (candSec > 0 && candSec < 20 && !isShortForm) {
        final targetSec = expectedDuration != null
            ? MusicResultClassifier.parseDurationSeconds(expectedDuration)
            : 0;
        if (targetSec <= 0 || targetSec >= 35) {
          continue;
        }
      }
      if (MusicResultClassifier.isValidIndividualSong(candidate,
          query: cleanQuery)) {
        validMusicCandidates.add(candidate);
      }
    }

    if (validMusicCandidates.isEmpty) {
      debugPrint(
          '[YouTubeAudioService] No valid individual music tracks found for "$cleanQuery" among ${candidates.length} candidates');
      return null;
    }

    // Step 2: Validate requested track title identity and duration using shared PlaybackSourceResolver policy
    final resolver = PlaybackSourceResolver();
    final YouTubeVideo? verifiedMatch;
    if (expectedTitle != null && expectedTitle.trim().isNotEmpty) {
      verifiedMatch = resolver.selectBestCandidate(
        validMusicCandidates,
        title: expectedTitle,
        artist: expectedArtist ?? '',
        durationStr: expectedDuration,
        album: expectedAlbum,
      );
    } else {
      verifiedMatch = resolver.selectBestCandidateForRawQuery(
        validMusicCandidates,
        query: cleanQuery,
        expectedDuration: expectedDuration,
        album: expectedAlbum,
      );
    }

    if (verifiedMatch != null &&
        PlaybackSourceResolver.isValidYouTubeVideoId(verifiedMatch.id)) {
      debugPrint(
          '[YouTubeAudioService] Verified identity match "${verifiedMatch.title}" (${verifiedMatch.id}) for "$cleanQuery"');
      _cacheCandidate(cacheKey, verifiedMatch);
      return verifiedMatch;
    }

    debugPrint(
        '[YouTubeAudioService] Rejected all ${validMusicCandidates.length} music candidates for "$cleanQuery": none matched requested track identity');
    return null;
  }

  /// Resolves a verified YouTube video ID for a track [query] (e.g. "West Coast Lana Del Rey").
  Future<String?> resolveVideoIdForQuery(
    String query, {
    String? expectedTitle,
    String? expectedArtist,
    String? expectedDuration,
    String? expectedAlbum,
  }) async {
    final candidate = await resolveCandidateForQuery(
      query,
      expectedTitle: expectedTitle,
      expectedArtist: expectedArtist,
      expectedDuration: expectedDuration,
      expectedAlbum: expectedAlbum,
    );
    return candidate?.id;
  }

  // ─────────────────────────────────────────────────────────────────────────
  // Core stream resolution
  // ─────────────────────────────────────────────────────────────────────────

  Future<StreamManifest?> _fetchManifest(
    String videoId,
    List<YoutubeApiClient>? ytClients,
    Duration timeout, {
    required _ExplodeClientHandle handle,
  }) async {
    if (manifestFetcherForTesting != null) {
      return manifestFetcherForTesting!(videoId, ytClients).timeout(timeout);
    }
    return handle.client.videos.streamsClient
        .getManifest(videoId, ytClients: ytClients)
        .timeout(timeout);
  }

  Future<bool> _validateFallbackStreamUrl(
    String url, {
    required String userAgent,
    required String clientName,
  }) async {
    if (!isUrlValid(url)) return false;
    if (fallbackReadabilityValidatorForTesting != null) {
      return fallbackReadabilityValidatorForTesting!(url, userAgent);
    }
    if (kIsWeb) return true;
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      followRedirects: false,
      validateStatus: (_) => true,
    ));
    try {
      var currentUrl = url;
      for (var hop = 0; hop < 5; hop++) {
        final res = await dio.get<ResponseBody>(
          currentUrl,
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              'User-Agent': userAgent,
              'Range': 'bytes=0-1023',
            },
          ),
        );
        final status = res.statusCode ?? 0;
        final location = res.headers.value('location');
        await res.data?.stream
            .listen((_) {}, onError: (_) {}, cancelOnError: true)
            .cancel();
        if ((status == 301 ||
                status == 302 ||
                status == 303 ||
                status == 307 ||
                status == 308) &&
            location != null &&
            location.isNotEmpty) {
          currentUrl = Uri.parse(currentUrl).resolve(location).toString();
          continue;
        }
        if (status == 403 || status == 410 || status < 200 || status >= 400) {
          debugPrint(
            '[YouTubeAudioService] Rejected $clientName fallback stream: HTTP $status',
          );
          return false;
        }
        return status == 200 || status == 206;
      }
      debugPrint(
        '[YouTubeAudioService] Rejected $clientName fallback stream: too many redirects',
      );
      return false;
    } catch (e) {
      debugPrint(
        '[YouTubeAudioService] $clientName fallback readability check failed: $e',
      );
      return false;
    } finally {
      dio.close();
    }
  }

  Future<ResolvedYouTubeStream?> _resolveStream(
    String videoId, {
    String? title,
    String? artist,
    _ResolveCancellationToken? cancelToken,
  }) async {
    debugPrint(
        '[YouTubeAudioService] Resolving audio stream for $videoId (title: $title)');

    // Web environment: resolve via dedicated backend proxy to bypass browser CORS restrictions
    if (kIsWeb) {
      final webProxies = [
        'http://127.0.0.1:8089',
        if (Uri.base.host.isNotEmpty && Uri.base.host != '127.0.0.1')
          'http://${Uri.base.host}:8089',
        '',
      ];
      for (final baseUrl in webProxies) {
        try {
          final dio = Dio(BaseOptions(
            connectTimeout: const Duration(seconds: 12),
            receiveTimeout: const Duration(seconds: 12),
          ));
          final res = await dio.get<dynamic>(
            '$baseUrl/api/yt/resolve',
            queryParameters: {
              'id': videoId,
              if (title != null && title.isNotEmpty) 'title': title,
              if (artist != null && artist.isNotEmpty) 'artist': artist,
            },
          );
          if (res.statusCode == 200 && res.data != null) {
            final data = res.data is String
                ? jsonDecode(res.data as String) as Map<String, dynamic>
                : Map<String, dynamic>.from(res.data as Map);
            final streamUrl = data['streamUrl'] as String?;
            if (streamUrl != null && streamUrl.isNotEmpty) {
              final ua = inferUserAgentForUrl(streamUrl);
              debugPrint(
                  '[YouTubeAudioService] Resolved stream via web proxy ($baseUrl) for $videoId');
              _cacheUrl(videoId, streamUrl,
                  userAgent: ua, clientName: 'WEB_PROXY');
              return ResolvedYouTubeStream(
                url: streamUrl,
                userAgent: ua,
                clientName: 'WEB_PROXY',
              );
            }
          }
        } catch (e) {
          debugPrint(
              '[YouTubeAudioService] Web stream proxy resolution failed at $baseUrl for $videoId: $e');
        }
      }
    }

    final handle = _acquireExplodeHandle();
    final deadline = DateTime.now().add(overallTimeoutForTesting);
    debugPrint('[YouTubeAudioService] Resolution started videoId=$videoId');
    final isAndroid = (platformOverrideForTesting ?? defaultTargetPlatform) ==
        TargetPlatform.android;
    Duration? remainingBudget() {
      if (cancelToken?.isCancelled ?? false) return null;
      final rem = deadline.difference(DateTime.now());
      return rem > Duration.zero ? rem : null;
    }

    Duration clampTimeout(Duration desired, Duration remaining) =>
        remaining < desired ? remaining : desired;

    try {
      // Android-compatible sequence first. Each attempt includes stream validation
      // within the same per-client and overall deadlines.
      final fallbackAttempts =
          <(List<YoutubeApiClient>?, String, String?, Duration)>[
        (
          [kAndroidSdklessClient],
          'ANDROID_SDKLESS',
          kYouTubeAndroidUserAgent,
          clientTimeoutForTesting
        ),
        (
          [YoutubeApiClient.androidVr],
          'ANDROID_VR',
          kYouTubeAndroidUserAgent,
          clientTimeoutForTesting
        ),
        if (!isAndroid)
          (
            [kVisionOsClient],
            'VISIONOS',
            kYouTubeVisionOsUserAgent,
            clientTimeoutForTesting
          ),
        if (!isAndroid)
          (
            [YoutubeApiClient.ios],
            'IOS',
            kYouTubeIosUserAgent,
            clientTimeoutForTesting
          ),
        (null, 'DEFAULT_MANIFEST', null, clientTimeoutForTesting),
      ];

      for (final attempt in fallbackAttempts) {
        final rem = remainingBudget();
        if (rem == null) {
          debugPrint(
              '[YouTubeAudioService] Stopping fallback attempts for $videoId (cancelled or budget exhausted)');
          break;
        }
        final fallback = await _tryFallbackClient(
          videoId,
          ytClients: attempt.$1,
          clientName: attempt.$2,
          explicitUserAgent: attempt.$3,
          timeout: clampTimeout(attempt.$4, rem),
          handle: handle,
          cancelToken: cancelToken,
        );
        if (cancelToken?.isCancelled ?? false) break;
        if (fallback != null) return fallback;
      }

      debugPrint('[YouTubeAudioService] Stream resolution failed for $videoId');
      return null;
    } finally {
      handle.release();
    }
  }

  Future<ResolvedYouTubeStream?> _tryFallbackClient(
    String videoId, {
    required List<YoutubeApiClient>? ytClients,
    required String clientName,
    required Duration timeout,
    required _ExplodeClientHandle handle,
    required _ResolveCancellationToken? cancelToken,
    String? explicitUserAgent,
  }) async {
    final attemptDeadline = DateTime.now().add(timeout);
    try {
      debugPrint(
          '[YouTubeAudioService] Client attempt videoId=$videoId client=$clientName');
      final manifest =
          await _fetchManifest(videoId, ytClients, timeout, handle: handle);
      final streamUrl = manifest != null ? _selectBestAudioUrl(manifest) : null;
      if (streamUrl == null || streamUrl.isEmpty) return null;

      final ua = explicitUserAgent ?? inferUserAgentForUrl(streamUrl);
      final remaining = attemptDeadline.difference(DateTime.now());
      if (remaining <= Duration.zero) return null;
      final readable = await _validateFallbackStreamUrl(
        streamUrl,
        userAgent: ua,
        clientName: clientName,
      ).timeout(remaining, onTimeout: () => false);
      if (!readable) return null;

      if (DateTime.now().isAfter(attemptDeadline)) return null;
      if (cancelToken?.isCancelled ?? false) return null;

      debugPrint(
          '[YouTubeAudioService] Resolved readable stream via $clientName for $videoId');
      _cacheUrl(
        videoId,
        streamUrl,
        userAgent: ua,
        clientName: clientName,
      );
      return ResolvedYouTubeStream(
        url: streamUrl,
        userAgent: ua,
        clientName: clientName,
      );
    } catch (e) {
      debugPrint(
          '[YouTubeAudioService] Client failure videoId=$videoId client=$clientName reason=${e.runtimeType}: $e');
      return null;
    }
  }

  String? _selectBestAudioUrl(StreamManifest manifest) {
    final audioStreams = manifest.audioOnly;
    if (audioStreams.isEmpty) return null;

    final aacStreams = audioStreams.where((s) =>
        s.container.name.toLowerCase() == 'm4a' ||
        s.container.name.toLowerCase() == 'mp4' ||
        s.audioCodec.toLowerCase().contains('mp4a') ||
        s.audioCodec.toLowerCase().contains('aac'));

    final selected = aacStreams.isNotEmpty
        ? aacStreams.withHighestBitrate()
        : audioStreams.withHighestBitrate();

    final url = selected.url.toString();
    return url.isNotEmpty ? url : null;
  }

  void _cacheUrl(
    String videoId,
    String url, {
    String userAgent = kYouTubeVisionOsUserAgent,
    String clientName = 'VISIONOS',
  }) {
    if (_urlCache.length >= _maxCacheSize) {
      final oldest = _urlCache.keys.first;
      _urlCache.remove(oldest);
    }

    // Cache with ~1-hour expiry, respecting URL expire param if earlier
    DateTime expiresAt = DateTime.now().add(_cacheTtl);
    try {
      final uri = Uri.parse(url);
      final exp = uri.queryParameters['expire'];
      if (exp != null) {
        final secs = int.tryParse(exp);
        if (secs != null) {
          final urlExpiry = DateTime.fromMillisecondsSinceEpoch(secs * 1000)
              .subtract(const Duration(minutes: 3));
          if (urlExpiry.isBefore(expiresAt)) {
            expiresAt = urlExpiry;
          }
        }
      }
    } catch (_) {}

    _urlCache[videoId] = _CachedStream(
      url: url,
      userAgent: userAgent,
      clientName: clientName,
      expiresAt: expiresAt,
    );
    debugPrint(
      '[StreamCache] STORED $videoId (client=$clientName | TTL: ~1hr | expires: ${expiresAt.toIso8601String()} | cache size: ${_urlCache.length})',
    );
  }

  String? _extractVideoId(String input) {
    var clean = input.trim();
    if (clean.startsWith('youtube_')) {
      clean = clean.replaceFirst('youtube_', '');
    }
    if (clean.contains('watch?v=')) {
      return Uri.tryParse(clean)?.queryParameters['v'] ?? clean;
    }
    if (clean.contains('youtu.be/')) {
      final segs = Uri.tryParse(clean)?.pathSegments ?? [];
      return segs.isNotEmpty ? segs.last : clean;
    }
    return clean.isNotEmpty ? clean : null;
  }
}
