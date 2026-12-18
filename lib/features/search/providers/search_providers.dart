import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../media/providers/media_providers.dart';
import '../data/search_repository.dart';
import '../domain/artist_classifier.dart';
import '../domain/search_state.dart';
import '../domain/search_diagnostics.dart';
import '../../onboarding/data/artist_discovery_repository.dart';
import '../../onboarding/domain/artist_model.dart';
import '../../profile/providers/profile_providers.dart';
import '../../youtube/domain/youtube_model.dart';

/// Singleton [SearchRepository] provider.
final searchRepositoryProvider = Provider<SearchRepository>((ref) {
  final repo = SearchRepository();
  ref.onDispose(() => repo.dispose());
  return repo;
});

/// Manages the debounced local and unified online search logic.
class SearchNotifier extends StateNotifier<SearchState> {
  final SearchRepository _repo;
  final Ref _ref;
  Timer? _debounceTimer;
  Timer? _suggestionDebounceTimer;
  CancelToken? _activeSearchCancelToken;
  CancelToken? _activeSuggestionCancelToken;
  int _searchRequestId = 0;
  String _lastNormalizedQuery = '';

  static String normalizeQuery(String input) =>
      input.trim().replaceAll(RegExp(r'\s+'), ' ');

  SearchNotifier(this._repo, this._ref) : super(const SearchState()) {
    _loadRecentSearches();
  }

  void _loadRecentSearches() {
    state = state.copyWith(recentSearches: _repo.getRecentSearches());
  }

  /// Sets the active category filter ('All', 'Songs', 'Artists', 'Albums').
  void setFilter(String filter) {
    state = state.copyWith(activeFilter: filter);
  }

