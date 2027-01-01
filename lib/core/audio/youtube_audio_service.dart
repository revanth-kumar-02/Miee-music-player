import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';
import '../../features/youtube/domain/youtube_model.dart';
import '../../features/youtube/domain/music_result_classifier.dart';
import '../../features/search/data/playback_source_resolver.dart';
import 'playback_diagnostics.dart';
import 'playback_experience_config.dart';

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
  final void Function(_ExplodeClientHandle handle)? onClosed;
  int _activeRefs = 0;
  bool _retired = false;
  bool _closed = false;

  _ExplodeClientHandle(this.client, {this.onClosed});

  int get activeRefs => _activeRefs;
  bool get isRetired => _retired;
  bool get isClosed => _closed;

  void acquire() {
    _activeRefs++;
  }

  void release() {
    if (_activeRefs > 0) _activeRefs--;
    _maybeClose();
  }

  void retire() {
    _retired = true;
    _maybeClose();
  }

  void _maybeClose() {
    if (!_closed && _retired && _activeRefs == 0) {
      _closed = true;
      client.close();
      onClosed?.call(this);
    }
  }
}

class _ClientCircuitState {
  int consecutiveFailures = 0;
  DateTime? openUntil;
  bool halfOpenProbeInFlight = false;

  bool canAttempt(DateTime now) {
    final until = openUntil;
    if (until == null) return true;
    if (now.isBefore(until)) return false;
    // Cooldown expired: allow a single half-open recovery probe.
    if (halfOpenProbeInFlight) return false;
    halfOpenProbeInFlight = true;
    return true;
  }

  void recordSuccess() {
    consecutiveFailures = 0;
    openUntil = null;
    halfOpenProbeInFlight = false;
  }

  void recordTransientFailure({
    required DateTime now,
    required int failureThreshold,
    required Duration cooldown,
  }) {
    if (halfOpenProbeInFlight) {
      // Recovery probe failed: immediately re-open for another cooldown.
      halfOpenProbeInFlight = false;
      openUntil = now.add(cooldown);
      return;
    }
    consecutiveFailures++;
    if (consecutiveFailures >= failureThreshold) {
      openUntil = now.add(cooldown);
    }
  }

  void recordNeutralFailure() {
    // Video-specific failures (e.g. unplayable/no audio) must not open or
    // permanently disable the client circuit, though they clear any probe flag.
    halfOpenProbeInFlight = false;
  }
}

/// Classified failure reason for a YouTube stream-resolution attempt.
class _ManifestConcurrencyLimitException implements Exception {
  const _ManifestConcurrencyLimitException();
  @override
  String toString() => 'Manifest concurrency limit reached';
}

enum StreamFailureReason {
  unplayable,
  timeout,
  rateLimited,
  forbidden,
  networkError,
  noAudioStreams,
  validationFailed,
  cancelled,
  unknown,
}

class _ResolveCancellationToken {
  bool isCancelled = false;
  final List<void Function()> _listeners = [];

  void addListener(void Function() listener) {
    if (isCancelled) {
      listener();
      return;
    }
    _listeners.add(listener);
  }

  void removeListener(void Function() listener) {
    _listeners.remove(listener);
  }

  void cancel() {
    if (isCancelled) return;
    isCancelled = true;
    final copy = List<void Function()>.of(_listeners);
    _listeners.clear();
    for (final listener in copy) {
      listener();
    }
  }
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

  /// Active playback audio quality preference applied to newly resolved YouTube streams.
  AudioQualityPreference preferredQuality = AudioQualityPreference.automatic;

  /// Actual bitrate (in kbps) of the most recently selected YouTube audio stream.
  int? _lastSelectedBitrateKbps;
  int? get lastSelectedBitrateKbps => _lastSelectedBitrateKbps;

  // ── Cache & in-flight deduplication ───────────────────────────────────────
  final Map<String, _CachedStream> _urlCache = {};
  final Map<String, Future<ResolvedYouTubeStream?>> _inFlight = {};
  final Map<String, _ResolveCancellationToken> _inFlightTokens = {};
  final Map<String, Set<Object>> _inFlightOwners = {};
  final Map<String, int> _inFlightUnownedCounts = {};
  final Map<String, YouTubeVideo> _queryCandidateCache = {};
  final Map<String, DateTime> _failedVideoIds = {};
  final Map<String, StreamFailureReason> _lastFailureReasons = {};
  static const Duration _failedVideoTtl = Duration(minutes: 5);

