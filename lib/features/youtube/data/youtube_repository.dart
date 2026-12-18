import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart' as yte;
import '../../../core/network/network_request_coordinator.dart';
import '../domain/youtube_model.dart';
import '../domain/youtube_metadata_cleaner.dart';
import '../domain/youtube_failures.dart';
import '../domain/music_result_classifier.dart';
import '../../search/domain/search_deduplicator.dart';
import '../../search/domain/search_diagnostics.dart';
import '../../search/domain/query_relevance_evaluator.dart';
import '../../onboarding/data/artist_discovery_repository.dart';
import '../../search/domain/artist_classifier.dart';
import '../../search/domain/online_playlist.dart';
import '../../onboarding/domain/artist_model.dart';
import 'youtube_data_source.dart';
import 'web_music_discovery_source.dart';

enum _ExplodeFailureKind {
  redirectOrAbuse,
  structural,
  transient,
}

/// Repository responsible for searching YouTube via YouTube Data API v3,
/// falling back to WebMusicDiscoverySource on web (to respect browser CORS),
/// or falling back to YoutubeExplode on native platforms when no API key is configured.
class YouTubeRepository {
  final YouTubeDataSource _dataSource;
  final WebMusicDiscoverySource _webDiscoverySource;

  /// In-memory search cache (bounded to 50 queries, keyed lowercase)
  final Map<String, List<YouTubeVideo>> _searchCache = {};
  final Map<String, Future<List<YouTubeVideo>>> _inFlightSearches = {};
  final Map<String, CancelToken?> _inFlightCancelTokens = {};
  final Map<String, int> _searchGenerations = {};
  // YoutubeExplode has no transport cancellation handle. Keep unresolved
  // timed-out operations bounded across queries and caller cancellations.
  int _activeExplodeOperations = 0;
  static const int _maxActiveExplodeOperations = 2;
  final Map<String, List<ArtistModel>> _artistSearchCache = {};
  final Map<String, List<OnlinePlaylist>> _playlistSearchCache = {};
  final Map<String, List<YouTubeVideo>> _playlistVideosCache = {};
  final Map<String, Future<List<YouTubeVideo>>> _inFlightPlaylistVideoFetches =
      {};
  final Map<String, CancelToken?> _inFlightPlaylistVideoCancelTokens = {};
  static const int _maxCacheSize = 50;
  int _activePlaylistExplodeOperations = 0;
  static const int _maxActivePlaylistExplodeOperations = 2;
  final Duration _playlistSearchTimeout;
  final Duration _playlistVideosTimeout;
  final Dio Function() _playlistDioFactory;
  final Future<List<OnlinePlaylist>> Function(String query)?
      _playlistSearchOverride;

  /// Circuit breaker state for structural YoutubeExplode InnerTube parse failures
  /// (e.g. NoSuchMethodError: getT) and redirect/anti-abuse blocks (`google_abuse`,
  /// `Redirect limit exceeded`, HTTP 429).
  final Duration explodeCircuitCooldown;
  final Duration explodeRedirectCooldown;
  final Duration explodeRetryDelay;
  final Duration webDiscoveryCooldown;
  final Duration _searchTimeout;
  final Duration _explodeAttemptTimeout;
  final Duration _webFallbackTimeout;
  final DateTime Function() _now;
  final Future<List<YouTubeVideo>> Function(String query, {int page})?
      _explodeSearchOverride;
  DateTime? _explodeCircuitOpenUntil;
  DateTime? _webDiscoveryOpenUntil;

  /// Whether the YoutubeExplode search circuit breaker is currently open.
  bool get isExplodeCircuitOpen =>
      _explodeCircuitOpenUntil != null &&
      _now().isBefore(_explodeCircuitOpenUntil!);

  /// Whether the fallback discovery circuit breaker is currently open.
  bool get isWebDiscoveryCircuitOpen =>
      _webDiscoveryOpenUntil != null &&
      _now().isBefore(_webDiscoveryOpenUntil!);

  /// Active search lists to support continuous pagination across batches
  final Map<String, yte.VideoSearchList> _activeSearchLists = {};
  yte.YoutubeExplode? _sharedYt;
  yte.YoutubeExplode get _yt => _sharedYt ??= yte.YoutubeExplode();

  YouTubeRepository({
    YouTubeDataSource? dataSource,
    WebMusicDiscoverySource? webDiscoverySource,
    this.explodeCircuitCooldown = const Duration(minutes: 5),
    this.explodeRedirectCooldown = const Duration(minutes: 3),
    this.explodeRetryDelay = const Duration(milliseconds: 250),
    this.webDiscoveryCooldown = const Duration(seconds: 30),
    Duration searchTimeout = const Duration(seconds: 14),
    Duration explodeAttemptTimeout = const Duration(seconds: 5),
    Duration webFallbackTimeout = const Duration(seconds: 7),
    DateTime Function()? now,
    Future<List<YouTubeVideo>> Function(String query, {int page})?
        explodeSearchOverride,
    Dio Function()? playlistDioFactory,
    Duration playlistSearchTimeout = const Duration(milliseconds: 1800),
    Duration playlistVideosTimeout = const Duration(milliseconds: 2300),
    Future<List<OnlinePlaylist>> Function(String query)? playlistSearchOverride,
  })  : _dataSource = dataSource ?? YouTubeDataSource(),
        _webDiscoverySource = webDiscoverySource ?? WebMusicDiscoverySource(),
        _now = now ?? DateTime.now,
        _searchTimeout = searchTimeout,
        _explodeAttemptTimeout = explodeAttemptTimeout,
        _webFallbackTimeout = webFallbackTimeout,
        _explodeSearchOverride = explodeSearchOverride,
        _playlistDioFactory = playlistDioFactory ?? _createPlaylistDio,
        _playlistSearchTimeout = playlistSearchTimeout,
        _playlistVideosTimeout = playlistVideosTimeout,
        _playlistSearchOverride = playlistSearchOverride;