  /// Updates search text query, running debounced suggestions (120ms) and searches (250ms).
  void updateQuery(String query) {
    final normalized = normalizeQuery(query);
    if (normalized.isEmpty) {
      _debounceTimer?.cancel();
      _suggestionDebounceTimer?.cancel();
      _activeSearchCancelToken?.cancel('Superseded by empty query');
      _activeSearchCancelToken = null;
      _activeSuggestionCancelToken?.cancel('Superseded by empty query');
      _activeSuggestionCancelToken = null;
      _lastNormalizedQuery = '';
      _searchRequestId++;
      state = state.copyWith(
        query: '',
        normalizedQuery: '',
        suggestions: const [],
        liveSuggestions: const [],
        localSongs: const [],
        localAlbums: const [],
        localArtists: const [],
        localPlaylists: const [],
        youtubeResults: const [],
        onlineArtists: const [],
        onlineAlbums: const [],
        onlinePlaylists: const [],
        isLocalLoading: false,
        isYouTubeLoading: false,
        isArtistsLoading: false,
        isPlaylistsLoading: false,
        isSuggestionsLoading: false,
        errorMessage: null,
      );
      return;
    }

    // Trailing/leading/repeated whitespace that leaves the normalized query unchanged
    // must NOT wipe active results, cancel in-flight requests, or re-trigger debounce.
    if (normalized == _lastNormalizedQuery &&
        (state.youtubeResults.isNotEmpty ||
            state.isYouTubeLoading ||
            state.liveSuggestions.isNotEmpty)) {
      if (state.query != query) {
        state = state.copyWith(query: query);
      }
      return;
    }

    _debounceTimer?.cancel();
    _suggestionDebounceTimer?.cancel();
    _activeSearchCancelToken?.cancel('Superseded by new query');
    _activeSearchCancelToken = null;
    _activeSuggestionCancelToken?.cancel('Superseded by new query');
    _activeSuggestionCancelToken = null;
    _lastNormalizedQuery = normalized;

    final currentReqId = ++_searchRequestId;
    SearchDiagnostics().recordInput(query: query, reqId: currentReqId);

    // Fast local scan for instant feedback while typing
    final library = _ref.read(mediaLibraryServiceProvider);
    final instantLocalSongs =
        _repo.localSearch.searchSongs(library.songs, normalized);
    final instantLocalArtists =
        _repo.localSearch.searchArtists(library.artists, normalized);
    final instantLocalAlbums =
        _repo.localSearch.searchAlbums(library.albums, normalized);
    final instantLocalPlaylists =
        _repo.localSearch.searchPlaylists(library.playlists, normalized);

    final initialSuggestions = <MusicSuggestion>[];
    for (final a in instantLocalArtists.take(2)) {
      initialSuggestions.add(MusicSuggestion(
        id: a.id,
        title: a.name,
        imageUrl: a.artworkPath,
        type: SuggestionType.artist,
        isOnline: false,
        source: 'Local',
        entity: a,
      ));
    }
    for (final s in instantLocalSongs.take(3)) {
      initialSuggestions.add(MusicSuggestion(
        id: s.id,
        title: s.title,
        subtitle: s.artist,
        imageUrl: s.artworkPath,
        type: SuggestionType.song,
        isOnline: false,
        source: 'Local',
        entity: s,
      ));
    }
    for (final alb in instantLocalAlbums.take(1)) {
      initialSuggestions.add(MusicSuggestion(
        id: alb.id,
        title: alb.title,
        subtitle: alb.artist,
        imageUrl: alb.artworkPath,
        type: SuggestionType.album,
        isOnline: false,
        source: 'Local',
        entity: alb,
      ));
    }
    initialSuggestions.add(MusicSuggestion(
      id: 'search_query_$normalized',
      title: 'Search for "$normalized"',
      type: SuggestionType.searchQuery,
      entity: normalized,
    ));

    state = state.copyWith(
      query: query,
      normalizedQuery: normalized,
      localSongs: instantLocalSongs,
      localAlbums: instantLocalAlbums,
      localArtists: instantLocalArtists,
      localPlaylists: instantLocalPlaylists,
      liveSuggestions: initialSuggestions,
      youtubeResults: const [],
      onlineArtists: const [],
      onlineAlbums: const [],
      onlinePlaylists: const [],
      isLocalLoading: false,
      isYouTubeLoading: true,
      isArtistsLoading: true,
      isPlaylistsLoading: true,
      isSuggestionsLoading: true,
      errorMessage: null,
    );

    // Live music-first suggestions (debounced 120ms)
    _suggestionDebounceTimer =
        Timer(const Duration(milliseconds: 120), () async {
      if (currentReqId != _searchRequestId) return;
      final suggestionCancelToken = CancelToken();
      _activeSuggestionCancelToken = suggestionCancelToken;
      try {
        final liveMusic = await _repo.getLiveMusicSuggestions(
          query: normalized,
          localSongs: instantLocalSongs,
          localArtists: instantLocalArtists,
          localAlbums: instantLocalAlbums,
          localPlaylists: instantLocalPlaylists,
          cancelToken: suggestionCancelToken,
        );
        if (currentReqId == _searchRequestId &&
            !suggestionCancelToken.isCancelled) {
          state = state.copyWith(
            liveSuggestions: liveMusic,
            isSuggestionsLoading: false,
          );
        }
      } catch (_) {
        if (currentReqId == _searchRequestId) {
          state = state.copyWith(isSuggestionsLoading: false);
        }
      }
    });

    // Main search debounce (250ms for snappy response)
    _debounceTimer = Timer(const Duration(milliseconds: 250), () {
      if (currentReqId != _searchRequestId) return;
      SearchDiagnostics().recordDebounceComplete(currentReqId);
      _runSearch(normalized, currentReqId);
    });
  }

  /// Forces an immediate search, bypassing debounce.
  void searchNow(String query) {
    _debounceTimer?.cancel();
    _suggestionDebounceTimer?.cancel();
    _activeSearchCancelToken?.cancel('Superseded by immediate search');
    _activeSearchCancelToken = null;
    _activeSuggestionCancelToken?.cancel('Superseded by immediate search');
    _activeSuggestionCancelToken = null;

    final originalQuery = query.trim();
    final normalized = normalizeQuery(query);
    if (normalized.isEmpty) {
      _lastNormalizedQuery = '';
      _searchRequestId++;
      state = const SearchState();
      return;
    }

    _lastNormalizedQuery = normalized;
    final currentReqId = ++_searchRequestId;
    SearchDiagnostics().recordInput(query: originalQuery, reqId: currentReqId);
    SearchDiagnostics().recordDebounceComplete(currentReqId);

    state = state.copyWith(
      query: originalQuery,
      normalizedQuery: normalized,
      liveSuggestions: const [],
      localSongs: const [],
      localAlbums: const [],
      localArtists: const [],
      localPlaylists: const [],
      youtubeResults: const [],
      onlineArtists: const [],
      onlineAlbums: const [],
      onlinePlaylists: const [],
      isLocalLoading: true,
      isYouTubeLoading: true,
      isArtistsLoading: true,
      isPlaylistsLoading: true,
      isSuggestionsLoading: false,
      errorMessage: null,
    );

    _runSearch(normalized, currentReqId);
    addHistory(originalQuery);
  }

