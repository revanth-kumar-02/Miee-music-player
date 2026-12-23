import 'dart:async' show TimeoutException, unawaited;
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:hive/hive.dart';
import '../../../core/network/shared_in_flight.dart';
import '../../../core/storage/hive_boxes.dart';
import '../domain/search_deduplicator.dart';
import '../domain/canonical_music_ranker.dart';
import '../domain/query_relevance_evaluator.dart';
import '../domain/artist_classifier.dart';
import '../domain/online_playlist.dart';
import '../domain/music_suggestion.dart';
import '../../media/domain/models.dart';
import '../../onboarding/data/artist_discovery_repository.dart';
import '../../onboarding/domain/artist_model.dart';
import '../../youtube/domain/youtube_model.dart';
import '../../youtube/domain/music_result_classifier.dart';
import '../../youtube/domain/song_language_classifier.dart';
import '../../youtube/data/youtube_repository.dart';
import '../../metadata/data/itunes_metadata_service.dart';
import '../../metadata/domain/itunes_song.dart';
import '../../metadata/data/musicbrainz_service.dart';
import '../../metadata/domain/musicbrainz_models.dart';
import 'playback_source_resolver.dart';
import 'local_search_service.dart';

enum _SuggestionCacheTier {
  localOnly,
  partialOnline,
  fullOnline,
}

class _CachedLiveSuggestions {
  final List<MusicSuggestion> suggestions;
  final DateTime timestamp;
  final Duration ttl;
  final _SuggestionCacheTier tier;
  final int generation;

  const _CachedLiveSuggestions({
    required this.suggestions,
    required this.timestamp,
    required this.ttl,
    required this.tier,
    required this.generation,
  });

  bool isExpired(DateTime now) => now.difference(timestamp) > ttl;
}

class _CachedSearchResults {
  final List<YouTubeVideo> results;
  final DateTime timestamp;

  const _CachedSearchResults(this.results, this.timestamp);

  bool isExpired(Duration ttl) => DateTime.now().difference(timestamp) > ttl;
}

/// Central search repository orchestrating local fuzzy matches, music-first discovery,
/// online artist discovery, suggestions, and persistent search history in Hive.
class SearchRepository {
  static const Duration _playlistSearchBudget = Duration(milliseconds: 1500);
  static const Duration _playlistVideosBudget = Duration(milliseconds: 2300);
  static const Duration _playlistExpansionBudget = Duration(seconds: 4);
  final LocalSearchService localSearch;
  final YouTubeRepository youtubeRepository;
  final ArtistRepository artistRepository;
  final ItunesMetadataService itunesMetadataService;
  final MusicBrainzService musicBrainzService;
  final PlaybackSourceResolver playbackSourceResolver;
  final DateTime Function() _now;

  static const Duration _cacheTtl = Duration(minutes: 10);
  static const Duration _liveOnlineCacheTtl = Duration(minutes: 5);
  static const Duration _livePartialOnlineCacheTtl = Duration(minutes: 1);
  static const Duration _liveLocalFallbackCacheTtl = Duration(seconds: 30);
  static const int _maxCacheEntries = 100;

  /// In-memory LRU cache for online search results with 10-minute TTL.
  final Map<String, _CachedSearchResults> _searchCache = {};
  final Map<String, ({List<ArtistModel> data, DateTime ts})>
      _artistSearchCache = {};
  final Map<String, ({List<ArtistAlbum> data, DateTime ts})> _albumSearchCache =
      {};
  final Map<String, ({List<OnlinePlaylist> data, DateTime ts})>
      _playlistSearchCache = {};

  /// In-flight coordinators isolating caller cancellation per shared operation.
  final SharedInFlightCoordinator<List<YouTubeVideo>> _youtubeInFlight =
      SharedInFlightCoordinator<List<YouTubeVideo>>();
  final Map<String, List<void Function(List<YouTubeVideo>)>>
      _inFlightPartialCallbacks = {};
  final Map<String, List<YouTubeVideo>> _inFlightPartialResults = {};
  final SharedInFlightCoordinator<List<ArtistModel>> _artistInFlight =
      SharedInFlightCoordinator<List<ArtistModel>>();
  final SharedInFlightCoordinator<List<ArtistAlbum>> _albumInFlight =
      SharedInFlightCoordinator<List<ArtistAlbum>>();
  final SharedInFlightCoordinator<List<OnlinePlaylist>> _playlistInFlight =
      SharedInFlightCoordinator<List<OnlinePlaylist>>();
  final SharedInFlightCoordinator<List<MusicSuggestion>>
      _liveSuggestionsInFlight =
      SharedInFlightCoordinator<List<MusicSuggestion>>();
  int _liveSuggestionGeneration = 0;

  SearchRepository({
    LocalSearchService? localSearch,
    YouTubeRepository? youtubeRepository,
    ArtistRepository? artistRepository,
    ItunesMetadataService? itunesMetadataService,
    MusicBrainzService? musicBrainzService,
    PlaybackSourceResolver? playbackSourceResolver,
    DateTime Function()? now,
  })  : localSearch = localSearch ?? LocalSearchService(),
        youtubeRepository = youtubeRepository ?? YouTubeRepository(),
        artistRepository = artistRepository ?? DeezerArtistRepository(),
        itunesMetadataService =
            itunesMetadataService ?? ItunesMetadataService(),
        musicBrainzService = musicBrainzService ?? MusicBrainzService(),
        playbackSourceResolver =
            playbackSourceResolver ?? PlaybackSourceResolver(),
        _now = now ?? DateTime.now;

  static String _normalizeWhitespace(String query) =>
      query.trim().replaceAll(RegExp(r'\s+'), ' ');

  static CancelToken _childCancelToken(CancelToken? parent) {
    final child = CancelToken();
    if (parent != null) {
      if (parent.isCancelled) {
        child.cancel(parent.cancelError);
      } else {
        unawaited(parent.whenCancel.then((reason) {
          if (!child.isCancelled) child.cancel(reason);
        }));
      }
    }
    return child;
  }

  /// Merges progressive provider results while keeping the first published
  /// order. A playable YouTube result replaces its metadata-only duplicate in
  /// place; later iTunes-only candidates never replace playable IDs.
  static List<YouTubeVideo> mergeProgressiveResults(
    List<YouTubeVideo> current,
    List<YouTubeVideo> incoming,
  ) {
    if (incoming.isEmpty) return current;
    final merged = List<YouTubeVideo>.from(current);
    var changed = false;
    for (final candidate in incoming) {
      final sameId = merged.indexWhere((video) => video.id == candidate.id);
      if (sameId >= 0) {
        final updated = _mergeMissingVideoMetadata(merged[sameId], candidate);
        if (!identical(updated, merged[sameId])) {
          merged[sameId] = updated;
          changed = true;
        }
        continue;
      }

      final canonicalDuplicate = merged.indexWhere(
        (video) => SearchDeduplicator.isSameCanonicalSong(video, candidate),
      );
      if (canonicalDuplicate >= 0) {
        final existing = merged[canonicalDuplicate];
        if (_isPlayableYoutubeResult(candidate) &&
            !_isPlayableYoutubeResult(existing)) {
          merged[canonicalDuplicate] =
              _mergeMissingVideoMetadata(candidate, existing);
          changed = true;
        } else {
          final updated = _mergeMissingVideoMetadata(existing, candidate);
          if (!identical(updated, existing)) {
            merged[canonicalDuplicate] = updated;
            changed = true;
          }
        }
      } else {
        merged.add(candidate);
        changed = true;
      }
    }
    return changed ? merged : current;
  }

  /// Applies enrichment only to the same stable YouTube IDs and preserves the
  /// displayed ordering and playback identity.
  static List<YouTubeVideo> mergeEnrichedResults(
    List<YouTubeVideo> current,
    List<YouTubeVideo> enriched,
  ) {
    if (current.isEmpty || enriched.isEmpty) return current;
    final byId = {for (final video in enriched) video.id: video};
    var changed = false;
    final merged = <YouTubeVideo>[];
    for (final video in current) {
      final enrichment = byId[video.id];
      if (enrichment == null) {
        merged.add(video);
        continue;
      }
      final updated = _mergeMissingVideoMetadata(video, enrichment);
      merged.add(updated);
      if (!identical(updated, video)) changed = true;
    }
    return changed ? merged : current;
  }

  /// Reconciles an authoritative final list against already-visible partials.
  /// Surviving rows keep their displayed position; rejected partials are
  /// removed and newly confirmed rows append in final ranking order.
  static List<YouTubeVideo> mergeFinalResults(
    List<YouTubeVideo> visible,
    List<YouTubeVideo> finalResults,
  ) {
    if (visible.isEmpty) return finalResults;
    if (finalResults.isEmpty) return visible;
    final remaining = List<YouTubeVideo>.from(finalResults);
    final merged = <YouTubeVideo>[];
    for (final shown in visible) {
      final matchIndex = remaining.indexWhere((candidate) =>
          candidate.id == shown.id ||
          SearchDeduplicator.isSameCanonicalSong(shown, candidate));
      if (matchIndex < 0) continue;
      final confirmed = remaining.removeAt(matchIndex);
      if (_isPlayableYoutubeResult(shown) ||
          !_isPlayableYoutubeResult(confirmed)) {
        merged.add(_mergeMissingVideoMetadata(shown, confirmed));
      } else {
        merged.add(_mergeMissingVideoMetadata(confirmed, shown));
      }
    }
    merged.addAll(remaining);
    return merged;
  }

  static YouTubeVideo _mergeMissingVideoMetadata(
    YouTubeVideo existing,
    YouTubeVideo incoming,
  ) {
    final album =
        _nonEmpty(existing.albumName) ?? _nonEmpty(incoming.albumName);
    final artwork = _nonEmpty(existing.highResArtworkUrl) ??
        _nonEmpty(incoming.highResArtworkUrl);
    final artist = _nonEmpty(existing.canonicalArtist) ??
        _nonEmpty(incoming.canonicalArtist);
    final nextAlbum = album ?? existing.albumName;
    final nextArtwork = artwork ?? existing.highResArtworkUrl;
    final nextArtist = artist ?? existing.canonicalArtist;
    final existingVersion = existing.versionInfo;
    final incomingVersion = incoming.versionInfo;
    final nextVersion = (incomingVersion != null &&
            (existingVersion == null ||
                (!existingVersion.hasSupportingLanguage &&
                    incomingVersion.hasSupportingLanguage)))
        ? incomingVersion
        : existingVersion;
    if (nextAlbum == existing.albumName &&
        nextArtwork == existing.highResArtworkUrl &&
        nextArtist == existing.canonicalArtist &&
        identical(nextVersion, existing.versionInfo)) {
      return existing;
    }
    return existing.copyWith(
      channelTitle: existing.channelTitle,
      albumName: nextAlbum,
      highResArtworkUrl: nextArtwork,
      canonicalArtist: nextArtist,
      versionInfo: nextVersion,
    );
  }

  static String? _nonEmpty(String? value) =>
      value == null || value.trim().isEmpty ? null : value;

  static bool _isPlayableYoutubeResult(YouTubeVideo video) =>
      !video.id.startsWith('itunes_') && !video.id.startsWith('mb_');

  /// Checks if valid unexpired search results are cached for [query].
  bool isCached(String query) {
    final clean = _normalizeWhitespace(query).toLowerCase();
    final cached = _searchCache[clean];
    return cached != null && !cached.isExpired(_cacheTtl);
  }

  /// Updates or overwrites cached results for [query] (e.g. after background enrichment).
  void updateCachedResults(String query, List<YouTubeVideo> results) {
    final key = _normalizeWhitespace(query).toLowerCase();
    if (key.isNotEmpty && results.isNotEmpty) {
      _cacheResults(key, results);
    }
  }