  /// Records [videoIdOrUrl] as recently failed so alternate resolution paths
  /// avoid re-selecting the same failing video ID.
  void markVideoFailed(String videoIdOrUrl) {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId == null || videoId.isEmpty) return;
    _failedVideoIds[videoId] = DateTime.now().add(_failedVideoTtl);
    _urlCache.remove(videoId);
  }

  /// Returns the classified failure reason from the most recent failed
  /// resolution attempt for [videoIdOrUrl], if any.
  StreamFailureReason? getLastFailureReason(String videoIdOrUrl) {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId == null || videoId.isEmpty) return null;
    return _lastFailureReasons[videoId];
  }

  /// Returns true when the last failure for [videoIdOrUrl] indicates a
  /// non-transient failure where immediately retrying the same video ID is
  /// unlikely to succeed (e.g. `VideoUnplayableException` or HTTP 403/410).
  bool isLastFailurePermanent(String videoIdOrUrl) {
    final reason = getLastFailureReason(videoIdOrUrl);
    return reason == StreamFailureReason.unplayable ||
        reason == StreamFailureReason.forbidden;
  }

  /// Returns true when immediately retrying the same [videoIdOrUrl] would
  /// waste budget without helping (permanent video failure OR all supported
  /// clients already timed out for this video).
  bool shouldSkipSameVideoRetry(String videoIdOrUrl) {
    final reason = getLastFailureReason(videoIdOrUrl);
    return reason == StreamFailureReason.unplayable ||
        reason == StreamFailureReason.forbidden ||
        reason == StreamFailureReason.timeout;
  }

  /// Cancels any active in-flight stream resolution for [videoIdOrUrl]
  /// unconditionally (for direct/unowned callers or teardown).
  void cancelResolution(String videoIdOrUrl) {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId == null || videoId.isEmpty) return;
    _inFlightOwners.remove(videoId);
    _inFlightUnownedCounts.remove(videoId);
    _inFlightTokens.remove(videoId)?.cancel();
    _inFlight.remove(videoId);
  }

  /// Releases [owner]'s interest in the in-flight resolution for
  /// [videoIdOrUrl]. Only cancels the underlying network operation when no
  /// other owned or unowned subscribers remain active.
  ///
  /// Returns `true` if the underlying resolution was cancelled.
  bool releaseResolution(String videoIdOrUrl, {required Object owner}) {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId == null || videoId.isEmpty) return false;
    final owners = _inFlightOwners[videoId];
    if (owners == null || !owners.remove(owner)) {
      return false;
    }
    final remainingUnowned = _inFlightUnownedCounts[videoId] ?? 0;
    if (owners.isNotEmpty || remainingUnowned > 0) {
      debugPrint(
          '[YouTubeAudioService] Released owner for $videoId (still active: owners=${owners.length}, unowned=$remainingUnowned)');
      return false;
    }
    _inFlightOwners.remove(videoId);
    _inFlightUnownedCounts.remove(videoId);
    _inFlightTokens.remove(videoId)?.cancel();
    _inFlight.remove(videoId);
    debugPrint(
        '[YouTubeAudioService] Cancelled unreferenced in-flight resolution for $videoId');
    return true;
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

  // ── youtube_explode_dart client & emergency safeguards ────────────────────
  static const int _kDefaultMaxActiveManifestOps = 4;
  static const int _kPrefetchReservedHeadroom = 2;
  static const int _kMaxRetiredHandles = 2;
  static const int _kCircuitFailureThreshold = 3;
  static const Duration _kTimeoutCircuitCooldown = Duration(seconds: 60);
  static const Duration _kRateLimitCircuitCooldown = Duration(seconds: 120);

  _ExplodeClientHandle? _ytHandle;
  final Set<_ExplodeClientHandle> _retiredHandles = {};
  final Map<String, _ClientCircuitState> _clientCircuits = {};
  int _activeManifestOps = 0;

  @visibleForTesting
  int maxActiveManifestOpsForTesting = _kDefaultMaxActiveManifestOps;

  @visibleForTesting
  DateTime Function() clockForTesting = DateTime.now;

  _ExplodeClientHandle _acquireExplodeHandle() {
    final handle = _ytHandle ??= _ExplodeClientHandle(
      explodeClientFactoryForTesting?.call() ?? YoutubeExplode(),
      onClosed: _retiredHandles.remove,
    );
    handle.acquire();
    return handle;
  }

  _ClientCircuitState _circuitFor(String clientName) =>
      _clientCircuits.putIfAbsent(clientName, _ClientCircuitState.new);

  @visibleForTesting
  YoutubeExplode Function()? explodeClientFactoryForTesting;

  @visibleForTesting
  int get activeExplodeRefsForTesting => _ytHandle?.activeRefs ?? 0;

  @visibleForTesting
  int get activeManifestOpsForTesting => _activeManifestOps;

  @visibleForTesting
  int get retiredHandleCountForTesting => _retiredHandles.length;

  @visibleForTesting
  bool isClientCircuitOpenForTesting(String clientName) {
    final state = _clientCircuits[clientName];
    if (state == null || state.openUntil == null) return false;
    return clockForTesting().isBefore(state.openUntil!);
  }

  @visibleForTesting
  void resetCircuitBreakersForTesting() {
    _clientCircuits.clear();
  }

  @visibleForTesting
  int get activeInFlightCountForTesting => _inFlight.length;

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
    maxActiveManifestOpsForTesting = _kDefaultMaxActiveManifestOps;
    clockForTesting = DateTime.now;
    platformOverrideForTesting = null;
    searchFetcherForTesting = null;
    explodeClientFactoryForTesting = null;
    _clientCircuits.clear();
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
    Object? owner,
    Duration? maxDuration,
    bool isPrefetch = false,
  }) {
    final videoId = _extractVideoId(videoIdOrUrl);
    if (videoId == null || videoId.isEmpty) {
      debugPrint('[YouTubeAudioService] Invalid video ID: "$videoIdOrUrl"');
      return Future.value(null);
    }

    // A forced refresh supersedes older work so retries cannot reuse its result.
    if (forceRefresh) {
      _inFlightOwners.remove(videoId);
      _inFlightUnownedCounts.remove(videoId);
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

    // Deduplicate concurrent in-flight resolution calls while tracking
    // active subscriber ownership so releasing one caller never aborts
    // shared work needed by another caller or prefetcher.
    if (!forceRefresh && _inFlight.containsKey(videoId)) {
      if (owner != null) {
        _inFlightOwners.putIfAbsent(videoId, () => <Object>{}).add(owner);
      } else {
        _inFlightUnownedCounts[videoId] =
            (_inFlightUnownedCounts[videoId] ?? 0) + 1;
      }
      debugPrint('[YouTubeAudioService] In-flight dedup for $videoId');
      return _inFlight[videoId]!;
    }

    final effectiveTimeout =
        (maxDuration != null && maxDuration < overallTimeoutForTesting)
            ? (maxDuration > Duration.zero ? maxDuration : Duration.zero)
            : overallTimeoutForTesting;
    if (effectiveTimeout <= Duration.zero) {
      _lastFailureReasons[videoId] = StreamFailureReason.timeout;
      return Future.value(null);
    }

    final cancelToken = _ResolveCancellationToken();
    _lastFailureReasons.remove(videoId);
    late final Future<ResolvedYouTubeStream?> future;
    future = _resolveStream(
      videoId,
      title: title,
      artist: artist,
      cancelToken: cancelToken,
      overallBudget: effectiveTimeout,
      isPrefetch: isPrefetch,
    ).timeout(
      effectiveTimeout,
      onTimeout: () {
        cancelToken.cancel();
        _lastFailureReasons.putIfAbsent(
            videoId, () => StreamFailureReason.timeout);
        debugPrint(
            '[YouTubeAudioService] Overall stream resolution timed out for $videoId');
        return null;
      },
    ).then((resolved) {
      final succeeded = resolved != null && resolved.url.isNotEmpty;
      if (succeeded) {
        _lastFailureReasons.remove(videoId);
      } else if (forceRefresh &&
          _lastFailureReasons[videoId] != StreamFailureReason.timeout) {
        // Avoid spawning extra replacement clients during timeout storms;
        // only recycle after a non-timeout forced refresh failure.
        cancelToken.cancel();
        _recycleExplodeClient();
      } else if (!succeeded) {
        cancelToken.cancel();
      }
      PlaybackDiagnostics().recordStreamResolutionEnd(
        videoId,
        fromCache: false,
        success: succeeded,
      );
      return resolved;
    }).whenComplete(() {
      if (identical(_inFlight[videoId], future)) {
        _inFlight.remove(videoId);
        _inFlightTokens.remove(videoId);
        _inFlightOwners.remove(videoId);
        _inFlightUnownedCounts.remove(videoId);
      }
    });

    _inFlight[videoId] = future;
    _inFlightTokens[videoId] = cancelToken;
    if (owner != null) {
      _inFlightOwners[videoId] = <Object>{owner};
      _inFlightUnownedCounts[videoId] = 0;
    } else {
      _inFlightOwners[videoId] = <Object>{};
      _inFlightUnownedCounts[videoId] = 1;
    }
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
      await getAudioStream(videoId, isPrefetch: true);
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
    if (videoId != null) {
      _lastFailureReasons.remove(videoId);
      if (_urlCache.containsKey(videoId)) {
        _urlCache.remove(videoId);
        debugPrint('[StreamCache] INVALIDATED $videoId');
      }
    }
  }

  void clearCache() {
    _urlCache.clear();
    for (final token in _inFlightTokens.values) {
      token.cancel();
    }
    _inFlightTokens.clear();
    _inFlight.clear();
    _inFlightOwners.clear();
    _inFlightUnownedCounts.clear();
    _queryCandidateCache.clear();
    _failedVideoIds.clear();
    _lastFailureReasons.clear();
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
    if (_retiredHandles.length >= _kMaxRetiredHandles) {
      debugPrint(
          '[YouTubeAudioService] Skipping client recycle (retired handles=${_retiredHandles.length} at cap)');
      return;
    }
    final previous = _ytHandle;
    if (previous != null) {
      _retiredHandles.add(previous);
      previous.retire();
    }
    _ytHandle = _ExplodeClientHandle(
      explodeClientFactoryForTesting?.call() ?? YoutubeExplode(),
      onClosed: _retiredHandles.remove,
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
    required bool isPrefetch,
  }) async {
    final limit = isPrefetch
        ? (maxActiveManifestOpsForTesting - _kPrefetchReservedHeadroom)
            .clamp(1, maxActiveManifestOpsForTesting)
        : maxActiveManifestOpsForTesting;
    if (_activeManifestOps >= limit) {
      debugPrint(
          '[YouTubeAudioService] Manifest concurrency cap reached ($_activeManifestOps/$limit, prefetch=$isPrefetch) for $videoId');
      throw const _ManifestConcurrencyLimitException();
    }

    _activeManifestOps++;
    handle.acquire();
    final Future<StreamManifest?> rawFuture = manifestFetcherForTesting != null
        ? manifestFetcherForTesting!(videoId, ytClients)
        : handle.client.videos.streamsClient
            .getManifest(videoId, ytClients: ytClients);
    // Track actual unresolved socket lifetime, not just the timeout wrapper.
    rawFuture.whenComplete(() {
      if (_activeManifestOps > 0) _activeManifestOps--;
      handle.release();
    }).ignore();

    return rawFuture.timeout(timeout);
  }

  StreamFailureReason _classifyFailure(Object error) {
    if (error is _ManifestConcurrencyLimitException) {
      return StreamFailureReason.rateLimited;
    }
    if (error is VideoUnplayableException ||
        error is VideoUnavailableException) {
      // YouTube's bot-challenge response is client-specific (e.g. ANDROID_VR
      // may reject while VISIONOS succeeds), so treat it as rate-limited
      // rather than permanently unplayable.
      final msg = error.toString().toLowerCase();
      if (msg.contains('not a bot') || msg.contains('sign in to confirm')) {
        return StreamFailureReason.rateLimited;
      }
      return StreamFailureReason.unplayable;
    }
    if (error is TimeoutException) {
      return StreamFailureReason.timeout;
    }
    if (error is DioException) {
      if (error.type == DioExceptionType.cancel) {
        return StreamFailureReason.cancelled;
      }
      final status = error.response?.statusCode;
      if (status == 429) return StreamFailureReason.rateLimited;
      if (status == 403 || status == 410) return StreamFailureReason.forbidden;
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout) {
        return StreamFailureReason.timeout;
      }
      return StreamFailureReason.networkError;
    }
    final text = error.toString().toLowerCase();
    if (text.contains('429') || text.contains('too many requests')) {
      return StreamFailureReason.rateLimited;
    }
    if (text.contains('403') || text.contains('410')) {
      return StreamFailureReason.forbidden;
    }
    if (text.contains('socketexception') ||
        text.contains('handshakeexception') ||
        text.contains('network')) {
      return StreamFailureReason.networkError;
    }
    return StreamFailureReason.unknown;
  }

  Future<bool> _validateFallbackStreamUrl(
    String url, {
    required String userAgent,
    required String clientName,
    Duration? timeout,
    _ResolveCancellationToken? cancelToken,
    void Function(StreamFailureReason reason)? onFailure,
  }) async {
    if (!isUrlValid(url)) {
      onFailure?.call(StreamFailureReason.validationFailed);
      return false;
    }
    if (fallbackReadabilityValidatorForTesting != null) {
      final ok = await fallbackReadabilityValidatorForTesting!(url, userAgent);
      if (!ok) onFailure?.call(StreamFailureReason.validationFailed);
      return ok;
    }
    if (kIsWeb) return true;
    final budget = timeout != null && timeout < const Duration(seconds: 5)
        ? (timeout > Duration.zero ? timeout : const Duration(milliseconds: 1))
        : const Duration(seconds: 5);
    final dioCancel = CancelToken();
    void cancelDio() {
      if (!dioCancel.isCancelled) {
        dioCancel.cancel('Stream validation cancelled');
      }
    }

    cancelToken?.addListener(cancelDio);
    final deadlineTimer = Timer(budget, cancelDio);
    final dio = Dio(BaseOptions(
      connectTimeout: budget,
      receiveTimeout: budget,
      followRedirects: false,
      validateStatus: (_) => true,
    ));
    try {
      var currentUrl = url;
      for (var hop = 0; hop < 5; hop++) {
        if (dioCancel.isCancelled) {
          onFailure?.call(StreamFailureReason.timeout);
          return false;
        }
        final res = await dio.get<ResponseBody>(
          currentUrl,
          cancelToken: dioCancel,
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
        if (status == 429) {
          debugPrint(
            '[YouTubeAudioService] Rejected $clientName fallback stream: HTTP $status',
          );
          onFailure?.call(StreamFailureReason.rateLimited);
          return false;
        }
        if (status == 403 || status == 410 || status < 200 || status >= 400) {
          debugPrint(
            '[YouTubeAudioService] Rejected $clientName fallback stream: HTTP $status',
          );
          onFailure?.call(
            (status == 403 || status == 410)
                ? StreamFailureReason.forbidden
                : StreamFailureReason.validationFailed,
          );
          return false;
        }
        final ok = status == 200 || status == 206;
        if (!ok) onFailure?.call(StreamFailureReason.validationFailed);
        return ok;
      }
      debugPrint(
        '[YouTubeAudioService] Rejected $clientName fallback stream: too many redirects',
      );
      onFailure?.call(StreamFailureReason.validationFailed);
      return false;
    } catch (e) {
      debugPrint(
        '[YouTubeAudioService] $clientName fallback readability check failed: $e',
      );
      onFailure?.call(_classifyFailure(e));
      return false;
    } finally {
      deadlineTimer.cancel();
      cancelToken?.removeListener(cancelDio);
      dio.close();
    }
  }

  Future<ResolvedYouTubeStream?> _resolveStream(
    String videoId, {
    String? title,
    String? artist,
    _ResolveCancellationToken? cancelToken,
    Duration? overallBudget,
    bool isPrefetch = false,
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
            if (streamUrl != null &&
                streamUrl.isNotEmpty &&
                isUrlValid(streamUrl)) {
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
    final effectiveBudget = overallBudget ?? overallTimeoutForTesting;
    final deadline = DateTime.now().add(effectiveBudget);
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
      // Prioritize VISIONOS first across platforms because it succeeds with
      // HTTP 206 audio streams on music videos where ANDROID_SDKLESS hangs
      // and ANDROID_VR returns client-specific bot-check errors. All existing
      // Android clients remain as fallbacks inside the unchanged 20s deadline:
      //   8s (VISIONOS) + 4s (ANDROID_SDKLESS) + 4s (ANDROID_VR) + 4s (DEFAULT) = 20s.
      // Fast unit-test overrides (< 4s) clamp VISIONOS to clientTimeoutForTesting.
      final visionOsTimeout =
          clientTimeoutForTesting >= const Duration(seconds: 4)
              ? const Duration(seconds: 8)
              : clientTimeoutForTesting;
      final fallbackAttempts =
          <(List<YoutubeApiClient>?, String, String?, Duration)>[
        (
          [kVisionOsClient],
          'VISIONOS',
          kYouTubeVisionOsUserAgent,
          visionOsTimeout
        ),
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
            [YoutubeApiClient.ios],
            'IOS',
            kYouTubeIosUserAgent,
            clientTimeoutForTesting
          ),
        (null, 'DEFAULT_MANIFEST', null, clientTimeoutForTesting),
      ];

      final attemptFailures = <StreamFailureReason>[];
      var skippedByCircuit = 0;
      for (final attempt in fallbackAttempts) {
        final rem = remainingBudget();
        if (rem == null) {
          debugPrint(
              '[YouTubeAudioService] Stopping fallback attempts for $videoId (cancelled or budget exhausted)');
          if (cancelToken?.isCancelled ?? false) {
            attemptFailures.add(StreamFailureReason.cancelled);
          } else {
            attemptFailures.add(StreamFailureReason.timeout);
          }
          break;
        }
        final clientName = attempt.$2;
        final circuit = _circuitFor(clientName);
        if (!circuit.canAttempt(clockForTesting())) {
          skippedByCircuit++;
          debugPrint(
              '[YouTubeAudioService] Skipping $clientName for $videoId (circuit open)');
          continue;
        }
        StreamFailureReason? attemptFailure;
        final fallback = await _tryFallbackClient(
          videoId,
          ytClients: attempt.$1,
          clientName: clientName,
          explicitUserAgent: attempt.$3,
          timeout: clampTimeout(attempt.$4, rem),
          handle: handle,
          cancelToken: cancelToken,
          isPrefetch: isPrefetch,
          onFailure: (reason) => attemptFailure = reason,
        );
        if (cancelToken?.isCancelled ?? false) {
          attemptFailures.add(StreamFailureReason.cancelled);
          circuit.recordNeutralFailure();
          break;
        }
        if (fallback != null) {
          circuit.recordSuccess();
          _lastFailureReasons.remove(videoId);
          return fallback;
        }
        if (attemptFailure != null) {
          attemptFailures.add(attemptFailure!);
          if (attemptFailure == StreamFailureReason.timeout) {
            circuit.recordTransientFailure(
              now: clockForTesting(),
              failureThreshold: _kCircuitFailureThreshold,
              cooldown: _kTimeoutCircuitCooldown,
            );
          } else if (attemptFailure == StreamFailureReason.rateLimited) {
            circuit.recordTransientFailure(
              now: clockForTesting(),
              failureThreshold: _kCircuitFailureThreshold,
              cooldown: _kRateLimitCircuitCooldown,
            );
          } else {
            circuit.recordNeutralFailure();
          }
        } else {
          circuit.recordNeutralFailure();
        }
      }

      if (attemptFailures.isEmpty && skippedByCircuit > 0) {
        _lastFailureReasons[videoId] = StreamFailureReason.timeout;
      } else if (attemptFailures.isNotEmpty) {
        final allPermanent = attemptFailures.every(
          (r) =>
              r == StreamFailureReason.unplayable ||
              r == StreamFailureReason.forbidden,
        );
        if (allPermanent ||
            attemptFailures.contains(StreamFailureReason.unplayable)) {
          _lastFailureReasons[videoId] =
              attemptFailures.contains(StreamFailureReason.unplayable)
                  ? StreamFailureReason.unplayable
                  : StreamFailureReason.forbidden;
        } else {
          _lastFailureReasons[videoId] = attemptFailures.last;
        }
      }

      debugPrint(
          '[YouTubeAudioService] Stream resolution failed for $videoId (reason=${_lastFailureReasons[videoId]?.name ?? "unknown"}, activeOps=$_activeManifestOps)');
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
    required bool isPrefetch,
    String? explicitUserAgent,
    void Function(StreamFailureReason reason)? onFailure,
  }) async {
    final attemptDeadline = DateTime.now().add(timeout);
    try {
      debugPrint(
          '[YouTubeAudioService] Client attempt videoId=$videoId client=$clientName');
      final manifest = await _fetchManifest(
        videoId,
        ytClients,
        timeout,
        handle: handle,
        isPrefetch: isPrefetch,
      );
      final streamUrl = manifest != null ? _selectBestAudioUrl(manifest) : null;
      if (streamUrl == null || streamUrl.isEmpty) {
        onFailure?.call(StreamFailureReason.noAudioStreams);
        return null;
      }

      final ua = explicitUserAgent ?? inferUserAgentForUrl(streamUrl);
      final remaining = attemptDeadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        onFailure?.call(StreamFailureReason.timeout);
        return null;
      }
      final readable = await _validateFallbackStreamUrl(
        streamUrl,
        userAgent: ua,
        clientName: clientName,
        timeout: remaining,
        cancelToken: cancelToken,
        onFailure: onFailure,
      ).timeout(remaining, onTimeout: () {
        onFailure?.call(StreamFailureReason.timeout);
        return false;
      });
      if (!readable) return null;

      if (DateTime.now().isAfter(attemptDeadline)) {
        onFailure?.call(StreamFailureReason.timeout);
        return null;
      }
      if (cancelToken?.isCancelled ?? false) {
        onFailure?.call(StreamFailureReason.cancelled);
        return null;
      }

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
      final reason = _classifyFailure(e);
      onFailure?.call(reason);
      debugPrint(
          '[YouTubeAudioService] Client failure videoId=$videoId client=$clientName reason=${e.runtimeType} (${reason.name}): $e');
      return null;
    }
  }

  String? _selectBestAudioUrl(StreamManifest manifest) {
    final audioStreams = manifest.audioOnly;
    if (audioStreams.isEmpty) return null;

    final aacStreams = audioStreams
        .where((s) =>
            s.container.name.toLowerCase() == 'm4a' ||
            s.container.name.toLowerCase() == 'mp4' ||
            s.audioCodec.toLowerCase().contains('mp4a') ||
            s.audioCodec.toLowerCase().contains('aac'))
        .toList();

    final pool = aacStreams.isNotEmpty ? aacStreams : audioStreams.toList();
    final selected = selectAudioStreamForQuality(pool, preferredQuality);
    _lastSelectedBitrateKbps = (selected.bitrate.bitsPerSecond / 1000).round();

    final url = selected.url.toString();
    return url.isNotEmpty ? url : null;
  }

  /// Selects an audio-only stream matching [quality] from [pool] without
  /// pretending an unsupported bitrate exists.
  @visibleForTesting
  static AudioStreamInfo selectAudioStreamForQuality(
    List<AudioStreamInfo> pool,
    AudioQualityPreference quality,
  ) {
    final sorted = List<AudioStreamInfo>.from(pool)
      ..sort(
          (a, b) => a.bitrate.bitsPerSecond.compareTo(b.bitrate.bitsPerSecond));
    switch (quality) {
      case AudioQualityPreference.low:
        return sorted.first;
      case AudioQualityPreference.normal:
        const targetBps = 128000;
        sorted.sort((a, b) => (a.bitrate.bitsPerSecond - targetBps)
            .abs()
            .compareTo((b.bitrate.bitsPerSecond - targetBps).abs()));
        return sorted.first;
      case AudioQualityPreference.high:
      case AudioQualityPreference.automatic:
        return sorted.last;
    }
  }

  void _cacheUrl(
    String videoId,
    String url, {
    String userAgent = kYouTubeVisionOsUserAgent,
    String clientName = 'VISIONOS',
  }) {
    if (!_urlCache.containsKey(videoId) && _urlCache.length >= _maxCacheSize) {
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