  Future<void> _runSearch(String query, int reqId) async {
    final cancelToken = CancelToken();
    _activeSearchCancelToken = cancelToken;

    // 1. Run Local Database Search (In-memory, instant <10ms)
    SearchDiagnostics().recordLocalQueryStart(reqId);
    final library = _ref.read(mediaLibraryServiceProvider);
    final songs = _repo.localSearch.searchSongs(library.songs, query);
    final albums = _repo.localSearch.searchAlbums(library.albums, query);
    final artists = _repo.localSearch.searchArtists(library.artists, query);
    final playlists =
        _repo.localSearch.searchPlaylists(library.playlists, query);

    if (reqId == _searchRequestId && !cancelToken.isCancelled) {
      SearchDiagnostics().recordLocalQueryEnd(reqId, resultCount: songs.length);
      state = state.copyWith(
        localSongs: songs,
        localAlbums: albums,
        localArtists: artists,
        localPlaylists: playlists,
        isLocalLoading: false,
      );
    }

    // 2. Concurrently run independent online tasks without blocking YouTube song results
    final progressiveEnrichmentIds = <String>{};
    final ytTask = () async {
      SearchDiagnostics().recordYouTubeRequestStart(reqId);
      final fromCache = _repo.isCached(query);
      try {
        final youtube = await _repo.searchYouTube(
          query,
          cancelToken: cancelToken,
          preferredLanguages:
              _ref.read(currentUserProfileProvider)?.preferredLanguages ??
                  const [],
          onPartialResults: (partial) {
            if (reqId == _searchRequestId &&
                !cancelToken.isCancelled &&
                partial.isNotEmpty) {
              final newlyReady = partial
                  .where((video) =>
                      !video.id.startsWith('itunes_') &&
                      !video.id.startsWith('mb_') &&
                      progressiveEnrichmentIds.add(video.id))
                  .toList();
              SearchDiagnostics().recordFirstResultRendered(reqId);
              state = state.copyWith(
                youtubeResults: partial,
                isYouTubeLoading: false,
                errorMessage: null,
              );
              if (newlyReady.isNotEmpty) {
                _enrichYouTubeMetadataProgressively(
                  query,
                  newlyReady,
                  reqId,
                  cancelToken,
                );
              }
            }
          },
        );
        if (reqId == _searchRequestId && !cancelToken.isCancelled) {
          SearchDiagnostics().recordYouTubeRequestEnd(
            reqId,
            resultCount: youtube.length,
            fromCache: fromCache,
            success: true,
          );
          SearchDiagnostics().recordFirstResultRendered(reqId);
          SearchDiagnostics().recordResultsDelivered(
            reqId,
            totalResults: youtube.length,
          );
          final stableResults = youtube.isEmpty
              ? state.youtubeResults
              : SearchRepository.mergeFinalResults(
                  state.youtubeResults,
                  youtube,
                );
          state = state.copyWith(
            youtubeResults: stableResults,
            isYouTubeLoading: false,
            errorMessage: null,
          );
          unawaited(_enrichArtistsFromSongs(
            query,
            stableResults,
            reqId,
            cancelToken,
          ));
          final notScheduled = stableResults
              .where((video) =>
                  !video.id.startsWith('itunes_') &&
                  !video.id.startsWith('mb_') &&
                  progressiveEnrichmentIds.add(video.id))
              .toList();
          if (notScheduled.isNotEmpty) {
            _enrichYouTubeMetadataProgressively(
              query,
              notScheduled,
              reqId,
              cancelToken,
            );
          }
        }
      } catch (e) {
        if (reqId == _searchRequestId && !cancelToken.isCancelled) {
          SearchDiagnostics().recordYouTubeRequestEnd(
            reqId,
            resultCount: 0,
            fromCache: false,
            success: false,
          );
          final errStr = e.toString().toLowerCase();
          final message = (errStr.contains('socketexception') ||
                  errStr.contains('failed host lookup') ||
                  errStr.contains('network') ||
                  errStr.contains('connection refused') ||
                  errStr.contains('connection timed out') ||
                  errStr.contains('clientexception'))
              ? 'No internet connection. Please check your network and try again.'
              : e.toString().replaceFirst('Exception: ', '');
          state = state.copyWith(
            isYouTubeLoading: false,
            errorMessage: message,
          );
        }
      }
    }();

    final artistsTask = () async {
      try {
        final onlineArtists =
            await _repo.searchArtists(query, cancelToken: cancelToken);
        if (reqId == _searchRequestId && !cancelToken.isCancelled) {
          state = state.copyWith(
            onlineArtists: onlineArtists,
            isArtistsLoading: false,
          );
        }

        final onlineAlbums = await _repo.searchAlbums(
          query,
          matchedArtists: onlineArtists,
          cancelToken: cancelToken,
        );
        if (reqId == _searchRequestId && !cancelToken.isCancelled) {
          state = state.copyWith(
            onlineAlbums: onlineAlbums,
          );
        }
      } catch (_) {
        if (reqId == _searchRequestId && !cancelToken.isCancelled) {
          state = state.copyWith(isArtistsLoading: false);
        }
      }
    }();

    final playlistsTask = () async {
      try {
        final playlists =
            await _repo.searchPlaylists(query, cancelToken: cancelToken);
        if (reqId == _searchRequestId && !cancelToken.isCancelled) {
          state = state.copyWith(
            onlinePlaylists: playlists,
            isPlaylistsLoading: false,
          );
        }
      } catch (_) {
        if (reqId == _searchRequestId && !cancelToken.isCancelled) {
          state = state.copyWith(isPlaylistsLoading: false);
        }
      }
    }();

    await Future.wait([ytTask, artistsTask, playlistsTask]);
  }

