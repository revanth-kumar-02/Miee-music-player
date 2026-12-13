import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/models/music_item.dart';
import '../../profile/providers/profile_providers.dart';
import '../data/recommendation_service.dart';
import '../domain/discover_category.dart';
import '../domain/music_language_service.dart';
import 'recommendation_providers.dart';

class DiscoverFeedState {
  final DiscoverCategory category;
  final String? selectedSubcategory;
  final List<MusicItem> tracks;
  final bool isLoading;
  final bool isLoadingMore;
  final bool hasMore;
  final int page;
  final String? error;
  final bool fromCache;

  const DiscoverFeedState({
    required this.category,
    this.selectedSubcategory,
    this.tracks = const [],
    this.isLoading = true,
    this.isLoadingMore = false,
    this.hasMore = true,
    this.page = 1,
    this.error,
    this.fromCache = false,
  });

  DiscoverFeedState copyWith({
    String? selectedSubcategory,
    bool clearSubcategory = false,
    List<MusicItem>? tracks,
    bool? isLoading,
    bool? isLoadingMore,
    bool? hasMore,
    int? page,
    String? error,
    bool clearError = false,
    bool? fromCache,
  }) {
    return DiscoverFeedState(
      category: category,
      selectedSubcategory: clearSubcategory
          ? null
          : (selectedSubcategory ?? this.selectedSubcategory),
      tracks: tracks ?? this.tracks,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasMore: hasMore ?? this.hasMore,
      page: page ?? this.page,
      error: clearError ? null : (error ?? this.error),
      fromCache: fromCache ?? this.fromCache,
    );
  }
}

class DiscoverFeedNotifier extends StateNotifier<DiscoverFeedState> {
  final RecommendationService _service;
  final List<String> _preferredLanguages;
  final List<String> _favouriteArtists;
  int _requestToken = 0;

  DiscoverFeedNotifier({
    required RecommendationService service,
    required DiscoverCategory category,
    required List<String> preferredLanguages,
    required List<String> favouriteArtists,
  })  : _service = service,
        _preferredLanguages = preferredLanguages,
        _favouriteArtists = favouriteArtists,
        super(
          DiscoverFeedState(
            category: category,
            selectedSubcategory: category.subcategories.isNotEmpty
                ? category.subcategories.first
                : null,
          ),
        ) {
    loadInitial();
  }

  Future<void> loadInitial({bool forceRefresh = false}) async {
    final token = ++_requestToken;
    state = state.copyWith(
      isLoading: true,
      isLoadingMore: false,
      clearError: true,
    );

    if (forceRefresh) {
      _service.invalidateDiscoverCache();
    }

    try {
      final result = await _service.getDiscoverFeed(
        DiscoverFeedRequest(
          category: state.category,
          subcategory: state.selectedSubcategory,
          page: 1,
          preferredLanguages: _preferredLanguages,
          favouriteArtistNames: _favouriteArtists,
          forceRefresh: forceRefresh,
        ),
      );
      if (!mounted || token != _requestToken) return;
      state = state.copyWith(
        tracks: result.tracks,
        page: result.page,
        hasMore: result.hasMore,
        isLoading: false,
        fromCache: result.fromCache,
        clearError: true,
      );
    } catch (e) {
      if (!mounted || token != _requestToken) return;
      state = state.copyWith(
        isLoading: false,
        error: 'Could not load ${state.category.title}. Tap retry.',
      );
    }
  }

  Future<void> loadMore() async {
    if (state.isLoading || state.isLoadingMore || !state.hasMore) return;
    final token = _requestToken;
    state = state.copyWith(isLoadingMore: true, clearError: true);

    try {
      final nextPage = state.page + 1;
      final excludeIds =
          state.tracks.map((t) => t.id.replaceFirst('youtube_', '')).toSet();
      final result = await _service.getDiscoverFeed(
        DiscoverFeedRequest(
          category: state.category,
          subcategory: state.selectedSubcategory,
          page: nextPage,
          preferredLanguages: _preferredLanguages,
          favouriteArtistNames: _favouriteArtists,
          excludeTrackIds: excludeIds,
        ),
      );
      if (!mounted || token != _requestToken) return;

      final existingIds = state.tracks.map((t) => t.id).toSet();
      final appended =
          result.tracks.where((t) => !existingIds.contains(t.id)).toList();
      state = state.copyWith(
        tracks: [...state.tracks, ...appended],
        page: result.page,
        hasMore: result.hasMore && appended.isNotEmpty,
        isLoadingMore: false,
      );
    } catch (_) {
      if (!mounted || token != _requestToken) return;
      state = state.copyWith(
        isLoadingMore: false,
        error: 'Could not load more tracks.',
      );
    }
  }

  Future<void> selectSubcategory(String subcategory) async {
    if (state.selectedSubcategory == subcategory) return;
    state = state.copyWith(selectedSubcategory: subcategory, tracks: const []);
    await loadInitial();
  }

  Future<void> retry() => loadInitial(forceRefresh: true);
}

final discoverFeedProvider = StateNotifierProvider.autoDispose
    .family<DiscoverFeedNotifier, DiscoverFeedState, DiscoverCategory>(
  (ref, category) {
    final service = ref.watch(recommendationServiceProvider);
    final profile = ref.watch(currentUserProfileProvider);
    final langs = MusicLanguageService.getPreferredLanguages(
      history: const [],
      profile: profile,
    );
    final artists =
        (profile?.selectedArtists ?? const []).map((a) => a.name).toList();

    return DiscoverFeedNotifier(
      service: service,
      category: category,
      preferredLanguages: langs,
      favouriteArtists: artists,
    );
  },
);