  static Dio _createPlaylistDio() => Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 2),
          receiveTimeout: const Duration(seconds: 2),
        ),
      );

  static void _throwIfPlaylistCancelled(CancelToken? cancelToken) {
    if (cancelToken?.isCancelled ?? false) {
      throw cancelToken!.cancelError ??
          DioException.requestCancelled(
            requestOptions: RequestOptions(path: '/playlist'),
            reason: 'Playlist request cancelled',
          );
    }
  }

  static CancelToken _playlistChildToken(CancelToken? parent) {
    final child = CancelToken();
    if (parent != null) {
      unawaited(parent.whenCancel.then((error) {
        if (!child.isCancelled) child.cancel(error);
      }));
    }
    return child;
  }

  /// Searches for music tracks matching [query].
  ///
  /// Supports progressive pagination via [page]:
  /// - page 1 checks in-memory cache or performs initial search.
  /// - page > 1 advances pagination via [SearchList.nextPage] or query continuation variants,
  ///   bypassing the initial page-1 cache.
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    NetworkPriority priority = NetworkPriority.userSearch,
    CancelToken? cancelToken,
  }) async {
    final cleanQuery = query.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (cleanQuery.isEmpty) return [];
    if (cancelToken?.isCancelled ?? false) return const [];

    final normQuery = cleanQuery.toLowerCase();
    final cacheKey = page == 1 ? normQuery : '$normQuery:p$page';

    if (!forceFresh && _searchCache.containsKey(cacheKey)) {
      debugPrint('YouTubeRepository: Cache hit for "$cleanQuery" (p$page)');
      final cached = _searchCache[cacheKey]!;
      if (page == 1) {
        final validCached = MusicResultClassifier.filterAndRankMusicTracks(
            cached,
            query: cleanQuery,
            individualOnly: true);
        if (validCached.isNotEmpty) {
          return validCached;
        }
        _searchCache.remove(cacheKey);
      } else if (cached.isNotEmpty) {
        return cached;
      } else {
        _searchCache.remove(cacheKey);
      }
    }

    final currentInFlight = _inFlightSearches[cacheKey];
    final currentToken = _inFlightCancelTokens[cacheKey];
    if (!forceFresh &&
        currentInFlight != null &&
        !(currentToken?.isCancelled ?? false)) {
      if (cancelToken == null) return await currentInFlight;
      return await Future.any<List<YouTubeVideo>>([
        currentInFlight,
        cancelToken.whenCancel.then((_) => const <YouTubeVideo>[]),
      ]);
    }

    final stopwatch = Stopwatch()..start();
    final generation = (_searchGenerations[cacheKey] ?? 0) + 1;
    _searchGenerations[cacheKey] = generation;
    final requestToken = CancelToken();
    if (cancelToken != null) {
      unawaited(cancelToken.whenCancel.then((reason) {
        if (!requestToken.isCancelled) requestToken.cancel(reason);
      }));
    }
    final future = NetworkRequestCoordinator.instance.run<List<YouTubeVideo>>(
      () => _executeSearch(cleanQuery,
          page: page,
          cacheKey: cacheKey,
          cancelToken: requestToken,
          deadline: stopwatch,
          generation: generation),
      priority: priority,
    );
    _inFlightSearches[cacheKey] = future;
    _inFlightCancelTokens[cacheKey] = requestToken;

    try {
      final boundedFuture = future.timeout(_searchTimeout, onTimeout: () {
        if (!requestToken.isCancelled) {
          requestToken.cancel('YouTube search deadline expired');
        }
        throw TimeoutException('YouTube search deadline expired');
      });
      final results = cancelToken == null
          ? await boundedFuture
          : await Future.any<List<YouTubeVideo>>([
              boundedFuture,
              cancelToken.whenCancel.then((_) => const <YouTubeVideo>[]),
            ]);
      if (requestToken.isCancelled || stopwatch.elapsed >= _searchTimeout) {
        return const [];
      }
      return results;
    } on TimeoutException {
      return const [];
    } finally {
      if (!requestToken.isCancelled) {
        requestToken.cancel('YouTube search finished');
      }
      if (identical(_inFlightSearches[cacheKey], future)) {
        // ignore: unawaited_futures
        _inFlightSearches.remove(cacheKey);
        _inFlightCancelTokens.remove(cacheKey);
        if (_searchGenerations[cacheKey] == generation) {
          _searchGenerations.remove(cacheKey);
        }
      }
    }
  }

  Future<List<YouTubeVideo>> _executeSearch(
    String cleanQuery, {
    required int page,
    required String cacheKey,
    required CancelToken? cancelToken,
    required Stopwatch deadline,
    required int generation,
  }) async {
    if (cancelToken?.isCancelled ?? false) return const [];
    List<YouTubeVideo> results = [];

    // 1. Primary: YouTube Data API v3 if configured
    final dataApiToken = CancelToken();
    if (cancelToken != null) {
      unawaited(cancelToken.whenCancel.then((reason) {
        if (!dataApiToken.isCancelled) dataApiToken.cancel(reason);
      }));
    }
    if (_dataSource.isConfigured) {
      try {
        debugPrint(
            'YouTubeRepository: Searching YouTube Data API v3 for "$cleanQuery" (p$page)');
        results =
            await _searchWithDataApi(cleanQuery, cancelToken: dataApiToken)
                .timeout(_remaining(deadline), onTimeout: () {
          if (!dataApiToken.isCancelled) dataApiToken.cancel('Search deadline');
          throw TimeoutException('YouTube Data API search deadline expired');
        });
        if (cancelToken?.isCancelled ?? false) return const [];
      } catch (e) {
        if (cancelToken?.isCancelled ?? false) return const [];
        debugPrint(
            'YouTubeRepository: Data API search failed ($e), falling back to alternative discovery');
        results = [];
      }
    }
    if (!dataApiToken.isCancelled) {
      dataApiToken.cancel('Data API leg finished');
    }
    if (_remaining(deadline) <= Duration.zero) return const [];

    // 2. Secondary: WebMusicDiscoverySource on web (CORS-safe) or YoutubeExplode on native
    if (results.isEmpty) {
      if (kIsWeb) {
        debugPrint(
            '[YouTubeRepository] Web environment detected. Direct browser scraping of youtube.com is restricted by browser CORS policy.');
        try {
          debugPrint(
              '[YouTubeRepository] Querying WebMusicDiscoverySource for "$cleanQuery"');
          results = await _webDiscoverySource.searchVideos(
            cleanQuery,
            cancelToken: cancelToken,
            timeout: _boundedFallbackTimeout(deadline),
          );
        } catch (e) {
          if (cancelToken?.isCancelled ?? false) return const [];
          debugPrint(
              '[YouTubeRepository] WebMusicDiscoverySource search failed ($e)');
          throw YouTubeSearchFailure(
              'Web music discovery failed for "$cleanQuery": $e');
        }
      } else {
        final bypassExplode = isExplodeCircuitOpen;
        Object? primaryFailure;
        if (bypassExplode) {
          debugPrint(
              '[YouTubeRepository] Explode circuit open; bypassing to WebMusicDiscoverySource for "$cleanQuery"');
        } else {
          if (_explodeCircuitOpenUntil != null) {
            // Cooldown expired: allow controlled retry
            _explodeCircuitOpenUntil = null;
          }
          try {
            debugPrint(
                'YouTubeRepository: Searching YouTube via YoutubeExplode for "$cleanQuery" (p$page)');
            results = await _searchWithExplode(
              cleanQuery,
              page: page,
              cancelToken: cancelToken,
            );
          } catch (e, stack) {
            if (cancelToken?.isCancelled ?? false) return const [];
            primaryFailure = e;
            debugPrint('YouTubeRepository: YoutubeExplode search failed ($e)');
            if (kDebugMode) debugPrintStack(stackTrace: stack);
          }
        }

        // Fallback to WebMusicDiscoverySource if Explode returned 0 candidates or circuit is open
        if (results.isEmpty) {
          if (isWebDiscoveryCircuitOpen) {
            if (primaryFailure != null) {
              throw YouTubeSearchFailure(
                'YouTube primary search failed: $primaryFailure',
              );
            }
            debugPrint(
                '[YouTubeRepository] WebMusicDiscoverySource circuit open; skipping duplicate failing fallback for "$cleanQuery"');
          } else {
            if (_webDiscoveryOpenUntil != null) {
              _webDiscoveryOpenUntil = null;
            }
            try {
              debugPrint(
                  'YouTubeRepository: Falling back to WebMusicDiscoverySource for "$cleanQuery"');
              final remaining = _remaining(deadline);
              if (remaining <= Duration.zero) {
                throw TimeoutException(
                    'Search deadline expired before fallback');
              }
              results = await _webDiscoverySource.searchVideos(
                cleanQuery,
                cancelToken: cancelToken,
                timeout: remaining < _webFallbackTimeout
                    ? remaining
                    : _webFallbackTimeout,
              );
            } catch (e) {
              if (cancelToken?.isCancelled ?? false) return const [];
              if (primaryFailure != null) {
                throw YouTubeSearchFailure(
                  'YouTube primary search failed ($primaryFailure) and fallback failed ($e)',
                );
              }
              _webDiscoveryOpenUntil = _now().add(webDiscoveryCooldown);
              debugPrint(
                  'YouTubeRepository: WebMusicDiscoverySource fallback failed ($e); cooling down ${webDiscoveryCooldown.inSeconds}s');
            }
          }
        }
      }
    }

    if (cancelToken?.isCancelled ?? false) return const [];

    // Filter out non-music entertainment and prioritize verified music releases
    final validResults = MusicResultClassifier.filterAndRankMusicTracks(
      results,
      query: cleanQuery,
      individualOnly: true,
      traceDiagnostics: true,
    );

    if (validResults.isNotEmpty) {
      if (_searchCache.length >= _maxCacheSize) {
        _searchCache.remove(_searchCache.keys.first);
      }
      if (!(cancelToken?.isCancelled ?? false) &&
          _searchGenerations[cacheKey] == generation) {
        _searchCache[cacheKey] = validResults;
      }
    }

    return validResults;
  }

  Duration _remaining(Stopwatch stopwatch) {
    final remaining = _searchTimeout - stopwatch.elapsed;
    return remaining.isNegative ? Duration.zero : remaining;
  }

  Duration _boundedFallbackTimeout(Stopwatch stopwatch) {
    final remaining = _remaining(stopwatch);
    return remaining < _webFallbackTimeout ? remaining : _webFallbackTimeout;
  }

  /// Fetches an un-exhausted batch of verified music tracks for [artistName].
  ///
  /// Supports progressive pagination via [page]. Each subsequent page
  /// retrieves fresh tracks via provider continuation or curated artist discovery
  /// without repeating the initial 15 songs.
  Future<List<YouTubeVideo>> getArtistTracks(
    String artistName, {
    int page = 1,
    int limit = 15,
    List<String> preferredLanguages = const [],
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async {
    final cleanArtist = artistName.trim();
    if (cleanArtist.isEmpty) return const [];

    final candidateVideos = <YouTubeVideo>[];
    final topLang =
        preferredLanguages.isNotEmpty ? preferredLanguages.first : null;

    // 1. Language-targeted query on page 1 whenever a primary language is set
    if (page == 1 && topLang != null && topLang.trim().isNotEmpty) {
      final langVideos = await search(
        '$cleanArtist ${topLang.trim()} songs',
        page: 1,
        priority: priority,
      );
      candidateVideos.addAll(langVideos);
    }

    // 2. Fetch page of artist songs
    final mainVideos = await search(
      '$cleanArtist songs',
      page: page,
      forceFresh: page > 1,
      priority: priority,
    );
    candidateVideos.addAll(mainVideos);

    // 3. If page > 1, filter out tracks already returned in earlier pages for this artist
    List<YouTubeVideo> filteredCandidates = candidateVideos;
    if (page > 1) {
      final priorIds = <String>{};
      for (int p = 1; p < page; p++) {
        final priorKey = '$cleanArtist songs:p$p';
        final priorList = _searchCache[priorKey] ??
            (p == 1 ? _searchCache['$cleanArtist songs'] : null);
        if (priorList != null) {
          priorIds.addAll(priorList.map((v) => v.id));
        }
      }
      if (priorIds.isNotEmpty) {
        filteredCandidates =
            candidateVideos.where((v) => !priorIds.contains(v.id)).toList();
      }
    }

    // 4. If page > 1 and candidate count is small, supplement with query variant
    if (page > 1 && filteredCandidates.length < (limit ~/ 2)) {
      final variantQuery = _getQueryVariantForPage(cleanArtist, page);
      final variantVideos = await search(variantQuery, page: 1);
      filteredCandidates.addAll(variantVideos);
    }

    // Deduplicate and rank for this artist
    final deduplicated = SearchDeduplicator.deduplicateAndRank(
      filteredCandidates,
      query: cleanArtist,
      config: const SearchRankingConfig(filterDerivativeEdits: true),
    );

    return deduplicated.take(limit).toList();
  }

  /// Fetches diverse, high-relevance upcoming tracks seeded by [seedVideo].
  ///
  /// Excludes the seed track itself and any redundant uploads of the same canonical song.
  /// Deduplicates upcoming recommendations so the user receives a varied listening queue.
  Future<List<YouTubeVideo>> getRelatedTracks(
    YouTubeVideo seedVideo, {
    int limit = 15,
  }) async {
    final candidateTracks = <YouTubeVideo>[];

    // 1. Primary: Try YouTubeExplode getRelatedVideos on native platforms (bounded)
    if (!kIsWeb) {
      final yt = yte.YoutubeExplode();
      try {
        final video = await yt.videos
            .get(seedVideo.id)
            .timeout(const Duration(seconds: 5));
        final related = await yt.videos
            .getRelatedVideos(video)
            .timeout(const Duration(seconds: 5));
        if (related != null && related.isNotEmpty) {
          for (final rel in related) {
            final relId = rel.id.value;
            if (relId.isEmpty || relId == seedVideo.id) continue;

            final durationStr = rel.duration != null
                ? '${rel.duration!.inMinutes}:${(rel.duration!.inSeconds % 60).toString().padLeft(2, '0')}'
                : '';

            final cleaned = YouTubeMetadataCleaner.clean(
              rawTitle: rel.title,
              rawChannel: rel.author,
            );

            final candidate = YouTubeVideo(
              id: relId,
              title: cleaned.title,
              channelTitle: cleaned.artist,
              thumbnailUrl: rel.thumbnails.highResUrl.isNotEmpty
                  ? rel.thumbnails.highResUrl
                  : (rel.thumbnails.mediumResUrl.isNotEmpty
                      ? rel.thumbnails.mediumResUrl
                      : 'https://i.ytimg.com/vi/$relId/hqdefault.jpg'),
              duration: durationStr,
              viewCount: _formatViewCount(rel.engagement.viewCount),
              rawTitle: rel.title,
              rawChannelTitle: rel.author,
              rawViewCount: rel.engagement.viewCount,
            );

            if (MusicResultClassifier.isValidIndividualSong(candidate)) {
              candidateTracks.add(candidate);
            }
          }
        }
      } catch (e) {
        debugPrint(
            '[YouTubeRepository] getRelatedVideos failed ($e), proceeding to query-based discovery');
      } finally {
        yt.close();
      }
    }

    // 2. Secondary fallback: Search for related music by primary credited artist if we need more candidates.
    // Strictly do NOT search for the song title alone, as that returns unrelated songs by different artists.
    if (candidateTracks.length < 5) {
      try {
        final rawArtist = seedVideo.channelTitle.isNotEmpty
            ? seedVideo.channelTitle
            : seedVideo.artist;
        final artistQuery = _primarySearchArtist(rawArtist);
        if (artistQuery.isNotEmpty) {
          final query = '$artistQuery songs';
          final searchResults = await search(query).timeout(
            const Duration(seconds: 5),
            onTimeout: () => <YouTubeVideo>[],
          );
          candidateTracks.addAll(searchResults);
        }
      } on TimeoutException catch (e) {
        debugPrint('[YouTubeRepository] Related search fallback timed out: $e');
      } catch (e) {
        debugPrint('[YouTubeRepository] Related search fallback failed: $e');
      }
    }

    final seedBaseTitle = SearchDeduplicator.normalizeBaseTitle(
      seedVideo.title,
      rawTitle: seedVideo.rawTitle,
      artist: seedVideo.channelTitle,
    ).toLowerCase().trim();
    final seedArtistNorm = SearchDeduplicator.normalizeArtist(
      seedVideo.channelTitle.isNotEmpty
          ? seedVideo.channelTitle
          : seedVideo.artist,
    );

    // 3. Filter out the seed track, duplicate uploads, and any different artists' tracks merely sharing the title
    final filtered = candidateTracks.where((track) {
      if (track.id == seedVideo.id) return false;
      if (SearchDeduplicator.isSameCanonicalSong(track, seedVideo)) {
        return false;
      }
      if (!MusicResultClassifier.isValidMusicTrack(track)) return false;

      // Do NOT add different artists' tracks merely because they share the selected track's title
      final trackBaseTitle = SearchDeduplicator.normalizeBaseTitle(
        track.title,
        rawTitle: track.rawTitle,
        artist: track.channelTitle,
      ).toLowerCase().trim();
      final trackArtistNorm = SearchDeduplicator.normalizeArtist(
        track.channelTitle.isNotEmpty ? track.channelTitle : track.artist,
      );
      if (seedBaseTitle.isNotEmpty &&
          trackBaseTitle == seedBaseTitle &&
          trackArtistNorm != seedArtistNorm) {
        return false;
      }

      // Exclude derivative edits (karaoke, slowed+reverb, sped up, bass boosted, compilation mix)
      final intent = QueryIntent.fromQuery(seedVideo.channelTitle.isNotEmpty
          ? seedVideo.channelTitle
          : seedVideo.artist);
      final editType = SearchDeduplicator.detectEditType(track, intent);
      if (editType == EditType.karaokeVersion ||
          editType == EditType.slowedReverb ||
          editType == EditType.spedUpNightcore ||
          editType == EditType.audioModified ||
          editType == EditType.compilationMix ||
          editType == EditType.coverSong) {
        return false;
      }

      // Exclude non-music broadcast networks, TV channels, serial promos
      final chLower =
          (track.rawChannelTitle ?? track.channelTitle).toLowerCase();
      if (chLower.contains('sun tv') ||
          chLower.contains('globtamil') ||
          chLower.contains('zee tv') ||
          chLower.contains('vijay tv') ||
          chLower.contains('polimer') ||
          chLower.contains('etv') ||
          chLower.contains('colorstv') ||
          chLower.contains('news')) {
        return false;
      }

      return true;
    }).toList();

    // 4. Run deduplication on upcoming candidates so Next Up itself contains distinct songs
    final deduplicated = SearchDeduplicator.deduplicateAndRank(
      filtered,
      query: seedVideo.channelTitle.isNotEmpty
          ? seedVideo.channelTitle
          : seedVideo.title,
      config: const SearchRankingConfig(filterDerivativeEdits: true),
    );

    return deduplicated.take(limit).toList();
  }

  _ExplodeFailureKind _classifyExplodeFailure(Object error) {
    if (error is NoSuchMethodError ||
        error is TypeError ||
        error is FormatException) {
      return _ExplodeFailureKind.structural;
    }
    final msg = error.toString().toLowerCase();
    if (msg.contains('redirect limit exceeded') ||
        msg.contains('google_abuse') ||
        msg.contains('too many redirects') ||
        msg.contains('requestlimitexceeded') ||
        msg.contains('because of rate limiting') ||
        msg.contains('too many requests made from this ip') ||
        msg.contains('status code: 429') ||
        msg.contains('429 too many requests') ||
        msg.contains('sorry/index')) {
      return _ExplodeFailureKind.redirectOrAbuse;
    }
    return _ExplodeFailureKind.transient;
  }

  void _recordExplodeFailure(Object error, _ExplodeFailureKind kind) {
    if (kind == _ExplodeFailureKind.structural) {
      _explodeCircuitOpenUntil = _now().add(explodeCircuitCooldown);
      debugPrint(
          '[YouTubeRepository] Structural Explode parse error ($error); opening circuit for ${explodeCircuitCooldown.inSeconds}s');
    } else if (kind == _ExplodeFailureKind.redirectOrAbuse) {
      _explodeCircuitOpenUntil = _now().add(explodeRedirectCooldown);
      debugPrint(
          '[YouTubeRepository] YouTube redirect/anti-abuse failure ($error); opening Explode cooldown for ${explodeRedirectCooldown.inSeconds}s');
    } else {
      debugPrint(
          '[YouTubeRepository] _searchWithExplode transient error: $error');
    }
  }

  Future<List<YouTubeVideo>> _searchWithExplode(String cleanQuery,
      {int page = 1, CancelToken? cancelToken}) async {
    Future<List<YouTubeVideo>> runAttempt() async {
      if (_activeExplodeOperations >= _maxActiveExplodeOperations) {
        debugPrint(
            '[YouTubeRepository] Explode concurrency limit reached; skipping primary attempt');
        return const [];
      }
      _activeExplodeOperations++;
      late final Future<List<YouTubeVideo>> operation;
      if (_explodeSearchOverride != null) {
        operation = Future<List<YouTubeVideo>>.sync(
            () => _explodeSearchOverride!(cleanQuery, page: page));
      } else {
        operation = Future<List<YouTubeVideo>>.sync(
          () => _runNativeExplodeSearch(
            cleanQuery,
            page: page,
          ),
        );
      }
      // Release only when the underlying Future settles, not when our bounded
      // wait times out. Future.timeout alone does not cancel YoutubeExplode IO.
      unawaited(operation.then<void>(
        (_) => _activeExplodeOperations--,
        onError: (Object _, StackTrace __) => _activeExplodeOperations--,
      ));
      return operation;
    }

    const maxAttempts = 2;
    for (var attempt = 1; attempt <= maxAttempts; attempt++) {
      if (cancelToken?.isCancelled ?? false) return const [];
      try {
        final operation = runAttempt();
        final waiters = <Future<List<YouTubeVideo>>>[
          operation.timeout(_explodeAttemptTimeout),
        ];
        if (cancelToken != null) {
          waiters.add(cancelToken.whenCancel.then((_) => const []));
        }
        return await Future.any(waiters);
      } catch (e) {
        if (cancelToken?.isCancelled ?? false) return const [];
        final kind = _classifyExplodeFailure(e);
        if (kind != _ExplodeFailureKind.transient || attempt >= maxAttempts) {
          _recordExplodeFailure(e, kind);
          return const [];
        }
        debugPrint(
            '[YouTubeRepository] Transient Explode failure ($e); backing off ${explodeRetryDelay.inMilliseconds}ms before retry ${attempt + 1}/$maxAttempts');
        if (explodeRetryDelay > Duration.zero) {
          await Future<void>.delayed(explodeRetryDelay);
        }
        if (cancelToken?.isCancelled ?? false) return const [];
      }
    }
    return const [];
  }

  Future<List<YouTubeVideo>> _runNativeExplodeSearch(
    String cleanQuery, {
    required int page,
  }) async {
    final candidateVideos = <YouTubeVideo>[];
    final seenVideoIds = <String>{};

    final activeKey = cleanQuery.toLowerCase();
    if (page <= 1) {
      // Let the outer bounded waiter own the timeout. Keeping the underlying
      // Future intact lets the concurrency guard retain its slot until the
      // YoutubeExplode operation truly settles.
      final searchList = await _yt.search.search(cleanQuery);
      _activeSearchLists[activeKey] = searchList;

      for (final video in searchList) {
        if (video.id.value.isEmpty || !seenVideoIds.add(video.id.value)) {
          continue;
        }
        final candidate = _processVideo(video, cleanQuery);
        final verdict = MusicResultClassifier.classify(
          candidate,
          query: cleanQuery,
          forIndividualPlayback: true,
          enableLogging: false,
        );
        if (verdict.isMusic &&
            verdict.confidence != MusicTrackConfidence.rejected) {
          candidateVideos.add(candidate);
        } else {
          SearchDiagnostics().recordRelevanceDecision(
            RelevanceDecisionRecord(
              videoId: candidate.id,
              title: candidate.rawTitle ?? candidate.title,
              category: 'youtube_explode_raw',
              artist: candidate.rawChannelTitle ?? candidate.channelTitle,
              album: candidate.albumName ?? '',
              duration: candidate.duration,
              provider: 'youtube',
              normalizedQuery: activeKey,
              matchedTokens: const [],
              matchType: verdict.confidence.name,
              score: verdict.musicScore.toDouble(),
              accepted: false,
              rejectionReason:
                  verdict.rejectionReason ?? 'rejected_raw_explode',
              stage: 'explode_search_raw',
            ),
          );
        }
      }
    } else {
      // Page > 1 continuation:
      if (_activeSearchLists.containsKey(activeKey)) {
        try {
          final nextList = await _activeSearchLists[activeKey]!.nextPage();
          if (nextList != null && nextList.isNotEmpty) {
            _activeSearchLists[activeKey] = nextList;
            for (final video in nextList) {
              if (video.id.value.isEmpty || !seenVideoIds.add(video.id.value)) {
                continue;
              }
              final candidate = _processVideo(video, cleanQuery);
              if (MusicResultClassifier.isValidMusicTrack(candidate,
                  query: cleanQuery)) {
                candidateVideos.add(candidate);
              }
            }
          }
        } catch (e) {
          final kind = _classifyExplodeFailure(e);
          if (kind != _ExplodeFailureKind.transient) rethrow;
          debugPrint('[YouTubeRepository] Pagination nextPage() error: $e');
        }
      }

      // If pagination list was empty or exhausted, use query variant
      if (candidateVideos.isEmpty) {
        final variantQuery = _getQueryVariantForPage(cleanQuery, page);
        debugPrint(
            '[YouTubeRepository] Using continuation query variant: "$variantQuery"');
        final variantList = await _yt.search.search(variantQuery);
        for (final video in variantList) {
          if (video.id.value.isEmpty || !seenVideoIds.add(video.id.value)) {
            continue;
          }
          final candidate = _processVideo(video, variantQuery);
          if (MusicResultClassifier.isValidMusicTrack(candidate,
              query: variantQuery)) {
            candidateVideos.add(candidate);
          }
        }
      }
    }

    return candidateVideos;
  }

  YouTubeVideo _processVideo(yte.Video video, String cleanQuery) {
    final videoId = video.id.value;
    final title = video.title;
    final channelTitle = video.author;
    final channelId = video.channelId.value;

    final durationStr = video.duration != null
        ? '${video.duration!.inMinutes}:${(video.duration!.inSeconds % 60).toString().padLeft(2, '0')}'
        : '';

    final rawViews = video.engagement.viewCount;
    final viewCountStr = _formatViewCount(rawViews);

    String thumbnailUrl = video.thumbnails.highResUrl;
    if (thumbnailUrl.isEmpty) {
      thumbnailUrl = video.thumbnails.mediumResUrl;
    }
    if (thumbnailUrl.isEmpty) {
      thumbnailUrl = 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
    }

    final cleaned = YouTubeMetadataCleaner.clean(
      rawTitle: title,
      rawChannel: channelTitle,
    );

    return YouTubeVideo(
      id: videoId,
      title: cleaned.title,
      channelTitle: cleaned.artist,
      thumbnailUrl: thumbnailUrl,
      duration: durationStr,
      viewCount: viewCountStr,
      rawTitle: title,
      rawChannelTitle: channelTitle,
      rawViewCount: rawViews,
      channelId: channelId.isNotEmpty ? channelId : null,
    );
  }

  String _getQueryVariantForPage(String query, int page) {
    final clean = query
        .replaceAll(' songs', '')
        .replaceAll(' song', '')
        .replaceAll(' tracks', '')
        .trim();
    switch (page) {
      case 2:
        return '$clean top hits';
      case 3:
        return '$clean popular songs';
      case 4:
        return '$clean albums songs';
      case 5:
        return '$clean discography';
      case 6:
        return '$clean official audio';
      default:
        return '$clean hit tracks';
    }
  }

  Future<List<YouTubeVideo>> _searchWithDataApi(String cleanQuery,
      {CancelToken? cancelToken}) async {
    final rawItems = await _dataSource.searchVideos(cleanQuery,
        maxResults: 35, cancelToken: cancelToken);
    if (rawItems.isEmpty) return [];

    // Extract video IDs to fetch duration & statistics
    final videoIds = <String>[];
    for (final item in rawItems) {
      final idObj = item['id'];
      if (idObj is Map && idObj['kind'] == 'youtube#video') {
        final videoId = idObj['videoId'] as String?;
        if (videoId != null && videoId.isNotEmpty) {
          videoIds.add(videoId);
        }
      }
    }

    // Fetch details (duration & stats)
    final detailsMap =
        await _dataSource.getVideoDetails(videoIds, cancelToken: cancelToken);

    final excludedKeywords = [
      'live',
      'livestream',
      'podcast',
      'interview',
      'full movie',
      'documentary',
      'compilation',
      'reaction',
      'karaoke',
      '8d',
      'lyrics',
    ];

    final candidateVideos = <YouTubeVideo>[];

    for (final item in rawItems) {
      final idObj = item['id'];
      if (idObj is! Map || idObj['kind'] != 'youtube#video') continue;
      final videoId = idObj['videoId'] as String?;
      if (videoId == null || videoId.isEmpty) continue;

      final snippet = item['snippet'] as Map<String, dynamic>? ?? {};
      final title = snippet['title'] as String? ?? '';
      final channelTitle = snippet['channelTitle'] as String? ?? '';
      final description = snippet['description'] as String? ?? '';
      final liveBroadcast =
          snippet['liveBroadcastContent'] as String? ?? 'none';

      // 1. Exclude live streams
      if (liveBroadcast != 'none') continue;

      // 2. Exclude non-music keyword matches
      final titleLower = title.toLowerCase();
      final channelLower = channelTitle.toLowerCase();
      final descLower = description.toLowerCase();

      final hasExcluded = excludedKeywords.any((kw) =>
          titleLower.contains(kw) ||
          channelLower.contains(kw) ||
          descLower.contains(kw));

      if (hasExcluded) continue;

      // Extract thumbnails
      final thumbnails = snippet['thumbnails'] as Map<String, dynamic>? ?? {};
      String thumbnailUrl = '';
      if (thumbnails['high'] != null) {
        thumbnailUrl = thumbnails['high']['url'] as String? ?? '';
      } else if (thumbnails['medium'] != null) {
        thumbnailUrl = thumbnails['medium']['url'] as String? ?? '';
      } else if (thumbnails['default'] != null) {
        thumbnailUrl = thumbnails['default']['url'] as String? ?? '';
      }
      if (thumbnailUrl.isEmpty) {
        thumbnailUrl = 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
      }

      // Details metadata
      final detail = detailsMap[videoId];
      String durationStr = '';
      String viewCountStr = '';
      int? viewsRaw;

      if (detail != null) {
        final contentDetails =
            detail['contentDetails'] as Map<String, dynamic>?;
        final statistics = detail['statistics'] as Map<String, dynamic>?;

        if (contentDetails != null) {
          final isoDuration = contentDetails['duration'] as String?;
          durationStr = _parseIso8601Duration(isoDuration);
        }

        if (statistics != null) {
          viewsRaw = int.tryParse(statistics['viewCount'] as String? ?? '');
          if (viewsRaw != null) {
            viewCountStr = _formatViewCount(viewsRaw);
          }
        }
      }

      final cleaned = YouTubeMetadataCleaner.clean(
        rawTitle: title,
        rawChannel: channelTitle,
      );

      final candidate = YouTubeVideo(
        id: videoId,
        title: cleaned.title,
        channelTitle: cleaned.artist,
        thumbnailUrl: thumbnailUrl,
        duration: durationStr,
        viewCount: viewCountStr,
        rawTitle: title,
        rawChannelTitle: channelTitle,
        rawViewCount: viewsRaw,
        channelId: snippet['channelId'] as String?,
      );

      if (MusicResultClassifier.isValidMusicTrack(candidate,
          query: cleanQuery)) {
        candidateVideos.add(candidate);
      }
    }

    // Heuristic scoring to prioritize official audio / releases
    int calculateScore(YouTubeVideo video) {
      int score = 0;
      final titleLower = video.title.toLowerCase();
      final channelLower = video.channelTitle.toLowerCase();

      if (channelLower.contains('- topic')) score += 100;
      if (channelLower.contains('vevo')) score += 90;
      if (channelLower.contains('official')) score += 50;

      if (titleLower.contains('official audio')) {
        score += 80;
      }
      if (titleLower.contains('official music video') ||
          titleLower.contains('official video')) {
        score += 75;
      }
      if (titleLower.contains('music video') || titleLower.contains('mv')) {
        score += 40;
      }
      if (titleLower.contains('audio')) {
        score += 30;
      }

      return score;
    }

    candidateVideos
        .sort((a, b) => calculateScore(b).compareTo(calculateScore(a)));
    return candidateVideos;
  }

  String _parseIso8601Duration(String? isoDuration) {
    if (isoDuration == null || isoDuration.isEmpty) return '0:00';
    final regex = RegExp(r'PT(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?');
    final match = regex.firstMatch(isoDuration);
    if (match == null) return '0:00';

    final hours = int.tryParse(match.group(1) ?? '') ?? 0;
    final minutes = int.tryParse(match.group(2) ?? '') ?? 0;
    final seconds = int.tryParse(match.group(3) ?? '') ?? 0;

    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  String _formatViewCount(int views) {
    if (views >= 1000000000) {
      return '${(views / 1000000000).toStringAsFixed(1)}B views';
    } else if (views >= 1000000) {
      return '${(views / 1000000).toStringAsFixed(1)}M views';
    } else if (views >= 1000) {
      return '${(views / 1000).toStringAsFixed(0)}K views';
    }
    return '$views views';
  }

  /// Fetches online search query suggestions via YoutubeExplode.
  Future<List<String>> getSuggestions(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const [];
    try {
      return await _yt.search.getQuerySuggestions(cleanQuery);
    } catch (e) {
      debugPrint('YouTubeRepository: Failed to fetch query suggestions: $e');
      return const [];
    }
  }

  /// Searches for verified artist / channel entities matching [query].
  Future<List<ArtistModel>> searchArtists(String query) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const [];

    final cacheKey = cleanQuery.toLowerCase();
    if (_artistSearchCache.containsKey(cacheKey)) {
      return _artistSearchCache[cacheKey]!;
    }

    final candidates = <ArtistModel>[];

    // 1. Primary: YouTube Data API v3 if configured
    if (_dataSource.isConfigured) {
      try {
        final rawChannels = await _dataSource.searchChannels(cleanQuery);
        for (final item in rawChannels) {
          final idObj = item['id'];
          final channelId =
              (idObj is Map ? idObj['channelId'] : null) as String?;
          if (channelId == null || channelId.isEmpty) continue;

          final snippet = item['snippet'] as Map<String, dynamic>? ?? {};
          final rawTitle = snippet['title'] as String? ?? '';
          if (isExcludedArtistChannel(rawTitle, cleanQuery)) continue;

          final cleanName = cleanArtistName(rawTitle);
          final thumbnails =
              snippet['thumbnails'] as Map<String, dynamic>? ?? {};
          String imgUrl = '';
          if (thumbnails['high'] != null) {
            imgUrl = thumbnails['high']['url'] as String? ?? '';
          } else if (thumbnails['medium'] != null) {
            imgUrl = thumbnails['medium']['url'] as String? ?? '';
          } else if (thumbnails['default'] != null) {
            imgUrl = thumbnails['default']['url'] as String? ?? '';
          }

          candidates.add(
            ArtistModel(
              id: channelId,
              name: cleanName,
              imageUrl: normalizeImageUrl(imgUrl),
            ),
          );
        }
      } catch (e) {
        debugPrint('YouTubeRepository: Data API searchChannels error: $e');
      }
    }

    // 2. Secondary: YoutubeExplode on native platforms
    if (candidates.isEmpty && !kIsWeb) {
      try {
        final searchResults = await _yt.search.searchContent(
          cleanQuery,
          filter: yte.TypeFilters.channel,
        );

        for (final item in searchResults) {
          if (item is yte.SearchChannel) {
            final rawName = item.name.trim();
            if (isExcludedArtistChannel(rawName, cleanQuery)) continue;

            final cleanName = cleanArtistName(rawName);
            String imgUrl = '';
            for (final t in item.thumbnails) {
              if (t.url.toString().isNotEmpty) {
                imgUrl = t.url.toString();
              }
            }

            candidates.add(
              ArtistModel(
                id: item.id.value,
                name: cleanName,
                imageUrl: normalizeImageUrl(imgUrl),
              ),
            );
          }
        }
      } catch (e) {
        debugPrint(
            'YouTubeRepository: YoutubeExplode searchChannels error: $e');
      }
    }

    final deduped = _deduplicateArtistEntities(candidates);

    if (deduped.isNotEmpty) {
      if (_artistSearchCache.length >= _maxCacheSize) {
        _artistSearchCache.remove(_artistSearchCache.keys.first);
      }
      _artistSearchCache[cacheKey] = deduped;
    }

    return deduped;
  }

  static bool isExcludedArtistChannel(String rawName, String query) {
    if (!ArtistClassifier.isLegitimateMusicArtist(rawName, query: query)) {
      return true;
    }

    final lower = rawName.toLowerCase();
    final queryLower = query.toLowerCase();

    // Canonical artist search exclusions (fan channels, lyric uploaders, status edits)
    final excludedKeywords = [
      'fanpage',
      'fan page',
      'fan club',
      'fans club',
      'fangirl',
      'fangurl',
      'fanbase',
      'fp',
      'lyrics',
      'lyric',
      'edits',
      'edit',
      'status',
      'tribute',
      'all india',
      'official fan',
      'unofficial',
      'reaction',
      'hub',
    ];

    for (final kw in excludedKeywords) {
      if (!queryLower.contains(kw) && lower.contains(kw)) {
        return true;
      }
    }

    return false;
  }

  static String cleanArtistName(String rawName) {
    var name = rawName.trim();
    // Strip YouTube Music Topic channel indicator
    name =
        name.replaceFirst(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '');
    // Strip leading @ handle indicator
    if (name.startsWith('@')) {
      name = name.substring(1);
    }
    return name.trim();
  }

  static String normalizeImageUrl(String url) {
    var clean = url.trim();
    if (clean.startsWith('https:https://')) {
      clean = clean.replaceFirst('https:https://', 'https://');
    }
    return clean;
  }

  static List<ArtistModel> _deduplicateArtistEntities(
      List<ArtistModel> candidates) {
    final seenIds = <String>{};
    final seenNames = <String>{};
    final result = <ArtistModel>[];

    for (final artist in candidates) {
      if (artist.id.isEmpty) continue;
      final normName =
          artist.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
      if (seenIds.add(artist.id) &&
          (normName.isEmpty || seenNames.add(normName))) {
        result.add(artist);
      }
    }

    return result;
  }

  static String _primarySearchArtist(String rawArtist) {
    final clean = rawArtist.trim();
    if (clean.isEmpty) return '';
    final curated = DeezerArtistRepository.findCuratedByName(clean);
    if (curated != null && curated.name.toLowerCase() == clean.toLowerCase()) {
      return clean;
    }
    final credits = QueryRelevanceEvaluator.extractCreditedArtists(clean);
    if (credits.length > 1) return credits[1];
    return credits.first;
  }

  /// Searches for playlists matching [query].
  ///
  /// YoutubeExplode does not expose transport cancellation. Caller cancellation
  /// stops waiting and suppresses caching; unresolved operations remain bounded.
  Future<List<OnlinePlaylist>> searchPlaylists(
    String query, {
    CancelToken? cancelToken,
  }) async {
    final cleanQuery = query.trim();
    if (cleanQuery.isEmpty) return const [];
    _throwIfPlaylistCancelled(cancelToken);

    final cacheKey = cleanQuery.toLowerCase();
    if (_playlistSearchCache.containsKey(cacheKey)) {
      return _playlistSearchCache[cacheKey]!;
    }

    if (_activePlaylistExplodeOperations >=
        _maxActivePlaylistExplodeOperations) {
      return const [];
    }

    final requestToken = _playlistChildToken(cancelToken);
    _activePlaylistExplodeOperations++;
    final operation = _searchPlaylistVideosViaExplode(cleanQuery).then((items) {
      _activePlaylistExplodeOperations--;
      return items;
    }, onError: (Object error, StackTrace stackTrace) {
      _activePlaylistExplodeOperations--;
      Error.throwWithStackTrace(error, stackTrace);
    });
    final guardedOperation = operation.timeout(
      _playlistSearchTimeout,
      onTimeout: () {
        if (!requestToken.isCancelled) {
          requestToken.cancel('Playlist search deadline expired');
        }
        throw TimeoutException(
            'Playlist search exceeded $_playlistSearchTimeout');
      },
    );

    try {
      final results = await Future.any([
        guardedOperation,
        requestToken.whenCancel
            .then<List<OnlinePlaylist>>((error) => throw error),
      ]);
      _throwIfPlaylistCancelled(requestToken);
      final filteredPlaylists =
          MusicResultClassifier.filterAndRankMusicPlaylists(
        results,
        query: cleanQuery,
      );
      if (filteredPlaylists.isNotEmpty && !requestToken.isCancelled) {
        if (_playlistSearchCache.length >= _maxCacheSize) {
          _playlistSearchCache.remove(_playlistSearchCache.keys.first);
        }
        _playlistSearchCache[cacheKey] = filteredPlaylists;
      }
      return filteredPlaylists;
    } catch (error) {
      if (error is TimeoutException) rethrow;
      _throwIfPlaylistCancelled(requestToken);
      final kind = _classifyExplodeFailure(error);
      if (kind != _ExplodeFailureKind.transient) {
        _recordExplodeFailure(error, kind);
      }
      debugPrint('YouTubeRepository: searchPlaylists error: $error');
      return const [];
    }
  }

  Future<List<OnlinePlaylist>> _searchPlaylistVideosViaExplode(
    String cleanQuery,
  ) async {
    final override = _playlistSearchOverride;
    if (override != null) return override(cleanQuery);
    final playlists = <OnlinePlaylist>[];
    if (!kIsWeb && !isExplodeCircuitOpen) {
      final searchResults = await _yt.search.searchContent(
        cleanQuery,
        filter: yte.TypeFilters.playlist,
      );
      for (final item in searchResults) {
        if (item is yte.SearchPlaylist) {
          final thumb = item.thumbnails.isEmpty
              ? ''
              : item.thumbnails.last.url.toString();
          playlists.add(
            OnlinePlaylist(
              id: item.id.value,
              title: item.title,
              author: 'Playlist',
              thumbnailUrl: normalizeImageUrl(thumb),
              trackCount: item.videoCount,
            ),
          );
        }
      }
    }
    return playlists;
  }

  /// Fetches the actual videos belonging to an online YouTube playlist.
  ///
  /// Queries YouTube Music Innertube (`WEB_REMIX`) for verified tracks, titles,
  /// artists, durations, and playable video IDs, with fallback to Explode.
  Future<List<YouTubeVideo>> getPlaylistVideos(
    String playlistId, {
    int limit = 50,
    CancelToken? cancelToken,
  }) async {
    final cleanId = playlistId.trim();
    if (cleanId.isEmpty) return const [];
    _throwIfPlaylistCancelled(cancelToken);

    final cached = _playlistVideosCache[cleanId];
    if (cached != null) return cached;

    final existing = _inFlightPlaylistVideoFetches[cleanId];
    final existingToken = _inFlightPlaylistVideoCancelTokens[cleanId];
    if (existing != null && !(existingToken?.isCancelled ?? false)) {
      if (cancelToken == null) return await existing;
      return await Future.any([
        existing,
        cancelToken.whenCancel.then<List<YouTubeVideo>>((error) => throw error),
      ]);
    }

    final requestToken = _playlistChildToken(cancelToken);
    late final Future<List<YouTubeVideo>> future;
    future = _getPlaylistVideosBounded(cleanId, limit, requestToken)
        .whenComplete(() {
      if (identical(_inFlightPlaylistVideoFetches[cleanId], future)) {
        _inFlightPlaylistVideoFetches.remove(cleanId);
        _inFlightPlaylistVideoCancelTokens.remove(cleanId);
      }
    });
    _inFlightPlaylistVideoFetches[cleanId] = future;
    _inFlightPlaylistVideoCancelTokens[cleanId] = requestToken;
    return await future;
  }

  Future<List<YouTubeVideo>> _getPlaylistVideosBounded(
    String cleanId,
    int limit,
    CancelToken requestToken,
  ) async {
    final operation = _loadPlaylistVideos(cleanId, limit, requestToken);
    final boundedOperation = operation.timeout(
      _playlistVideosTimeout,
      onTimeout: () {
        if (!requestToken.isCancelled) {
          requestToken.cancel('Playlist video deadline expired');
        }
        throw TimeoutException(
          'Playlist video retrieval exceeded $_playlistVideosTimeout',
        );
      },
    );
    try {
      final videos = await Future.any([
        boundedOperation,
        requestToken.whenCancel
            .then<List<YouTubeVideo>>((error) => throw error),
      ]);
      _throwIfPlaylistCancelled(requestToken);
      return videos;
    } catch (_) {
      _throwIfPlaylistCancelled(requestToken);
      rethrow;
    }
  }

  Future<List<YouTubeVideo>> _loadPlaylistVideos(
    String cleanId,
    int limit,
    CancelToken requestToken,
  ) async {
    _throwIfPlaylistCancelled(requestToken);

    if (_playlistVideosCache.containsKey(cleanId)) {
      return _playlistVideosCache[cleanId]!;
    }

    final dio = _playlistDioFactory();

    try {
      final browseId = cleanId.startsWith('VL') ? cleanId : 'VL$cleanId';
      final response = await dio.post<dynamic>(
        'https://music.youtube.com/youtubei/v1/browse',
        data: {
          'context': {
            'client': {
              'clientName': 'WEB_REMIX',
              'clientVersion': '1.20240101.01.00',
              'hl': 'en',
              'gl': 'US',
            }
          },
          'browseId': browseId,
        },
        cancelToken: requestToken,
        options: Options(headers: {
          'Content-Type': 'application/json',
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
        }),
      );
      _throwIfPlaylistCancelled(requestToken);

      final data = response.data;
      if (data is Map<String, dynamic>) {
        final items = <Map<String, dynamic>>[];
        void scan(dynamic obj) {
          if (obj is Map<String, dynamic>) {
            if (obj.containsKey('musicResponsiveListItemRenderer')) {
              items.add(obj['musicResponsiveListItemRenderer']
                  as Map<String, dynamic>);
            }
            for (final v in obj.values) {
              scan(v);
            }
          } else if (obj is List) {
            for (final item in obj) {
              scan(item);
            }
          }
        }

        scan(data);

        final videos = <YouTubeVideo>[];
        for (final item in items) {
          final flexCols = item['flexColumns'] as List?;
          String? title;
          String? artist;
          if (flexCols != null && flexCols.isNotEmpty) {
            final col0 = flexCols[0]
                    ?['musicResponsiveListItemFlexColumnRenderer']?['text']
                ?['runs'];
            if (col0 != null && col0 is List && col0.isNotEmpty) {
              title = col0[0]?['text']?.toString();
            }
            if (flexCols.length > 1) {
              final col1 = flexCols[1]
                      ?['musicResponsiveListItemFlexColumnRenderer']?['text']
                  ?['runs'];
              if (col1 != null && col1 is List && col1.isNotEmpty) {
                artist = col1.map((r) => r['text']).join('');
              }
            }
          }

          final fixedCols = item['fixedColumns'] as List?;
          String? duration;
          if (fixedCols != null && fixedCols.isNotEmpty) {
            final col0 = fixedCols[0]
                    ?['musicResponsiveListItemFixedColumnRenderer']?['text']
                ?['runs'];
            if (col0 != null && col0 is List && col0.isNotEmpty) {
              duration = col0[0]?['text']?.toString();
            }
          }

          final playlistItemData = item['playlistItemData'];
          final videoId = playlistItemData?['videoId']?.toString() ??
              item['doubleTapCommand']?['watchEndpoint']?['videoId']
                  ?.toString();

          if (videoId != null &&
              videoId.isNotEmpty &&
              title != null &&
              title.isNotEmpty) {
            final cleaned = YouTubeMetadataCleaner.clean(
              rawTitle: title,
              rawChannel: artist ?? '',
            );

            final video = YouTubeVideo(
              id: videoId,
              title: cleaned.title,
              channelTitle: cleaned.artist,
              thumbnailUrl: 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg',
              duration: duration ?? '',
              viewCount: 'YouTube Music',
              rawTitle: title,
              rawChannelTitle: artist ?? '',
              canonicalTitle: cleaned.title,
              canonicalArtist: cleaned.artist,
            );
            videos.add(video);
            if (videos.length >= limit) break;
          }
        }

        if (videos.isNotEmpty) {
          _throwIfPlaylistCancelled(requestToken);
          if (_playlistVideosCache.length >= _maxCacheSize) {
            _playlistVideosCache.remove(_playlistVideosCache.keys.first);
          }
          _playlistVideosCache[cleanId] = videos;
          return videos;
        }
      }
    } catch (e) {
      if (requestToken.isCancelled) rethrow;
      debugPrint('[YouTubeRepository] getPlaylistVideos Innertube error: $e');
    } finally {
      dio.close(force: true);
    }

    // Fallback: Explode playlist stream if Innertube did not yield results
    _throwIfPlaylistCancelled(requestToken);
    if (!kIsWeb &&
        _activePlaylistExplodeOperations <
            _maxActivePlaylistExplodeOperations) {
      _activePlaylistExplodeOperations++;
      final operation = _getPlaylistVideosViaExplode(cleanId, limit).then(
        (videos) {
          _activePlaylistExplodeOperations--;
          return videos;
        },
        onError: (Object error, StackTrace stackTrace) {
          _activePlaylistExplodeOperations--;
          Error.throwWithStackTrace(error, stackTrace);
        },
      );
      try {
        final videos = await Future.any([
          operation.timeout(_playlistVideosTimeout),
          requestToken.whenCancel
              .then<List<YouTubeVideo>>((error) => throw error),
        ]);
        _throwIfPlaylistCancelled(requestToken);
        if (videos.isNotEmpty) {
          if (_playlistVideosCache.length >= _maxCacheSize) {
            _playlistVideosCache.remove(_playlistVideosCache.keys.first);
          }
          _playlistVideosCache[cleanId] = videos;
          return videos;
        }
      } catch (e) {
        if (requestToken.isCancelled) rethrow;
        debugPrint('[YouTubeRepository] getPlaylistVideos Explode error: $e');
      }
    }

    return const [];
  }

  Future<List<YouTubeVideo>> _getPlaylistVideosViaExplode(
    String cleanId,
    int limit,
  ) async {
    final videos = <YouTubeVideo>[];
    final stream = _yt.playlists.getVideos(cleanId);
    await for (final video in stream.take(limit)) {
      videos.add(_processVideo(video, ''));
    }
    return videos;
  }

  void clearCache() {
    _searchCache.clear();
    _artistSearchCache.clear();
    _playlistSearchCache.clear();
    _playlistVideosCache.clear();
    _activeSearchLists.clear();
  }
}