  /// Progressively enriches displayed YouTube results with iTunes artwork & album
  /// in the background without blocking the user interface.
  void _enrichYouTubeMetadataProgressively(
    String query,
    List<YouTubeVideo> rawResults,
    int reqId,
    CancelToken cancelToken,
  ) async {
    if (reqId != _searchRequestId ||
        cancelToken.isCancelled ||
        rawResults.isEmpty) {
      return;
    }
    final stopwatch = Stopwatch()..start();
    try {
      final enriched = await _repo.enrichYouTubeResults(
        rawResults,
        cancelToken: cancelToken,
      );
      stopwatch.stop();
      if (reqId == _searchRequestId && !cancelToken.isCancelled) {
        final merged = SearchRepository.mergeEnrichedResults(
          state.youtubeResults,
          enriched,
        );
        if (identical(merged, state.youtubeResults)) return;
        final enrichedCount = enriched
            .where((v) => v.albumName != null && v.albumName!.isNotEmpty)
            .length;
        SearchDiagnostics().recordEnrichmentEnd(
          reqId,
          durationMs: stopwatch.elapsedMilliseconds,
          enrichedCount: enrichedCount,
        );
        _repo.updateCachedResults(query, merged);
        state = state.copyWith(youtubeResults: merged);
      }
    } catch (_) {}
  }

