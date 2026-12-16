import '../../../shared/models/music_item.dart';

/// Supported Browse/Discover categories on the Search screen.
enum DiscoverCategory {
  charts(
    id: 'charts',
    title: 'Personalized Trending',
    subtitle: 'Popular discoveries tailored to your taste',
    cacheTtl: Duration(minutes: 15),
    subcategories: [],
  ),
  newReleases(
    id: 'newReleases',
    title: 'New Releases',
    subtitle: 'Recent tracks from your languages & artists',
    cacheTtl: Duration(minutes: 15),
    subcategories: [],
  ),
  acoustic(
    id: 'acoustic',
    title: 'Acoustic & Unplugged',
    subtitle: 'Stripped-back & unplugged recordings',
    cacheTtl: Duration(minutes: 30),
    subcategories: ['Acoustic', 'Unplugged'],
  ),
  moods(
    id: 'moods',
    title: 'Chill & Moods',
    subtitle: 'Vibes matched to your listening preferences',
    cacheTtl: Duration(minutes: 30),
    subcategories: ['Chill', 'Lo-fi', 'Romantic', 'Focus', 'Workout'],
  );

  final String id;
  final String title;
  final String subtitle;
  final Duration cacheTtl;
  final List<String> subcategories;

  const DiscoverCategory({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.cacheTtl,
    required this.subcategories,
  });

  static DiscoverCategory fromId(String id) {
    return DiscoverCategory.values.firstWhere(
      (c) => c.id == id,
      orElse: () => DiscoverCategory.charts,
    );
  }
}

/// Request payload for [RecommendationService.getDiscoverFeed].
class DiscoverFeedRequest {
  final DiscoverCategory category;
  final String? subcategory;
  final int page;
  final List<String> preferredLanguages;
  final List<String> favouriteArtistNames;
  final Set<String> excludeTrackIds;
  final bool forceRefresh;

  const DiscoverFeedRequest({
    required this.category,
    this.subcategory,
    this.page = 1,
    this.preferredLanguages = const [],
    this.favouriteArtistNames = const [],
    this.excludeTrackIds = const {},
    this.forceRefresh = false,
  });

  String buildCacheKey() {
    // Preserve language priority order (do not sort) so primary-language changes
    // invalidate stale Discover caches immediately.
    final seenLangs = <String>{};
    final langs = <String>[];
    for (final raw in preferredLanguages) {
      final clean = raw.trim().toLowerCase();
      if (clean.isNotEmpty && seenLangs.add(clean)) {
        langs.add(clean);
      }
    }
    final artists = favouriteArtistNames
        .map((a) => a.trim().toLowerCase())
        .where((a) => a.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final sub = (subcategory ?? '').trim().toLowerCase();
    return 'discover:${category.id}:$sub:${langs.join(",")}:${artists.join("|").hashCode}:p$page';
  }
}

/// Paginated response for a Browse/Discover category feed.
class DiscoverFeedPageResult {
  final List<MusicItem> tracks;
  final int page;
  final bool hasMore;
  final bool fromCache;

  const DiscoverFeedPageResult({
    required this.tracks,
    required this.page,
    required this.hasMore,
    this.fromCache = false,
  });
}