  static const String _prefKey = 'youtube_search_history';
  static const int _maxHistory = 10;

  Box<dynamic> get _box => Hive.box<dynamic>(HiveBoxes.preferences);

  /// Load persistent search history.
  List<String> getRecentSearches() {
    try {
      final raw = _box.get(_prefKey);
      if (raw == null) return const [];
      if (raw is List) {
        return raw.whereType<String>().toList();
      }
      return const [];
    } catch (_) {
      return const [];
    }
  }

  /// Add query to history, maintaining a limit of 10 searches.
  Future<void> addRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    final list = List<String>.from(getRecentSearches())
      ..removeWhere((q) => q.toLowerCase() == trimmed.toLowerCase())
      ..insert(0, trimmed);

    if (list.length > _maxHistory) {
      list.removeRange(_maxHistory, list.length);
    }

    await _box.put(_prefKey, list);
  }

  /// Remove single query entry.
  Future<void> removeRecentSearch(String query) async {
    final norm = _normalizeWhitespace(query).toLowerCase();
    final list = List<String>.from(getRecentSearches())
      ..removeWhere((q) => _normalizeWhitespace(q).toLowerCase() == norm);
    await _box.put(_prefKey, list);
  }

  /// Destructively clear entire history database.
  Future<void> clearRecentSearches() async {
    await _box.delete(_prefKey);
  }

  /// Performs online YouTube query with caching, in-flight deduplication, and canonical-song ranking.
  ///
  /// Emits ranked results immediately (<800ms) without blocking on external iTunes metadata
  /// enrichment, enabling instantaneous UI rendering and interactive tap responsiveness.
  Future<List<YouTubeVideo>> searchYouTube(
    String query, {
    SearchRankingConfig? config,
    bool enrichSynchronously = false,
    CancelToken? cancelToken,
    void Function(List<YouTubeVideo>)? onPartialResults,
    List<String> preferredLanguages = const [],
  }) async {
    final clean = _normalizeWhitespace(query);
    if (clean.isEmpty || (cancelToken?.isCancelled ?? false)) return const [];
    final langKey = preferredLanguages
        .map((l) => l.trim().toLowerCase())
        .where((l) => l.isNotEmpty)
        .join(',');
    final cacheKey = langKey.isEmpty
        ? clean.toLowerCase()
        : '${clean.toLowerCase()}::$langKey';

    // 1. Check in-memory cache
    if (_searchCache.containsKey(cacheKey)) {
      final cached = _searchCache[cacheKey]!;
      if (!cached.isExpired(_cacheTtl)) {
        return cached.results;
      }
      _searchCache.remove(cacheKey);
    }

    // 2. Coalesce identical concurrent searches with isolated caller cancellation.
    final isJoining = _youtubeInFlight.hasActiveOperation(cacheKey);
    if (!isJoining) {
      _inFlightPartialResults.remove(cacheKey);
      _inFlightPartialCallbacks.remove(cacheKey);
    }

    if (onPartialResults != null) {
      if (isJoining) {
        final alreadyEmitted = _inFlightPartialResults[cacheKey];
        if (alreadyEmitted != null && alreadyEmitted.isNotEmpty) {
          onPartialResults(alreadyEmitted);
        }
      }
      _inFlightPartialCallbacks
          .putIfAbsent(cacheKey, () => [])
          .add(onPartialResults);
    }

    try {
      return await _youtubeInFlight.run(
        key: cacheKey,
        cancelToken: cancelToken,
        onCancel: () => const <YouTubeVideo>[],
        onAllCancelled: () {
          _inFlightPartialCallbacks.remove(cacheKey);
          _inFlightPartialResults.remove(cacheKey);
        },
        onSuccess: (results) {
          if (results.isNotEmpty) {
            _cacheResults(cacheKey, results);
          }
          _inFlightPartialCallbacks.remove(cacheKey);
          _inFlightPartialResults.remove(cacheKey);
        },
        operation: (transportToken) {
          void dispatchPartial(List<YouTubeVideo> partial) {
            if (partial.isEmpty || transportToken.isCancelled) return;
            final cumulative = mergeProgressiveResults(
              _inFlightPartialResults[cacheKey] ?? const <YouTubeVideo>[],
              partial,
            );
            _inFlightPartialResults[cacheKey] = cumulative;
            final callbacks = _inFlightPartialCallbacks[cacheKey];
            if (callbacks != null) {
              for (final cb
                  in List<void Function(List<YouTubeVideo>)>.from(callbacks)) {
                cb(cumulative);
              }
            }
          }

          return _executeYouTubeSearch(
            clean,
            config: config,
            enrichSynchronously: enrichSynchronously,
            cancelToken: transportToken,
            onPartialResults: dispatchPartial,
            preferredLanguages: preferredLanguages,
          );
        },
      );
    } finally {
      if (onPartialResults != null) {
        final callbacks = _inFlightPartialCallbacks[cacheKey];
        callbacks?.remove(onPartialResults);
        if (callbacks != null && callbacks.isEmpty) {
          _inFlightPartialCallbacks.remove(cacheKey);
        }
      }
    }
  }

  void _cacheResults(String key, List<YouTubeVideo> results) {
    if (_searchCache.length >= _maxCacheEntries) {
      final oldestKey = _searchCache.keys.first;
      _searchCache.remove(oldestKey);
    }
    _searchCache[key] = _CachedSearchResults(results, DateTime.now());
  }

  Future<List<YouTubeVideo>> _executeYouTubeSearch(
    String clean, {
    SearchRankingConfig? config,
    bool enrichSynchronously = false,
    CancelToken? cancelToken,
    void Function(List<YouTubeVideo>)? onPartialResults,
    List<String> preferredLanguages = const [],
  }) async {
    if (cancelToken?.isCancelled ?? false) return const [];

    // Launch all discovery sources in parallel so fast iTunes results emit
    // immediately (~150-250ms) and YouTube results never wait behind MusicBrainz 503s.
    final curatedTarget = DeezerArtistRepository.findCuratedByName(clean)?.name;
    final isDescriptive =
        QueryRelevanceEvaluator.isDescriptiveMusicQuery(clean);

    final itunesCancelToken = _childCancelToken(cancelToken);
    final itunesFuture = isDescriptive
        ? Future<List<ItunesSong>>.value(const <ItunesSong>[])
        : itunesMetadataService
            .searchSongs(clean, limit: 15, cancelToken: itunesCancelToken)
            .timeout(
            const Duration(seconds: 5),
            onTimeout: () {
              if (!itunesCancelToken.isCancelled) {
                itunesCancelToken.cancel('iTunes search deadline expired');
              }
              return <ItunesSong>[];
            },
          ).catchError((_) => <ItunesSong>[]);
    final ytFuture = youtubeRepository
        .search(
          clean,
          cancelToken: cancelToken,
        )
        .catchError((_) => <YouTubeVideo>[]);
    final artistsCancelToken = _childCancelToken(cancelToken);
    final artistsFuture =
        searchArtists(clean, cancelToken: artistsCancelToken).timeout(
      const Duration(milliseconds: 1500),
      onTimeout: () {
        if (!artistsCancelToken.isCancelled) {
          artistsCancelToken.cancel('Artist aggregation deadline expired');
        }
        return <ArtistModel>[];
      },
    ).catchError((_) => <ArtistModel>[]);
    final albumSearchCancelToken = _childCancelToken(cancelToken);
    Future<List<ArtistAlbum>> loadAlbums() async {
      final primary = await itunesMetadataService.searchAlbums(
        clean,
        limit: 4,
        cancelToken: albumSearchCancelToken,
      );
      if (primary.isNotEmpty || (albumSearchCancelToken.isCancelled)) {
        return primary;
      }
      final coreAlbumQuery = QueryRelevanceEvaluator.extractCoreEntity(clean);
      if (coreAlbumQuery.isNotEmpty &&
          coreAlbumQuery.toLowerCase() != clean.toLowerCase()) {
        return itunesMetadataService.searchAlbums(
          coreAlbumQuery,
          limit: 4,
          cancelToken: albumSearchCancelToken,
        );
      }
      return primary;
    }

    // Publish independently validated YouTube results as soon as that provider
    // finishes, without waiting for iTunes, MusicBrainz artist lookup, or albums.
    if (onPartialResults != null) {
      unawaited(ytFuture.then((videos) {
        if ((cancelToken?.isCancelled ?? false) || videos.isEmpty) return;
        final validVideos = videos
            .where((video) =>
                MusicResultClassifier.isValidMusicTrack(video, query: clean))
            .where((video) => QueryRelevanceEvaluator.evaluateSongRelevance(
                  video,
                  query: clean,
                  expectedArtist: curatedTarget,
                ).accepted)
            .toList();
        if (validVideos.isEmpty) return;
        final ranked = _filterToRealSongs(
          CanonicalMusicRanker.rankVideos(
            validVideos,
            query: clean,
            canonicalArtist: curatedTarget,
          ),
          query: clean,
          preferredLanguages: preferredLanguages,
        );
        if (ranked.isNotEmpty && !(cancelToken?.isCancelled ?? false)) {
          onPartialResults(ranked);
        }
      }));
    }

    // Emit fast iTunes results immediately while YouTube finishes
    if (onPartialResults != null) {
      unawaited(itunesFuture.then((fastSongs) {
        if ((cancelToken?.isCancelled ?? false) || fastSongs.isEmpty) return;
        final fastPool = <YouTubeVideo>[];
        for (final song in fastSongs) {
          final itVideo = YouTubeVideo.fromItunesSong(song);
          if (QueryRelevanceEvaluator.isCandidateRelevant(
            itVideo,
            query: clean,
            expectedArtist: curatedTarget,
          )) {
            fastPool.add(itVideo);
          }
        }
        if (fastPool.isNotEmpty) {
          final partialRanked = _filterToRealSongs(
            CanonicalMusicRanker.rankVideos(
              fastPool,
              query: clean,
              canonicalArtist: curatedTarget,
            ),
            query: clean,
          );
          if (partialRanked.isNotEmpty) {
            onPartialResults(partialRanked);
          }
        }
      }));
    }

    final discovery =
        await Future.wait([itunesFuture, artistsFuture, ytFuture]);
    if (cancelToken?.isCancelled ?? false) return const [];

    final itunesSongs = List<ItunesSong>.from(discovery[0] as List<ItunesSong>);
    final artists = discovery[1] as List<ArtistModel>;
    final ytVideos = discovery[2] as List<YouTubeVideo>;

    // Only query MusicBrainz lazily when both iTunes and YouTube returned nothing,
    // avoiding MusicBrainz 1 req/s rate-limiter contention on normal song searches.
    final mbCancelToken = _childCancelToken(cancelToken);
    final List<MusicBrainzRecording> mbRecordings = (itunesSongs.isEmpty &&
            ytVideos.isEmpty)
        ? await musicBrainzService
            .searchRecordings(clean, limit: 15, cancelToken: mbCancelToken)
            .timeout(
            const Duration(milliseconds: 1500),
            onTimeout: () {
              if (!mbCancelToken.isCancelled) {
                mbCancelToken.cancel('MusicBrainz recording deadline expired');
              }
              return <MusicBrainzRecording>[];
            },
          ).catchError((_) => <MusicBrainzRecording>[])
        : const <MusicBrainzRecording>[];

    // Detect whether the user query specifically targets a verified, prominent artist entity
    final targetedArtist =
        QueryRelevanceEvaluator.detectTargetedArtist(clean, artists);
    final coreEntity = QueryRelevanceEvaluator.extractCoreEntity(clean);
    final coreLower = coreEntity.toLowerCase();
    final isCollectionOrMovie =
        QueryRelevanceEvaluator.isCollectionQuery(clean);

    // Bridge album tracks for targeted artist queries OR movie/album/soundtrack queries
    // (never for descriptive mood/genre/chart queries).
    if (!isDescriptive &&
        (targetedArtist != null ||
            isCollectionOrMovie ||
            (coreLower.length >= 3 && itunesSongs.length < 5))) {
      final albums = await loadAlbums().timeout(
        const Duration(milliseconds: 1200),
        onTimeout: () {
          if (!albumSearchCancelToken.isCancelled) {
            albumSearchCancelToken.cancel('Album metadata deadline expired');
          }
          return <ArtistAlbum>[];
        },
      ).catchError((_) => <ArtistAlbum>[]);
      if (cancelToken?.isCancelled ?? false) return const [];
      final stronglyRelevantAlbums = <ArtistAlbum>[];
      for (final alb in albums) {
        final albTitle = alb.title.toLowerCase();
        if (targetedArtist != null &&
            !QueryRelevanceEvaluator.matchesCreditedArtist(
              alb.artistName,
              targetedArtist,
            )) {
          continue;
        }
        final matchesTitle = albTitle == clean.toLowerCase() ||
            albTitle.contains(clean.toLowerCase()) ||
            (coreLower.isNotEmpty &&
                (albTitle == coreLower || albTitle.contains(coreLower))) ||
            QueryRelevanceEvaluator.hasFullQueryCoverage(
              YouTubeVideo(
                id: '',
                title: alb.title,
                channelTitle: alb.artistName,
                thumbnailUrl: '',
                duration: '',
                viewCount: '',
              ),
              query: clean,
            );
        if (matchesTitle) {
          stronglyRelevantAlbums.add(alb);
          if (stronglyRelevantAlbums.length >= 2) break;
        }
      }

      if (stronglyRelevantAlbums.isNotEmpty) {
        final collectionIds = stronglyRelevantAlbums
            .map((a) => a.id.replaceFirst('itunes_', ''))
            .where((id) => id.isNotEmpty)
            .toSet();

        if (collectionIds.isNotEmpty) {
          try {
            final albumTracksCancelToken = _childCancelToken(cancelToken);
            final trackFutures =
                collectionIds.map((id) => itunesMetadataService.getAlbumTracks(
                      id,
                      cancelToken: albumTracksCancelToken,
                    ));
            final trackLists = await Future.wait(trackFutures).timeout(
              const Duration(milliseconds: 1500),
              onTimeout: () {
                if (!albumTracksCancelToken.isCancelled) {
                  albumTracksCancelToken
                      .cancel('Album track lookup deadline expired');
                }
                return <List<ItunesSong>>[];
              },
            );
            if (cancelToken?.isCancelled ?? false) return const [];
            for (final tracks in trackLists) {
              for (final song in tracks) {
                if (targetedArtist != null &&
                    !QueryRelevanceEvaluator.matchesCreditedArtist(
                      song.artistName,
                      targetedArtist,
                      titleOrCredits: song.trackName,
                    )) {
                  continue;
                }
                if (!itunesSongs.any((s) => s.trackId == song.trackId)) {
                  itunesSongs.add(song);
                }
              }
            }
          } catch (_) {}
        }
      }
    }

    if (mbRecordings.isNotEmpty || itunesSongs.isNotEmpty) {
      final candidatePool = <YouTubeVideo>[];

      // Convert MusicBrainz recordings that pass strict relevance & artist check
      for (final rec in mbRecordings) {
        final mbVideo = YouTubeVideo.fromMusicBrainzRecording(rec);
        if (QueryRelevanceEvaluator.isCandidateRelevant(
          mbVideo,
          query: clean,
          expectedArtist: targetedArtist,
        )) {
          candidatePool.add(mbVideo);
        }
      }

      // Convert iTunes songs that pass strict relevance & artist check
      for (final song in itunesSongs) {
        final itVideo = YouTubeVideo.fromItunesSong(song);
        if (QueryRelevanceEvaluator.isCandidateRelevant(
          itVideo,
          query: clean,
          expectedArtist: targetedArtist,
        )) {
          candidatePool.add(itVideo);
        }
      }

      // Merge independently validated YouTube candidates alongside structured
      // iTunes/MusicBrainz results so 5+ global English homonyms never suppress
      // regional or soundtrack YouTube releases.
      for (final yt in ytVideos) {
        if (MusicResultClassifier.isValidMusicTrack(yt, query: clean) &&
            QueryRelevanceEvaluator.evaluateSongRelevance(
              yt,
              query: clean,
              expectedArtist: targetedArtist,
            ).accepted) {
          final representedIndex = candidatePool.indexWhere(
            (existing) => SearchDeduplicator.isSameCanonicalSong(yt, existing),
          );
          if (representedIndex < 0) {
            candidatePool.add(yt);
          } else if (_isPlayableYoutubeResult(yt) &&
              !_isPlayableYoutubeResult(candidatePool[representedIndex])) {
            candidatePool[representedIndex] = _mergeMissingVideoMetadata(
              yt,
              candidatePool[representedIndex],
            );
          }
        }
      }

      // Safe playlist fallback for movie/soundtrack/collection queries when
      // direct iTunes + YouTube search yielded fewer than 5 verified tracks.
      final directCandidateCount = candidatePool.length;
      if (!isDescriptive &&
          candidatePool.length < 5 &&
          _isPlaylistExpansionEligible(clean, isCollectionOrMovie) &&
          !(cancelToken?.isCancelled ?? false)) {
        final expandedTracks = await _expandSoundtrackPlaylists(
          query: clean,
          existingCandidates: candidatePool,
          targetedArtist: targetedArtist,
          cancelToken: cancelToken,
        );
        candidatePool.addAll(expandedTracks);
      }

      if (candidatePool.isNotEmpty) {
        // Pick canonicalArtist ONLY from explicit targetedArtist or a prominent/curated
        // full-coverage artist (never lock an obscure cover act as canonicalArtist).
        YouTubeVideo? fullMatchCandidate;
        for (final c in candidatePool.take(directCandidateCount)) {
          if (!QueryRelevanceEvaluator.hasFullQueryCoverage(c, query: clean)) {
            continue;
          }
          final art = (c.canonicalArtist ?? c.channelTitle).trim();
          final isProminent = art.isNotEmpty &&
              (DeezerArtistRepository.findCuratedByName(art) != null ||
                  artists.any((pa) =>
                      pa.fanCount >= 5000 &&
                      QueryRelevanceEvaluator.matchesCreditedArtist(
                          art, pa.name)));
          if (isProminent) {
            fullMatchCandidate = c;
            break;
          }
          fullMatchCandidate ??= c;
        }
        final fullMatchArtist = fullMatchCandidate?.canonicalArtist;
        final fullMatchIsProminent = fullMatchArtist != null &&
            fullMatchArtist.trim().isNotEmpty &&
            (DeezerArtistRepository.findCuratedByName(fullMatchArtist) !=
                    null ||
                artists.any((pa) =>
                    pa.fanCount >= 5000 &&
                    QueryRelevanceEvaluator.matchesCreditedArtist(
                        fullMatchArtist, pa.name)));
        final String? canonicalArtist =
            targetedArtist ?? (fullMatchIsProminent ? fullMatchArtist : null);

        // Rank using CanonicalMusicRanker: prioritizes canonical studio recordings,
        // elevates prominent performing artists, and heavily penalizes unrequested tribute/cover acts
        final rankedRecordings = <YouTubeVideo>[
          ...CanonicalMusicRanker.rankVideos(
            candidatePool.take(directCandidateCount).toList(),
            query: clean,
            canonicalArtist: canonicalArtist,
            prominentArtists: artists,
          ),
          ...CanonicalMusicRanker.rankVideos(
            candidatePool.skip(directCandidateCount).toList(),
            query: clean,
            canonicalArtist: canonicalArtist,
            prominentArtists: artists,
          ),
        ];

        // Launch non-blocking background cover art resolution from Cover Art Archive
        if (!(cancelToken?.isCancelled ?? false)) {
          _enrichRecordingsWithCoverArt(clean, mbRecordings, rankedRecordings);
        }

        final rankedResults = _filterToRealSongs(
          rankedRecordings,
          query: clean,
          prominentArtists: artists,
          preferredLanguages: preferredLanguages,
        );
        if (!(cancelToken?.isCancelled ?? false) && rankedResults.isNotEmpty) {
          onPartialResults?.call(rankedResults);
        }
        return rankedResults;
      }
    }

    // 2. Stage B Fallback: If structured open metadata discovery had 0 relevant recordings,
    // use already-fetched YouTube search results with strict music, artist, and query relevance filtering
    final rawVideos = ytVideos;
    final validYt = rawVideos
        .where(
            (yt) => MusicResultClassifier.isValidMusicTrack(yt, query: clean))
        .where((yt) => QueryRelevanceEvaluator.evaluateSongRelevance(
              yt,
              query: clean,
              expectedArtist: targetedArtist,
            ).accepted)
        .toList();

    final directVideoCount = validYt.length;
    if (!isDescriptive &&
        validYt.length < 5 &&
        _isPlaylistExpansionEligible(clean, isCollectionOrMovie) &&
        !(cancelToken?.isCancelled ?? false)) {
      final expandedTracks = await _expandSoundtrackPlaylists(
        query: clean,
        existingCandidates: validYt,
        targetedArtist: targetedArtist,
        cancelToken: cancelToken,
      );
      validYt.addAll(expandedTracks);
    }

    if (validYt.isNotEmpty) {
      final ranked = _filterToRealSongs(
        [
          ...CanonicalMusicRanker.rankVideos(
            validYt.take(directVideoCount).toList(),
            query: clean,
            canonicalArtist: targetedArtist,
            prominentArtists: artists,
          ),
          ...CanonicalMusicRanker.rankVideos(
            validYt.skip(directVideoCount).toList(),
            query: clean,
            canonicalArtist: targetedArtist,
            prominentArtists: artists,
          ),
        ],
        query: clean,
        prominentArtists: artists,
        preferredLanguages: preferredLanguages,
      );

      if (!(cancelToken?.isCancelled ?? false) && ranked.isNotEmpty) {
        onPartialResults?.call(ranked);
      }

      if (enrichSynchronously) {
        return await enrichYouTubeResults(ranked, cancelToken: cancelToken);
      }
      return ranked;
    }

    return const [];
  }

  /// Filters out unrequested covers, tribute/8-bit/lullaby bands, derivative edits
  /// (slowed+reverb, 8D/16D, mashups, trap remixes), and soundtrack/deluxe title
  /// duplicates whenever clean canonical recordings exist.
  List<YouTubeVideo> _filterToRealSongs(
    List<YouTubeVideo> ranked, {
    required String query,
    List<ArtistModel> prominentArtists = const [],
    List<String> preferredLanguages = const [],
  }) {
    if (ranked.isEmpty) return ranked;
    final intent = QueryIntent.fromQuery(query);
    final qLower = query.toLowerCase();

    bool isDerivativeOrTribute(YouTubeVideo v) {
      if (CanonicalMusicRanker.isTributeOrCover(v, intent: intent)) {
        return true;
      }
      if (SearchDeduplicator.detectEditType(v, intent) != EditType.none) {
        return true;
      }
      final titleLower = (v.canonicalTitle ?? v.title).toLowerCase();
      final artistLower = (v.canonicalArtist ?? v.channelTitle).toLowerCase();
      if (!qLower.contains('8-bit') &&
          !qLower.contains('8 bit') &&
          (artistLower.contains('8-bit') ||
              artistLower.contains('8 bit') ||
              titleLower.contains('8-bit'))) {
        return true;
      }
      if (!qLower.contains('16d') &&
          !qLower.contains('8d') &&
          (titleLower.contains('16d') || titleLower.contains('8d audio'))) {
        return true;
      }
      if (!intent.wantsSpedUp &&
          (titleLower.contains('sped-up') || titleLower.contains('sped up'))) {
        return true;
      }
      if (!intent.wantsRemix &&
          (titleLower.contains('future trap') ||
              titleLower.contains('trap mix') ||
              titleLower.contains('style mix') ||
              titleLower.contains('club mix') ||
              titleLower.contains('dj mix') ||
              titleLower.contains('lofi'))) {
        return true;
      }
      return false;
    }

    final clean = ranked.where((v) => !isDerivativeOrTribute(v)).toList();
    final pool = clean.isNotEmpty ? clean : ranked;

    // Deduplicate true duplicate uploads while preserving distinct language/version/album variants
    final langRegex = RegExp(
      r'\b(tamil|hindi|telugu|malayalam|kannada|english|bengali|punjabi|marathi)\b',
      caseSensitive: false,
    );
    final seenBaseKeys = <String>{};
    final deduped = <YouTubeVideo>[];
    for (final v in pool) {
      final rawTitle = v.canonicalTitle ?? v.title;
      final baseTitle = SearchDeduplicator.normalizeBaseTitle(
        rawTitle,
        rawTitle: v.rawTitle,
        artist: v.canonicalArtist ?? v.channelTitle,
      ).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
      final langClass = SongLanguageClassifier.classifyVideoDetailed(v);
      final langKey = langClass.hasSupporting && langClass.language != null
          ? langClass.language!.toLowerCase()
          : '';
      final primaryArtist = SearchDeduplicator.normalizePrimaryArtist(
        v.canonicalArtist ?? v.channelTitle,
      ).replaceAll(RegExp(r'[^a-z0-9]'), '');
      final versionKey = v.versionType.name;
      final albumKey = (v.albumName ?? '')
          .toLowerCase()
          .replaceAll(RegExp(r'[^a-z0-9]'), '');
      final key =
          '$baseTitle::$primaryArtist::$langKey::$versionKey::$albumKey';
      if (baseTitle.isEmpty || seenBaseKeys.add(key)) {
        deduped.add(v);
      }
    }

    // Boost candidates matching the user's preferred languages ahead of other language variants.
    final prefSet = preferredLanguages
        .map((l) => l.trim().toLowerCase())
        .where((l) => l.isNotEmpty)
        .toSet();
    if (prefSet.isNotEmpty && deduped.length > 1) {
      final preferred = <YouTubeVideo>[];
      final others = <YouTubeVideo>[];
      for (final v in deduped) {
        if (_matchesPreferredLanguage(v, prefSet, langRegex)) {
          preferred.add(v);
        } else {
          others.add(v);
        }
      }
      if (preferred.isNotEmpty && others.isNotEmpty) {
        deduped
          ..clear()
          ..addAll(preferred)
          ..addAll(others);
      }
    }

    if (QueryRelevanceEvaluator.isDescriptiveMusicQuery(query) &&
        deduped.length > 1) {
      final albumCounts = <String, int>{};
      final artistCounts = <String, int>{};
      final diverse = <YouTubeVideo>[];
      for (final v in deduped) {
        final albumKey = (v.albumName ?? '')
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]'), '');
        final artistKey = (v.canonicalArtist ?? v.channelTitle)
            .toLowerCase()
            .replaceAll(RegExp(r'[^a-z0-9]'), '');
        if (albumKey.isNotEmpty && (albumCounts[albumKey] ?? 0) >= 2) {
          continue;
        }
        if (artistKey.isNotEmpty && (artistCounts[artistKey] ?? 0) >= 2) {
          continue;
        }
        if (albumKey.isNotEmpty) {
          albumCounts[albumKey] = (albumCounts[albumKey] ?? 0) + 1;
        }
        if (artistKey.isNotEmpty) {
          artistCounts[artistKey] = (artistCounts[artistKey] ?? 0) + 1;
        }
        diverse.add(v);
      }
      if (diverse.isNotEmpty) {
        return diverse;
      }
    }

    // If the top match is a prominent/curated artist with full query coverage,
    // drop obscure non-prominent cover acts that share the same title.
    if (deduped.length > 1) {
      final top = deduped.first;
      final topArtist = (top.canonicalArtist ?? top.channelTitle).trim();
      final topIsProminent =
          DeezerArtistRepository.findCuratedByName(topArtist) != null ||
              prominentArtists.any((pa) =>
                  pa.fanCount >= 50000 &&
                  QueryRelevanceEvaluator.matchesCreditedArtist(
                      topArtist, pa.name));
      if (topIsProminent &&
          QueryRelevanceEvaluator.hasFullQueryCoverage(top, query: query)) {
        final topBase = SearchDeduplicator.normalizeBaseTitle(
          top.canonicalTitle ?? top.title,
          rawTitle: top.rawTitle,
          artist: topArtist,
        ).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
        final filtered = deduped.where((v) {
          final art = (v.canonicalArtist ?? v.channelTitle).trim();
          final isProminent = DeezerArtistRepository.findCuratedByName(art) !=
                  null ||
              prominentArtists.any((pa) =>
                  pa.fanCount >= 50000 &&
                  QueryRelevanceEvaluator.matchesCreditedArtist(art, pa.name));
          if (isProminent) return true;
          final vBase = SearchDeduplicator.normalizeBaseTitle(
            v.canonicalTitle ?? v.title,
            rawTitle: v.rawTitle,
            artist: art,
          ).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          return vBase != topBase;
        }).toList();
        if (filtered.isNotEmpty) {
          return filtered.take(8).toList();
        }
      }
    }

    return deduped.take(8).toList();
  }

  /// Returns true if [video] has track/release-level language evidence matching
  /// one of the user's [preferredLanguages] (never inferred from artist metadata alone).
  bool _matchesPreferredLanguage(
    YouTubeVideo video,
    Set<String> preferredLangLower,
    RegExp langRegex,
  ) {
    final classification = SongLanguageClassifier.classifyVideoDetailed(video);
    if (classification.hasSupporting && classification.language != null) {
      return preferredLangLower
          .contains(classification.language!.toLowerCase());
    }
    return false;
  }

  bool _isPlaylistExpansionEligible(String query, bool isCollectionOrMovie) =>
      isPlaylistExpansionEligibleForQuery(query,
          isCollectionOrMovie: isCollectionOrMovie);

  @visibleForTesting
  static bool isPlaylistExpansionEligibleForQuery(
    String query, {
    bool? isCollectionOrMovie,
  }) {
    final lower = query.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');
    if (lower.isEmpty) return false;
    if (isCollectionOrMovie ??
        QueryRelevanceEvaluator.isCollectionQuery(lower)) {
      return true;
    }

    final words = lower.split(' ');
    final explicitSoundtrackCue = words.any(
      (word) => const {'soundtrack', 'ost', 'bgm'}.contains(word),
    );
    final titleCue =
        RegExp(r'\b(?:title\s+(?:song|track)|theme\s+song)\b').hasMatch(lower);
    if (explicitSoundtrackCue || titleCue) return true;

    // Theme intent needs a contextual phrase; a bare franchise or character
    // name remains an ordinary song search. Cap phrase length to avoid broad
    // natural-language searches triggering playlist expansion.
    if (words.length > 6 ||
        words.any((word) => const {'emotional', 'tribute'}.contains(word))) {
      return false;
    }
    if (words.last == 'theme' && words.length >= 2) return true;
    return RegExp(r'\b(?:film|movie|original)\s+score\b').hasMatch(lower);
  }

  /// Safely expands up to 2 high-confidence movie/soundtrack playlists when direct
  /// song discovery returns insufficient individual tracks, validating each track
  /// independently against music, derivative, language, and duplicate rules.
  Future<List<YouTubeVideo>> _expandSoundtrackPlaylists({
    required String query,
    required List<YouTubeVideo> existingCandidates,
    String? targetedArtist,
    CancelToken? cancelToken,
  }) async {
    final expansionToken = _childCancelToken(cancelToken);
    try {
      return await _expandSoundtrackPlaylistsInternal(
        query: query,
        existingCandidates: existingCandidates,
        targetedArtist: targetedArtist,
        cancelToken: expansionToken,
      ).timeout(
        _playlistExpansionBudget,
        onTimeout: () {
          if (!expansionToken.isCancelled) {
            expansionToken.cancel('Playlist expansion deadline expired');
          }
          return <YouTubeVideo>[];
        },
      );
    } catch (_) {
      return const [];
    }
  }

  Future<List<YouTubeVideo>> _expandSoundtrackPlaylistsInternal({
    required String query,
    required List<YouTubeVideo> existingCandidates,
    String? targetedArtist,
    CancelToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) return const [];

    List<OnlinePlaylist> playlists;
    final playlistSearchToken = _childCancelToken(cancelToken);
    try {
      playlists = await searchPlaylists(
        query,
        cancelToken: playlistSearchToken,
      ).timeout(
        _playlistSearchBudget,
        onTimeout: () {
          if (!playlistSearchToken.isCancelled) {
            playlistSearchToken.cancel('Playlist search budget expired');
          }
          return <OnlinePlaylist>[];
        },
      );
    } catch (_) {
      return const [];
    }
    if (playlists.isEmpty || (cancelToken?.isCancelled ?? false)) {
      return const [];
    }

    final cleanLower = query.trim().toLowerCase();
    final coreTokens = QueryRelevanceEvaluator.extractCoreEntity(query)
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((t) =>
            t.isNotEmpty &&
            !QueryRelevanceEvaluator.languageMarkers.contains(t))
        .toList();
    final queryLang = RegExp(
      r'\b(tamil|hindi|telugu|malayalam|kannada|english|bengali|punjabi|marathi)\b',
      caseSensitive: false,
    ).firstMatch(cleanLower)?.group(1)?.toLowerCase();
    final langRegex = RegExp(
      r'\b(tamil|hindi|telugu|malayalam|kannada|english|bengali|punjabi|marathi)\b',
      caseSensitive: false,
    );

    final seenPlaylistIds = <String>{};
    final candidatePlaylists = playlists
        .where((pl) {
          if (pl.id.isEmpty || pl.trackCount < 2) return false;
          if (!seenPlaylistIds.add(pl.id)) return false;
          final plTitle = pl.title.toLowerCase();
          if (coreTokens.isNotEmpty &&
              !coreTokens.every((t) => RegExp(
                    '(^|[^\\p{L}\\p{N}])${RegExp.escape(t)}([^\\p{L}\\p{N}]|\$)',
                    unicode: true,
                  ).hasMatch(plTitle))) {
            return false;
          }
          if (queryLang != null) {
            final plLang =
                langRegex.firstMatch(plTitle)?.group(1)?.toLowerCase();
            if (plLang != null && plLang != queryLang) return false;
          }
          return true;
        })
        .take(2)
        .toList();

    if (candidatePlaylists.isEmpty || (cancelToken?.isCancelled ?? false)) {
      return const [];
    }

    // Fetch up to 2 playlists in parallel (bounded concurrency)
    final fetchedLists = await Future.wait(candidatePlaylists.map((pl) {
      final playlistVideosToken = _childCancelToken(cancelToken);
      return youtubeRepository
          .getPlaylistVideos(
        pl.id,
        limit: 12,
        cancelToken: playlistVideosToken,
      )
          .timeout(
        _playlistVideosBudget,
        onTimeout: () {
          if (!playlistVideosToken.isCancelled) {
            playlistVideosToken.cancel('Playlist video budget expired');
          }
          return <YouTubeVideo>[];
        },
      ).catchError((_) => <YouTubeVideo>[]);
    }));
    if (cancelToken?.isCancelled ?? false) return const [];

    final intent = QueryIntent.fromQuery(query);
    final acceptedTracks = <YouTubeVideo>[];
    final seenIds = <String>{
      for (final c in existingCandidates) c.id,
    };

    // Known composers/artists already confirmed for this soundtrack across
    // direct search and playlist items whose titles explicitly name the movie.
    final soundtrackArtists = <String>{
      for (final c in existingCandidates)
        ...QueryRelevanceEvaluator.extractCreditedArtists(
          c.canonicalArtist ?? c.channelTitle,
        ).map((a) => a.trim().toLowerCase()),
    };
    for (final list in fetchedLists) {
      for (final pv in list) {
        if (QueryRelevanceEvaluator.isCandidateRelevant(pv, query: query)) {
          for (final a in QueryRelevanceEvaluator.extractCreditedArtists(
            pv.canonicalArtist ?? pv.channelTitle,
          )) {
            final norm = a.trim().toLowerCase();
            if (norm.length >= 3) soundtrackArtists.add(norm);
          }
        }
      }
    }

    for (var i = 0; i < candidatePlaylists.length; i++) {
      final pl = candidatePlaylists[i];
      final plLower = pl.title.toLowerCase();
      final isExplicitSoundtrackPlaylist = plLower.contains('ost') ||
          plLower.contains('soundtrack') ||
          plLower.contains('bgm') ||
          plLower.contains('album') ||
          plLower.contains('songs') ||
          plLower.contains('song') ||
          plLower.contains('official playlist');

      for (final pv in fetchedLists[i]) {
        if (pv.id.isEmpty || seenIds.contains(pv.id)) continue;

        if (!MusicResultClassifier.isValidIndividualSong(pv, query: query)) {
          continue;
        }
        if (SearchDeduplicator.detectEditType(pv, intent) != EditType.none) {
          continue;
        }
        if (queryLang != null) {
          final trackHaystack =
              '${pv.rawTitle ?? pv.title} ${pv.rawChannelTitle ?? pv.channelTitle}';
          final trackLang =
              langRegex.firstMatch(trackHaystack)?.group(1)?.toLowerCase();
          if (trackLang != null && trackLang != queryLang) {
            continue;
          }
        }

        final isDirectMatch = QueryRelevanceEvaluator.evaluateSongRelevance(
          pv,
          query: query,
          expectedArtist: targetedArtist,
        ).accepted;

        final trackArtist = pv.canonicalArtist ?? pv.channelTitle;
        final matchesSoundtrackArtist = soundtrackArtists.any(
          (sa) => QueryRelevanceEvaluator.matchesCreditedArtist(
            trackArtist,
            sa,
            titleOrCredits: pv.rawTitle ?? pv.title,
          ),
        );
        final hasVerifiedSoundtrackContext = targetedArtist == null &&
            isExplicitSoundtrackPlaylist &&
            (soundtrackArtists.isEmpty
                ? (DeezerArtistRepository.findCuratedByName(trackArtist) !=
                        null ||
                    MusicResultClassifier.classify(
                          pv,
                          query: query,
                          forIndividualPlayback: true,
                          enableLogging: false,
                        ).confidence ==
                        MusicTrackConfidence.officialMusic)
                : matchesSoundtrackArtist);

        if (!isDirectMatch && !hasVerifiedSoundtrackContext) {
          continue;
        }

        final duplicate = existingCandidates.any(
              (c) => SearchDeduplicator.isSameCanonicalSong(pv, c),
            ) ||
            acceptedTracks.any(
              (c) => SearchDeduplicator.isSameCanonicalSong(pv, c),
            );
        if (duplicate) continue;

        seenIds.add(pv.id);
        acceptedTracks.add(pv);
        if (acceptedTracks.length >= 10) return acceptedTracks;
      }
    }

    return acceptedTracks;
  }

  void _enrichRecordingsWithCoverArt(
    String query,
    List<MusicBrainzRecording> recordings,
    List<YouTubeVideo> videos,
  ) {
    if (recordings.isEmpty || videos.isEmpty) return;
    Future<void>(() async {
      bool updated = false;
      final updatedList = List<YouTubeVideo>.from(videos);

      for (var i = 0; i < updatedList.length && i < 5; i++) {
        final video = updatedList[i];
        if (video.metadataProvider == 'musicbrainz' &&
            (video.mbid != null && video.mbid!.isNotEmpty)) {
          MusicBrainzRecording? rec;
          for (final r in recordings) {
            if (r.mbid == video.mbid) {
              rec = r;
              break;
            }
          }
          if (rec != null) {
            final coverUrl = await musicBrainzService.resolveCoverArtUrl(rec);
            if (coverUrl != null && coverUrl.isNotEmpty) {
              updatedList[i] = updatedList[i].copyWith(
                highResArtworkUrl: coverUrl,
                thumbnailUrl: coverUrl,
              );
              updated = true;
            }
          }
        }
      }

      if (updated) {
        updateCachedResults(query, updatedList);
      }
    }).catchError((_) {});
  }

  /// Asynchronously enriches top YouTube results with studio iTunes metadata and 600x600 artwork.
  Future<List<YouTubeVideo>> enrichYouTubeResults(
    List<YouTubeVideo> videos, {
    CancelToken? cancelToken,
  }) async {
    if (videos.isEmpty || (cancelToken?.isCancelled ?? false)) return videos;
    try {
      final topToEnrich = videos.take(15).toList();
      final enrichedTop = await itunesMetadataService.enrichYouTubeResults(
        topToEnrich,
        cancelToken: cancelToken,
      );
      if (cancelToken?.isCancelled ?? false) return videos;
      return [...enrichedTop, ...videos.skip(15)];
    } catch (_) {
      return videos;
    }
  }

  /// Searches verified online artists via Curated catalog, MusicBrainz, Deezer, and Apple iTunes.
  ///
  /// Completely eliminates random YouTube channel uploaders from artist discovery.
  Future<List<ArtistModel>> searchArtists(
    String query, {
    CancelToken? cancelToken,
  }) async {
    final cleanQuery = _normalizeWhitespace(query);
    if (cleanQuery.isEmpty || (cancelToken?.isCancelled ?? false)) {
      return const [];
    }
    final cacheKey = cleanQuery.toLowerCase();

    final cached = _artistSearchCache[cacheKey];
    if (cached != null && DateTime.now().difference(cached.ts) <= _cacheTtl) {
      return cached.data;
    }

    return _artistInFlight.run(
      key: cacheKey,
      cancelToken: cancelToken,
      onCancel: () => const <ArtistModel>[],
      operation: (transportToken) =>
          _executeSearchArtists(cleanQuery, transportToken),
      onSuccess: (results) {
        if (results.isNotEmpty) {
          if (_artistSearchCache.length >= _maxCacheEntries) {
            _artistSearchCache.remove(_artistSearchCache.keys.first);
          }
          _artistSearchCache[cacheKey] = (data: results, ts: DateTime.now());
        }
      },
    );
  }

  Future<List<ArtistModel>> _executeSearchArtists(
      String cleanQuery, CancelToken? cancelToken) async {
    if (cancelToken?.isCancelled ?? false) return const [];
    final mbCancelToken = _childCancelToken(cancelToken);
    final itunesArtistCancelToken = _childCancelToken(cancelToken);
    final results = await Future.wait([
      artistRepository
          .searchArtists(cleanQuery)
          .timeout(
            const Duration(milliseconds: 2500),
            onTimeout: () => <ArtistModel>[],
          )
          .catchError((_) => <ArtistModel>[]),
      musicBrainzService
          .searchArtistsAsArtistModels(cleanQuery, cancelToken: mbCancelToken)
          .timeout(
        const Duration(milliseconds: 1500),
        onTimeout: () {
          if (!mbCancelToken.isCancelled) {
            mbCancelToken.cancel('MusicBrainz artist deadline expired');
          }
          return <ArtistModel>[];
        },
      ).catchError((_) => <ArtistModel>[]),
      itunesMetadataService
          .searchArtists(cleanQuery, cancelToken: itunesArtistCancelToken)
          .timeout(
        const Duration(milliseconds: 2000),
        onTimeout: () {
          if (!itunesArtistCancelToken.isCancelled) {
            itunesArtistCancelToken.cancel('iTunes artist deadline expired');
          }
          return <ArtistModel>[];
        },
      ).catchError((_) => <ArtistModel>[]),
    ]);
    if (cancelToken?.isCancelled ?? false) return const [];

    final deezerCurated = results[0];
    final mbArtists = results[1];
    final itunesArtists = results[2];

    // Infer performing artist from canonical song discovery if query is a song title (e.g. "brooklyn baby")
    // Use iTunes song search for instantaneous artist inference to preserve MusicBrainz rate limiter for main track discovery
    final inferredSongArtists = <ArtistModel>[];
    final verifiedInferredIds = <String>{};

    if (!QueryRelevanceEvaluator.isCollectionQuery(cleanQuery)) {
      try {
        final itunesSongsToken = _childCancelToken(cancelToken);
        final itunesTop = await itunesMetadataService.searchSongs(cleanQuery,
            limit: 3, cancelToken: itunesSongsToken);
        for (final song in itunesTop) {
          if (cancelToken?.isCancelled ?? false) break;
          final itVideo = YouTubeVideo.fromItunesSong(song);
          if (song.artistName.isNotEmpty &&
              MusicResultClassifier.isValidMusicTrack(itVideo,
                  query: cleanQuery) &&
              QueryRelevanceEvaluator.isCandidateRelevant(itVideo,
                  query: cleanQuery)) {
            final primaryArtist = song.artistName
                .split(RegExp(r'\s*(?:,|/|&|\bfeat\.?\b|\bft\.?\b)\s*',
                    caseSensitive: false))
                .first
                .trim();
            final lookupName =
                primaryArtist.isNotEmpty ? primaryArtist : song.artistName;
            final curated =
                DeezerArtistRepository.findCuratedByName(lookupName) ??
                    DeezerArtistRepository.findCuratedByName(song.artistName);
            if (curated != null) {
              inferredSongArtists.add(curated);
              verifiedInferredIds.add(curated.id);
            } else {
              final resolved = await artistRepository
                  .searchArtists(lookupName)
                  .timeout(
                    const Duration(milliseconds: 1500),
                    onTimeout: () => <ArtistModel>[],
                  )
                  .catchError((_) => <ArtistModel>[]);
              if (resolved.isNotEmpty &&
                  QueryRelevanceEvaluator.matchesCreditedArtist(
                    resolved.first.name,
                    lookupName,
                  )) {
                inferredSongArtists.add(resolved.first);
                verifiedInferredIds.add(resolved.first.id);
              }
            }
          }
        }
      } catch (_) {}
    }

    return mergeAndDeduplicateArtists(
      curatedAndDeezer: [
        ...inferredSongArtists,
        ...deezerCurated,
        ...mbArtists
      ],
      itunesArtists: itunesArtists,
      query: cleanQuery,
      verifiedInferredArtistIds: verifiedInferredIds,
    );
  }

  /// Returns true when two artist records with the same canonical name carry
  /// positive, conflicting identity evidence (meaning they are distinct artists).
  static bool _hasConflictingArtistIdentity(ArtistModel a, ArtistModel b) {
    if (a.id == b.id) return false;

    final aBio = (a.bio ?? '').trim().toLowerCase();
    final bBio = (b.bio ?? '').trim().toLowerCase();
    if (aBio.isNotEmpty &&
        bBio.isNotEmpty &&
        aBio != bBio &&
        !aBio.contains(bBio) &&
        !bBio.contains(aBio)) {
      return true;
    }

    final aCountry = (a.country ?? '').trim().toUpperCase();
    final bCountry = (b.country ?? '').trim().toUpperCase();
    if (aCountry.isNotEmpty && bCountry.isNotEmpty && aCountry != bCountry) {
      return true;
    }

    if (a.genres.isNotEmpty && b.genres.isNotEmpty) {
      final aGenres = a.genres.map((g) => g.trim().toLowerCase()).toSet();
      final bGenres = b.genres.map((g) => g.trim().toLowerCase()).toSet();
      if (aGenres.intersection(bGenres).isEmpty) {
        return true;
      }
    }

    // Same-provider records with different stable IDs are distinct artists
    // unless both are unverified, imageless, 0-fan stubs with no metadata.
    final aProv = a.resolvedProvider;
    final bProv = b.resolvedProvider;
    if (aProv != 'unknown' && aProv == bProv) {
      final aHasSignal = a.hasValidImage ||
          a.fanCount > 0 ||
          aBio.isNotEmpty ||
          aCountry.isNotEmpty ||
          a.genres.isNotEmpty;
      final bHasSignal = b.hasValidImage ||
          b.fanCount > 0 ||
          bBio.isNotEmpty ||
          bCountry.isNotEmpty ||
          b.genres.isNotEmpty;
      if (aHasSignal && bHasSignal) {
        return true;
      }
    }

    return false;
  }

  /// Merges [secondary] into [primary], preserving stable provider IDs and
  /// combining non-conflicting metadata.
  static ArtistModel _mergeArtistRecords(
    ArtistModel primary,
    ArtistModel secondary,
  ) {
    final altIds = <String, String>{
      ...primary.alternateProviderIds,
      ...secondary.alternateProviderIds,
    };
    if (primary.id.isNotEmpty) {
      altIds[primary.resolvedProvider] = primary.id;
    }
    if (secondary.id.isNotEmpty && secondary.id != primary.id) {
      altIds.putIfAbsent(secondary.resolvedProvider, () => secondary.id);
    }

    final mergedGenres =
        <String>{...primary.genres, ...secondary.genres}.toList();
    final mergedLanguages =
        <String>{...primary.languages, ...secondary.languages}.toList();

    return primary.copyWith(
      imageUrl: primary.hasValidImage
          ? primary.imageUrl
          : (secondary.hasValidImage ? secondary.imageUrl : primary.imageUrl),
      fanCount: primary.fanCount >= secondary.fanCount
          ? primary.fanCount
          : secondary.fanCount,
      genres: mergedGenres,
      languages: mergedLanguages,
      bio: (primary.bio != null && primary.bio!.trim().isNotEmpty)
          ? primary.bio
          : secondary.bio,
      entityType:
          (primary.entityType != null && primary.entityType!.trim().isNotEmpty)
              ? primary.entityType
              : secondary.entityType,
      country: (primary.country != null && primary.country!.trim().isNotEmpty)
          ? primary.country
          : secondary.country,
      verified: primary.verified || secondary.verified,
      alternateProviderIds: altIds,
    );
  }

  /// Merges and deduplicates artist results across providers:
  /// - Preserves stable identities (Deezer ID, MusicBrainz MBID, iTunes ID).
  /// - Enriches portrait URLs and metadata when compatible cross-provider records match.
  /// - Never assumes two artists with identical names are the same person when
  ///   provider IDs and identity evidence conflict.
  static List<ArtistModel> mergeAndDeduplicateArtists({
    required List<ArtistModel> curatedAndDeezer,
    List<ArtistModel> itunesArtists = const [],
    List<ArtistModel> youtubeArtists = const [],
    required String query,
    Set<String> verifiedInferredArtistIds = const {},
  }) {
    final seenIds = <String>{};
    final merged = <ArtistModel>[];

    String canonical(String s) =>
        s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final cleanQuery = query.trim().toLowerCase();
    final queryCanonical = canonical(cleanQuery);

    void addOrMergeArtist(ArtistModel candidate) {
      if (candidate.id.isEmpty) return;
      if (!seenIds.add(candidate.id)) return;

      var effective = candidate;
      final curated = DeezerArtistRepository.findCuratedByName(candidate.name);
      if (curated != null) {
        effective = effective.copyWith(
          imageUrl:
              curated.hasValidImage ? curated.imageUrl : effective.imageUrl,
          languages: curated.languages.isNotEmpty
              ? curated.languages
              : effective.languages,
          fanCount:
              curated.fanCount > 0 ? curated.fanCount : effective.fanCount,
          verified: true,
        );
      }

      final cName = canonical(effective.name);
      if (cName.isNotEmpty) {
        for (int i = 0; i < merged.length; i++) {
          final existing = merged[i];
          if (canonical(existing.name) != cName) continue;
          if (!_hasConflictingArtistIdentity(existing, effective)) {
            merged[i] = _mergeArtistRecords(existing, effective);
            return;
          }
        }
      }

      merged.add(
        effective.copyWith(
          alternateProviderIds: {
            ...effective.alternateProviderIds,
            if (effective.id.isNotEmpty)
              effective.resolvedProvider: effective.id,
          },
        ),
      );
    }

    // 1. Process Curated / Deezer / MusicBrainz artists
    for (final artist in curatedAndDeezer) {
      if (artist.id.isEmpty) continue;
      final isCurated =
          DeezerArtistRepository.findCuratedByName(artist.name) != null;
      if (!isCurated &&
          !verifiedInferredArtistIds.contains(artist.id) &&
          !QueryRelevanceEvaluator.isArtistRelevant(artist.name,
              query: cleanQuery)) {
        continue;
      }
      if (!ArtistClassifier.isLegitimateMusicArtist(
        artist.name,
        fanCount: artist.fanCount,
        query: cleanQuery,
      )) {
        continue;
      }
      addOrMergeArtist(artist);
    }

    // 2. Process Apple iTunes artists
    for (final itArtist in itunesArtists) {
      if (itArtist.id.isEmpty) continue;
      if (!verifiedInferredArtistIds.contains(itArtist.id) &&
          !QueryRelevanceEvaluator.isArtistRelevant(itArtist.name,
              query: cleanQuery)) {
        continue;
      }
      if (!ArtistClassifier.isLegitimateMusicArtist(
        itArtist.name,
        query: cleanQuery,
      )) {
        continue;
      }
      addOrMergeArtist(itArtist);
    }

    // 3. Process any legacy YouTube artists (only if valid music artists)
    for (final ytArtist in youtubeArtists) {
      if (ytArtist.id.isEmpty) continue;
      if (!ArtistClassifier.isLegitimateMusicArtist(
        ytArtist.name,
        query: cleanQuery,
      )) {
        continue;
      }
      addOrMergeArtist(ytArtist);
    }

    // Prioritize prominent artists and verified curated artists over obscure homonyms
    merged.sort((a, b) {
      final aIsCurated =
          DeezerArtistRepository.findCuratedByName(a.name) != null;
      final bIsCurated =
          DeezerArtistRepository.findCuratedByName(b.name) != null;

      // Curated/verified performing artists take precedence over obscure entities (< 5000 fans)
      if (aIsCurated && !bIsCurated && b.fanCount < 5000) return -1;
      if (!aIsCurated && bIsCurated && a.fanCount < 5000) return 1;

      // Prominent artists with significant fan base (e.g. >= 50,000 fans) take priority over obscure homonyms (< 1,000 fans)
      if (a.fanCount >= 50000 && b.fanCount < 1000) return -1;
      if (b.fanCount >= 50000 && a.fanCount < 1000) return 1;

      final aName = a.name.toLowerCase();
      final bName = b.name.toLowerCase();
      final aExact = aName == cleanQuery || canonical(aName) == queryCanonical;
      final bExact = bName == cleanQuery || canonical(bName) == queryCanonical;

      final aEligibleExact = aExact && (aIsCurated || a.fanCount >= 1000);
      final bEligibleExact = bExact && (bIsCurated || b.fanCount >= 1000);
      if (aEligibleExact && !bEligibleExact) return -1;
      if (!aEligibleExact && bEligibleExact) return 1;

      final aStarts = aName.startsWith(cleanQuery);
      final bStarts = bName.startsWith(cleanQuery);
      final aEligibleStarts = aStarts && (aIsCurated || a.fanCount >= 1000);
      final bEligibleStarts = bStarts && (bIsCurated || b.fanCount >= 1000);
      if (aEligibleStarts && !bEligibleStarts) return -1;
      if (!aEligibleStarts && bEligibleStarts) return 1;

      if (aIsCurated && !bIsCurated) return -1;
      if (!aIsCurated && bIsCurated) return 1;

      if (aExact && !bExact) return -1;
      if (!aExact && bExact) return 1;

      if (aStarts && !bStarts) return -1;
      if (!aStarts && bStarts) return 1;

      return b.fanCount.compareTo(a.fanCount);
    });

    // When discovery already found a prominent/curated performing artist
    // (e.g. from song attribution or canonical metadata), drop obscure
    // unverified homonyms (< 500 fans) that only matched song-title text.
    final hasStrongArtist = merged.any(
      (a) =>
          DeezerArtistRepository.findCuratedByName(a.name) != null ||
          a.fanCount >= 50000,
    );
    if (hasStrongArtist) {
      merged.removeWhere((a) {
        final isCurated =
            DeezerArtistRepository.findCuratedByName(a.name) != null;
        if (isCurated || a.fanCount >= 500) return false;
        if (verifiedInferredArtistIds.contains(a.id)) return false;
        return true;
      });
    }

    return merged;
  }

  /// Searches verified online albums for matching artist entities via Apple iTunes and Deezer.
  Future<List<ArtistAlbum>> searchAlbums(
    String query, {
    List<ArtistModel>? matchedArtists,
    CancelToken? cancelToken,
  }) async {
    final normalizedQuery = _normalizeWhitespace(query);
    final cacheKey = normalizedQuery.toLowerCase();
    if (normalizedQuery.isEmpty || (cancelToken?.isCancelled ?? false)) {
      return const [];
    }

    final cached = _albumSearchCache[cacheKey];
    if (cached != null && DateTime.now().difference(cached.ts) <= _cacheTtl) {
      return cached.data;
    }

    return _albumInFlight.run(
      key: cacheKey,
      cancelToken: cancelToken,
      onCancel: () => const <ArtistAlbum>[],
      operation: (transportToken) => _executeSearchAlbums(
        normalizedQuery,
        matchedArtists: matchedArtists,
        cancelToken: transportToken,
      ),
      onSuccess: (results) {
        if (results.isNotEmpty) {
          if (_albumSearchCache.length >= _maxCacheEntries) {
            _albumSearchCache.remove(_albumSearchCache.keys.first);
          }
          _albumSearchCache[cacheKey] = (data: results, ts: DateTime.now());
        }
      },
    );
  }

  Future<List<ArtistAlbum>> _executeSearchAlbums(
    String cleanQuery, {
    List<ArtistModel>? matchedArtists,
    CancelToken? cancelToken,
  }) async {
    final artists = (matchedArtists != null && matchedArtists.isNotEmpty)
        ? matchedArtists
        : await searchArtists(cleanQuery, cancelToken: cancelToken);
    if (cancelToken?.isCancelled ?? false) return const [];

    final targetedArtist =
        QueryRelevanceEvaluator.detectTargetedArtist(cleanQuery, artists);
    final cachedSongs = _searchCache[cleanQuery]?.results ?? const [];
    final matchedSongAlbums = cachedSongs
        .map((v) => v.albumName ?? '')
        .where((a) => a.trim().isNotEmpty)
        .toList();

    final resultAlbums = <ArtistAlbum>[];
    final seenAlbumTitles = <String>{};

    // 1. Direct Apple iTunes Album Search for verified studio releases,
    // strictly filtered for category-aware album relevance.
    try {
      var itunesAlbums = await itunesMetadataService.searchAlbums(
        cleanQuery,
        limit: 6,
        cancelToken: cancelToken,
      );
      if (itunesAlbums.isEmpty && !(cancelToken?.isCancelled ?? false)) {
        final coreAlbumQuery =
            QueryRelevanceEvaluator.extractCoreEntity(cleanQuery);
        if (coreAlbumQuery.isNotEmpty &&
            coreAlbumQuery.toLowerCase() != cleanQuery.toLowerCase()) {
          itunesAlbums = await itunesMetadataService.searchAlbums(
            coreAlbumQuery,
            limit: 6,
            cancelToken: cancelToken,
          );
        }
      }
      if (cancelToken?.isCancelled ?? false) return const [];
      for (final alb in itunesAlbums) {
        final eval = QueryRelevanceEvaluator.evaluateAlbumRelevance(
          alb,
          query: cleanQuery,
          targetedArtist: targetedArtist,
          matchedSongAlbums: matchedSongAlbums,
        );
        if (!eval.accepted) continue;
        if (seenAlbumTitles.add(alb.title.toLowerCase())) {
          resultAlbums.add(alb);
        }
      }
    } catch (_) {}

    // 2. Artist Discography Albums via Deezer (only when the query explicitly targets
    // an artist, or when an album passes strict album relevance).
    if (targetedArtist != null) {
      for (final artist in artists.take(2)) {
        if (cancelToken?.isCancelled ?? false) break;
        try {
          final deezerId = (int.tryParse(artist.id) != null)
              ? artist.id
              : (DeezerArtistRepository.findCuratedByName(artist.name)?.id ??
                  '');
          if (deezerId.isNotEmpty) {
            final albums = await artistRepository.getArtistAlbums(deezerId);
            for (final alb in albums) {
              final eval = QueryRelevanceEvaluator.evaluateAlbumRelevance(
                alb,
                query: cleanQuery,
                targetedArtist: targetedArtist,
                matchedSongAlbums: matchedSongAlbums,
              );
              if (!eval.accepted) continue;
              if (seenAlbumTitles.add(alb.title.toLowerCase())) {
                resultAlbums.add(alb);
              }
            }
          }
        } catch (_) {}
      }
    }

    return resultAlbums;
  }

  /// Searches online YouTube Music playlists.
  Future<List<OnlinePlaylist>> searchPlaylists(
    String query, {
    CancelToken? cancelToken,
  }) async {
    final cleanQuery = _normalizeWhitespace(query);
    if (cleanQuery.isEmpty || (cancelToken?.isCancelled ?? false)) {
      return const [];
    }
    final cacheKey = cleanQuery.toLowerCase();

    final cached = _playlistSearchCache[cacheKey];
    if (cached != null && DateTime.now().difference(cached.ts) <= _cacheTtl) {
      return cached.data;
    }

    var timedOut = false;
    final results = await _playlistInFlight.run(
      key: cacheKey,
      cancelToken: cancelToken,
      timeout: _playlistSearchBudget,
      onCancel: () {
        if (!(cancelToken?.isCancelled ?? false)) {
          timedOut = true;
        }
        return const <OnlinePlaylist>[];
      },
      operation: (transportToken) => youtubeRepository
          .searchPlaylists(
            cleanQuery,
            cancelToken: transportToken,
          )
          .then(
            (items) => MusicResultClassifier.filterAndRankMusicPlaylists(
              items,
              query: cleanQuery,
            ),
          )
          .catchError((Object error) {
        if (transportToken.isCancelled) return const <OnlinePlaylist>[];
        return const <OnlinePlaylist>[];
      }),
      onSuccess: (items) {
        if (items.isNotEmpty) {
          if (_playlistSearchCache.length >= _maxCacheEntries) {
            _playlistSearchCache.remove(_playlistSearchCache.keys.first);
          }
          _playlistSearchCache[cacheKey] = (data: items, ts: DateTime.now());
        }
      },
    );

    if (timedOut) {
      throw TimeoutException('Playlist search timed out');
    }
    if (cancelToken?.isCancelled ?? false) {
      throw cancelToken!.cancelError ??
          DioException.requestCancelled(
            requestOptions: RequestOptions(path: '/playlist/search'),
            reason: 'Playlist search cancelled',
          );
    }
    return results;
  }

  /// In-memory cache for live music suggestions (cacheKey -> timestamped entry).
  final Map<String, _CachedLiveSuggestions> _liveSuggestionsCache = {};
  static const int _maxLiveCache = 50;

  static String _buildLiveSuggestionsCacheKey(
    String cleanQuery, {
    required List<MediaSong> localSongs,
    required List<MediaArtist> localArtists,
    required List<MediaAlbum> localAlbums,
    required List<MediaPlaylist> localPlaylists,
  }) {
    final base = cleanQuery.toLowerCase();
    if (localSongs.isEmpty &&
        localArtists.isEmpty &&
        localAlbums.isEmpty &&
        localPlaylists.isEmpty) {
      return base;
    }
    return '$base::l=${localSongs.length}:${localArtists.length}:${localAlbums.length}:${localPlaylists.length}';
  }

  /// Fetches Spotify-inspired music entity live suggestions (Artists, Songs, Albums, Playlists).
  Future<List<MusicSuggestion>> getLiveMusicSuggestions({
    required String query,
    List<MediaSong> localSongs = const [],
    List<MediaArtist> localArtists = const [],
    List<MediaAlbum> localAlbums = const [],
    List<MediaPlaylist> localPlaylists = const [],
    CancelToken? cancelToken,
  }) async {
    final cleanQuery = _normalizeWhitespace(query);
    if (cleanQuery.isEmpty || (cancelToken?.isCancelled ?? false)) {
      return const [];
    }

    final cacheKey = _buildLiveSuggestionsCacheKey(
      cleanQuery,
      localSongs: localSongs,
      localArtists: localArtists,
      localAlbums: localAlbums,
      localPlaylists: localPlaylists,
    );
    final now = _now();
    final cached = _liveSuggestionsCache[cacheKey];
    if (cached != null) {
      if (!cached.isExpired(now)) {
        return cached.suggestions;
      }
      _liveSuggestionsCache.remove(cacheKey);
    }

    final requestGeneration = ++_liveSuggestionGeneration;
    return _liveSuggestionsInFlight.run(
      key: cacheKey,
      cancelToken: cancelToken,
      onCancel: () => const <MusicSuggestion>[],
      operation: (transportToken) => _executeLiveMusicSuggestions(
        cleanQuery: cleanQuery,
        cacheKey: cacheKey,
        requestGeneration: requestGeneration,
        localSongs: localSongs,
        localArtists: localArtists,
        localAlbums: localAlbums,
        localPlaylists: localPlaylists,
        cancelToken: transportToken,
      ),
    );
  }

  Future<List<MusicSuggestion>> _executeLiveMusicSuggestions({
    required String cleanQuery,
    required String cacheKey,
    required int requestGeneration,
    required List<MediaSong> localSongs,
    required List<MediaArtist> localArtists,
    required List<MediaAlbum> localAlbums,
    required List<MediaPlaylist> localPlaylists,
    required CancelToken cancelToken,
  }) async {
    if (cancelToken.isCancelled) return const [];

    final lowerQuery = cleanQuery.toLowerCase();
    final normQuery = lowerQuery.replaceAll(RegExp(r'[^a-z0-9]'), '');

    // 1. Local Library Instant Matches
    final localArtistSuggestions = <MusicSuggestion>[];
    for (final artist in localArtists) {
      if (artist.name.toLowerCase().contains(lowerQuery)) {
        localArtistSuggestions.add(MusicSuggestion(
          id: artist.id,
          title: artist.name,
          subtitle: null,
          imageUrl: artist.artworkPath,
          type: SuggestionType.artist,
          isOnline: false,
          source: 'Local',
          entity: artist,
        ));
      }
    }

    final localSongSuggestions = <MusicSuggestion>[];
    for (final song in localSongs) {
      if (song.title.toLowerCase().contains(lowerQuery) ||
          song.artist.toLowerCase().contains(lowerQuery)) {
        localSongSuggestions.add(MusicSuggestion(
          id: song.id,
          title: song.title,
          subtitle: song.artist,
          imageUrl: song.artworkPath,
          type: SuggestionType.song,
          isOnline: false,
          source: 'Local',
          entity: song,
        ));
      }
    }

    final localAlbumSuggestions = <MusicSuggestion>[];
    for (final album in localAlbums) {
      if (album.title.toLowerCase().contains(lowerQuery) ||
          album.artist.toLowerCase().contains(lowerQuery)) {
        localAlbumSuggestions.add(MusicSuggestion(
          id: album.id,
          title: album.title,
          subtitle: album.artist,
          imageUrl: album.artworkPath,
          type: SuggestionType.album,
          isOnline: false,
          source: 'Local',
          entity: album,
        ));
      }
    }

    final localPlaylistSuggestions = <MusicSuggestion>[];
    for (final playlist in localPlaylists) {
      if (playlist.name.toLowerCase().contains(lowerQuery)) {
        localPlaylistSuggestions.add(MusicSuggestion(
          id: playlist.id,
          title: playlist.name,
          subtitle: '${playlist.trackCount} tracks',
          imageUrl: null,
          type: SuggestionType.playlist,
          isOnline: false,
          source: 'Local',
          entity: playlist,
        ));
      }
    }

    // 2. Fetch Online Candidates in Parallel (fast search with timeouts & isolated child tokens)
    List<ArtistModel> onlineArtists = const [];
    List<YouTubeVideo> onlineVideos = const [];
    List<OnlinePlaylist> onlinePlaylists = const [];

    bool artistsFailed = false;
    bool videosFailed = false;
    bool playlistsFailed = false;
    bool albumsFailed = false;

    final artistsToken = _childCancelToken(cancelToken);
    final videosToken = _childCancelToken(cancelToken);
    final playlistsToken = _childCancelToken(cancelToken);

    try {
      final results = await Future.wait([
        searchArtists(cleanQuery, cancelToken: artistsToken).timeout(
          const Duration(milliseconds: 2500),
          onTimeout: () {
            if (!artistsToken.isCancelled) {
              artistsToken.cancel('Suggestion artists timeout');
            }
            artistsFailed = true;
            return <ArtistModel>[];
          },
        ).catchError((_) {
          artistsFailed = true;
          return <ArtistModel>[];
        }),
        youtubeRepository.search(cleanQuery, cancelToken: videosToken).timeout(
          const Duration(milliseconds: 3000),
          onTimeout: () {
            if (!videosToken.isCancelled) {
              videosToken.cancel('Suggestion YouTube timeout');
            }
            videosFailed = true;
            return <YouTubeVideo>[];
          },
        ).catchError((_) {
          videosFailed = true;
          return <YouTubeVideo>[];
        }),
        searchPlaylists(cleanQuery, cancelToken: playlistsToken).timeout(
          const Duration(milliseconds: 2000),
          onTimeout: () {
            if (!playlistsToken.isCancelled) {
              playlistsToken.cancel('Suggestion playlists timeout');
            }
            playlistsFailed = true;
            return <OnlinePlaylist>[];
          },
        ).catchError((_) {
          playlistsFailed = true;
          return <OnlinePlaylist>[];
        }),
      ]);

      onlineArtists = results[0] as List<ArtistModel>;
      onlineVideos = results[1] as List<YouTubeVideo>;
      onlinePlaylists = results[2] as List<OnlinePlaylist>;
    } catch (_) {
      artistsFailed = true;
      videosFailed = true;
      playlistsFailed = true;
    }

    if (cancelToken.isCancelled) return const [];

    // Fetch albums for top artist if available and artist matches
    List<ArtistAlbum> onlineAlbums = const [];
    if (onlineArtists.isNotEmpty && !cancelToken.isCancelled) {
      final albumsToken = _childCancelToken(cancelToken);
      try {
        onlineAlbums = await searchAlbums(
          cleanQuery,
          matchedArtists: onlineArtists.take(1).toList(),
          cancelToken: albumsToken,
        ).timeout(
          const Duration(milliseconds: 1500),
          onTimeout: () {
            if (!albumsToken.isCancelled) {
              albumsToken.cancel('Suggestion albums timeout');
            }
            albumsFailed = true;
            return <ArtistAlbum>[];
          },
        );
      } catch (_) {
        albumsFailed = true;
      }
    }

    // 3. Determine Query Intent & Map Online Candidates
    final exactArtistMatch = onlineArtists.cast<ArtistModel?>().firstWhere(
          (a) =>
              a != null &&
              (a.name.toLowerCase() == lowerQuery ||
                  a.name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '') ==
                      normQuery),
          orElse: () => null,
        );

    final prefixArtistMatch = onlineArtists.cast<ArtistModel?>().firstWhere(
          (a) =>
              a != null &&
              (a.name.toLowerCase().startsWith(lowerQuery) ||
                  lowerQuery.startsWith(a.name.toLowerCase())),
          orElse: () => null,
        );

    final topArtist = exactArtistMatch ??
        prefixArtistMatch ??
        (onlineArtists.isNotEmpty ? onlineArtists.first : null);

    final hasExactSongTitleMatch = onlineVideos.any((v) {
      final rawTitle = (v.canonicalTitle ?? v.title)
          .replaceAll(RegExp(r'\s*[\(\[].*?[\)\]]'), '')
          .trim()
          .toLowerCase();
      return rawTitle == lowerQuery ||
          rawTitle.replaceAll(RegExp(r'[^a-z0-9]'), '') == normQuery;
    });

    final isProminentArtist = topArtist != null &&
        (DeezerArtistRepository.findCuratedByName(topArtist.name) != null ||
            topArtist.fanCount >= 50000);
    final isArtistQuery = topArtist != null &&
        isProminentArtist &&
        (!hasExactSongTitleMatch ||
            DeezerArtistRepository.findCuratedByName(topArtist.name) != null) &&
        (topArtist == exactArtistMatch ||
            topArtist == prefixArtistMatch ||
            DeezerArtistRepository.findCuratedByName(topArtist.name) != null);
    final targetedArtist = isArtistQuery ? topArtist.name : null;

    if (cancelToken.isCancelled) return const [];

    final onlineArtistSuggestions = <MusicSuggestion>[];
    if (topArtist != null) {
      onlineArtistSuggestions.add(MusicSuggestion(
        id: topArtist.id,
        title: topArtist.name,
        subtitle: null,
        imageUrl: topArtist.imageUrl,
        type: SuggestionType.artist,
        isOnline: true,
        source: 'YouTube',
        entity: topArtist,
      ));
    }

    final filteredOnlineVideos = onlineVideos
        .where((v) =>
            MusicResultClassifier.isValidMusicTrack(v, query: cleanQuery))
        .where((v) => QueryRelevanceEvaluator.isCandidateRelevant(
              v,
              query: cleanQuery,
              expectedArtist: targetedArtist,
            ))
        .toList();

    final onlineSongSuggestions = <MusicSuggestion>[];
    for (final v in filteredOnlineVideos.take(8)) {
      onlineSongSuggestions.add(MusicSuggestion(
        id: v.id,
        title: v.canonicalTitle ?? v.title,
        subtitle: v.canonicalArtist ?? v.channelTitle,
        imageUrl: v.highResArtworkUrl ?? v.thumbnailUrl,
        type: SuggestionType.song,
        isOnline: true,
        source: 'YouTube',
        entity: v,
      ));
    }

    final onlineAlbumSuggestions = <MusicSuggestion>[];
    for (final alb in onlineAlbums) {
      if (targetedArtist != null &&
          !QueryRelevanceEvaluator.matchesCreditedArtist(
            alb.artistName,
            targetedArtist,
          )) {
        continue;
      }
      if (!QueryRelevanceEvaluator.isCandidateRelevant(
        YouTubeVideo(
          id: alb.id,
          title: alb.title,
          channelTitle: alb.artistName,
          thumbnailUrl: alb.coverUrl,
          duration: '',
          viewCount: '',
        ),
        query: cleanQuery,
        expectedArtist: targetedArtist,
      )) {
        continue;
      }
      onlineAlbumSuggestions.add(MusicSuggestion(
        id: alb.id,
        title: alb.title,
        subtitle: alb.artistName,
        imageUrl: alb.coverUrl,
        type: SuggestionType.album,
        isOnline: true,
        source: 'YouTube',
        entity: alb,
      ));
      if (onlineAlbumSuggestions.length >= 2) break;
    }

    final onlinePlaylistSuggestions = <MusicSuggestion>[];
    for (final p in onlinePlaylists.take(1)) {
      onlinePlaylistSuggestions.add(MusicSuggestion(
        id: p.id,
        title: p.title,
        subtitle: p.author,
        imageUrl: p.thumbnailUrl,
        type: SuggestionType.playlist,
        isOnline: true,
        source: 'YouTube',
        entity: p,
      ));
    }

    // 4. Combined Assembly with Stable Source-Specific Keys
    final suggestions = <MusicSuggestion>[];
    final seenKeys = <String>{};

    void addSuggestion(MusicSuggestion s) {
      final key = '${s.sourceLabel}_${s.type.name}_${s.id}';
      if (seenKeys.add(key)) {
        suggestions.add(s);
      }
    }

    // Priority A: Top Artist (if artist query intent)
    if (isArtistQuery && onlineArtistSuggestions.isNotEmpty) {
      addSuggestion(onlineArtistSuggestions.first);
    } else if (localArtistSuggestions.isNotEmpty) {
      addSuggestion(localArtistSuggestions.first);
    }

    // Priority B: Songs (Fairly merge Local and Online YouTube Music)
    final localIter = localSongSuggestions.iterator;
    final onlineIter = onlineSongSuggestions.iterator;

    int localAdded = 0;
    int onlineAdded = 0;
    const maxSongs = 5;

    while ((localAdded + onlineAdded) < maxSongs && suggestions.length < 5) {
      bool advanced = false;

      // Online YouTube song
      if (onlineIter.moveNext()) {
        addSuggestion(onlineIter.current);
        onlineAdded++;
        advanced = true;
      }

      // Local song
      if (localIter.moveNext()) {
        addSuggestion(localIter.current);
        localAdded++;
        advanced = true;
      }

      if (!advanced) break;
    }

    // If remaining slots and query was not primarily artist, add top artist
    if (!isArtistQuery && suggestions.length < 5) {
      if (onlineArtistSuggestions.isNotEmpty) {
        addSuggestion(onlineArtistSuggestions.first);
      } else if (localArtistSuggestions.isNotEmpty) {
        addSuggestion(localArtistSuggestions.first);
      }
    }

    // Priority C: Albums / Playlists (1 slot if space)
    if (suggestions.length < 6) {
      if (localAlbumSuggestions.isNotEmpty) {
        addSuggestion(localAlbumSuggestions.first);
      } else if (onlineAlbumSuggestions.isNotEmpty) {
        addSuggestion(onlineAlbumSuggestions.first);
      } else if (localPlaylistSuggestions.isNotEmpty) {
        addSuggestion(localPlaylistSuggestions.first);
      } else if (onlinePlaylistSuggestions.isNotEmpty) {
        addSuggestion(onlinePlaylistSuggestions.first);
      }
    }

    // Cap suggestions at 6 music entities to keep UI compact and scannable
    final capped = suggestions.take(6).toList();

    // 5. Append secondary Search Query action at the bottom
    capped.add(MusicSuggestion(
      id: 'search_query_$cleanQuery',
      title: 'Search for "$cleanQuery"',
      subtitle: null,
      imageUrl: null,
      type: SuggestionType.searchQuery,
      entity: cleanQuery,
    ));

    if (cancelToken.isCancelled) return const [];

    final entitySuggestions =
        capped.where((s) => s.type != SuggestionType.searchQuery).toList();
    final hasOnlineEntities = entitySuggestions.any((s) => s.isOnline);
    final hasLocalEntities = entitySuggestions.any((s) => !s.isOnline);
    final anyOnlineFailed =
        artistsFailed || videosFailed || playlistsFailed || albumsFailed;

    // Cache eligibility:
    // - Cancelled operations: never cache (checked above + SharedInFlightCoordinator).
    // - Empty results (0 music entities): do not cache.
    // - Transient failure with no online entities: do not cache degraded fallback.
    // - Local-only fallback with no provider failure: short-lived TTL.
    // - Partial online results (some provider failed): partial TTL.
    // - Full online / mixed online+local results: normal TTL.
    Duration? cacheTtl;
    _SuggestionCacheTier? tier;
    if (entitySuggestions.isNotEmpty) {
      if (hasOnlineEntities) {
        tier = anyOnlineFailed
            ? _SuggestionCacheTier.partialOnline
            : _SuggestionCacheTier.fullOnline;
        cacheTtl =
            anyOnlineFailed ? _livePartialOnlineCacheTtl : _liveOnlineCacheTtl;
      } else if (hasLocalEntities && !anyOnlineFailed) {
        tier = _SuggestionCacheTier.localOnly;
        cacheTtl = _liveLocalFallbackCacheTtl;
      }
    }

    if (cacheTtl != null && tier != null) {
      final now = _now();
      final existing = _liveSuggestionsCache[cacheKey];
      final existingValid = existing != null && !existing.isExpired(now);
      final canWrite = !existingValid ||
          (tier.index >= existing.tier.index &&
              requestGeneration >= existing.generation);

      if (canWrite) {
        if (!_liveSuggestionsCache.containsKey(cacheKey) &&
            _liveSuggestionsCache.length >= _maxLiveCache) {
          _liveSuggestionsCache.remove(_liveSuggestionsCache.keys.first);
        }
        _liveSuggestionsCache[cacheKey] = _CachedLiveSuggestions(
          suggestions: List<MusicSuggestion>.unmodifiable(capped),
          timestamp: now,
          ttl: cacheTtl,
          tier: tier,
          generation: requestGeneration,
        );
      }
    }

    return capped;
  }

  /// Fetches auto-complete suggestions from history and online provider.
  Future<List<String>> getSuggestions(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final lower = trimmed.toLowerCase();
    final history = getRecentSearches()
        .where((s) => s.toLowerCase().contains(lower))
        .toList();
    if (history.length >= 5) return history.take(5).toList();

    try {
      final online = await youtubeRepository.getSuggestions(trimmed);
      final combined = <String>{...history, ...online}.toList();
      return combined.take(6).toList();
    } catch (_) {
      return history;
    }
  }

  void dispose() {
    _searchCache.clear();
    _artistSearchCache.clear();
    _albumSearchCache.clear();
    _playlistSearchCache.clear();
    _youtubeInFlight.dispose();
    _artistInFlight.dispose();
    _albumInFlight.dispose();
    _playlistInFlight.dispose();
    _liveSuggestionsInFlight.dispose();
    _inFlightPartialCallbacks.clear();
    _inFlightPartialResults.clear();
    _liveSuggestionsCache.clear();
    playbackSourceResolver.clearCache();
    youtubeRepository.clearCache();
    musicBrainzService.clearCache();
  }
}