  /// Automatically resolves and displays verified artists from top song results
  /// when a user searches for a song title (e.g. "Brooklyn Baby" -> Lana Del Rey).
  Future<void> _enrichArtistsFromSongs(
      String query, List<YouTubeVideo> youtube, int reqId,
      [CancelToken? cancelToken]) async {
    if (reqId != _searchRequestId ||
        (cancelToken?.isCancelled ?? false) ||
        youtube.isEmpty) {
      return;
    }

    final existingArtists = List<ArtistModel>.from(state.onlineArtists);

    // Extract verified artist names from top song results (never raw random uploaders)
    final candidateNames = <String>[];
    for (final video in youtube.take(5)) {
      final hasVerifiedArtist = video.canonicalArtist != null &&
          video.canonicalArtist!.trim().isNotEmpty;
      final channelIsTopicOrCurated = video.channelTitle
              .toLowerCase()
              .endsWith('- topic') ||
          DeezerArtistRepository.findCuratedByName(video.channelTitle) != null;
      if (!hasVerifiedArtist && !channelIsTopicOrCurated) continue;
      final artistName = (video.canonicalArtist ??
              video.channelTitle.replaceAll(
                  RegExp(r'\s*-\s*topic$', caseSensitive: false), ''))
          .trim();
      if (artistName.isEmpty) continue;

      // Retain full artist name as top candidate (preserves bands like "She & Him", "Simon & Garfunkel")
      if (!candidateNames.contains(artistName)) {
        candidateNames.add(artistName);
      }

      final parts = artistName.split(
        RegExp(r'\s*(&|,|\bft\.?\b|\bfeat\.?\b)\s*', caseSensitive: false),
      );
      for (final part in parts) {
        final p = part.trim();
        if (p.isNotEmpty && !candidateNames.contains(p)) {
          candidateNames.add(p);
        }
      }
    }

    final resolvedArtists = <ArtistModel>[];
    for (final name in candidateNames) {
      final curated = DeezerArtistRepository.findCuratedByName(name);
      if (curated != null && !resolvedArtists.any((a) => a.id == curated.id)) {
        resolvedArtists.add(curated);
      } else {
        // Also check if existing online artists already have this artist
        final match = existingArtists.cast<ArtistModel?>().firstWhere(
              (a) => a != null && a.name.toLowerCase() == name.toLowerCase(),
              orElse: () => null,
            );
        if (match != null && !resolvedArtists.any((a) => a.id == match.id)) {
          resolvedArtists.add(match);
        }
      }
    }

    // If candidate artist is not yet in resolvedArtists, query online artist repo
    for (final name in candidateNames.take(2)) {
      if (!resolvedArtists
          .any((a) => a.name.toLowerCase() == name.toLowerCase())) {
        try {
          final online = await _repo.artistRepository.searchArtists(name);
          if (online.isNotEmpty) {
            final top = online.first;
            if (ArtistClassifier.isLegitimateMusicArtist(
                  top.name,
                  fanCount: top.fanCount,
                  query: query,
                ) &&
                (top.fanCount > 100 ||
                    DeezerArtistRepository.findCuratedByName(top.name) !=
                        null)) {
              if (!resolvedArtists.any((a) => a.id == top.id)) {
                resolvedArtists.add(top);
              }
            }
          }
        } catch (_) {}
      }
    }

    if (mounted &&
        resolvedArtists.isNotEmpty &&
        reqId == _searchRequestId &&
        !(cancelToken?.isCancelled ?? false)) {
      final merged = SearchRepository.mergeAndDeduplicateArtists(
        curatedAndDeezer: [...resolvedArtists, ...existingArtists],
        youtubeArtists: const [],
        query: query,
      );
      state = state.copyWith(onlineArtists: merged);
    }
  }

  @visibleForTesting
  Future<void> enrichArtistsFromSongsForTesting(
      String query, List<YouTubeVideo> youtube) async {
    await _enrichArtistsFromSongs(query, youtube, _searchRequestId);
  }

  /// Stores query in recent searches.
  Future<void> addHistory(String query) async {
    await _repo.addRecentSearch(query);
    _loadRecentSearches();
  }

  /// Removes single search history entry.
  Future<void> removeHistory(String query) async {
    await _repo.removeRecentSearch(query);
    _loadRecentSearches();
  }

  /// Wipes entire search history box.
  Future<void> clearHistory() async {
    await _repo.clearRecentSearches();
    _loadRecentSearches();
  }

  @override
  void dispose() {
    // Fence late provider completions before cancelling their network tokens.
    _searchRequestId++;
    _debounceTimer?.cancel();
    _suggestionDebounceTimer?.cancel();
    _activeSearchCancelToken?.cancel('Disposed');
    _activeSuggestionCancelToken?.cancel('Disposed');
    super.dispose();
  }
}

/// Riverpod state provider for unified search handling.
final searchNotifierProvider =
    StateNotifierProvider<SearchNotifier, SearchState>((ref) {
  final repo = ref.watch(searchRepositoryProvider);
  return SearchNotifier(repo, ref);
});
