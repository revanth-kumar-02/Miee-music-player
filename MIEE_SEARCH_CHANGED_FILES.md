# MIEE — Search Relevance & Regression Changed Files

## Modified Source Files
1. `lib/features/search/providers/search_providers.dart`
   - Added `SearchNotifier.normalizeQuery`, `_lastNormalizedQuery` guard to preserve results and prevent debounce/request wipe on trailing or repeated whitespace.
2. `lib/features/search/presentation/search_page.dart`
   - Guarded `_handleSearchQueryChange` against non-text `TextEditingController` notifications (`if (nextText == _searchQuery) return;`).
3. `lib/features/search/domain/query_relevance_evaluator.dart`
   - Added movie/soundtrack intent tokens (`movie`, `movies`, `film`, `films`, `soundtrack`, `bgm`, `motion`, `picture`, `cinema`) to `collectionStopWords` and `isCollectionQuery`.
   - Tightened raw `contains()` checks on `< 4`-char queries.
   - Added `RelevanceEvaluation`, `evaluateSongRelevance`, and category-aware `evaluateAlbumRelevance`.
4. `lib/features/search/domain/search_diagnostics.dart`
   - Added `RelevanceDecisionRecord` and `SearchDiagnostics.recordRelevanceDecision(...)` for per-candidate explainable filtering diagnostics.
5. `lib/features/search/data/search_repository.dart`
   - Normalized whitespace in all cache keys (`searchYouTube`, `searchArtists`, `searchAlbums`, `searchPlaylists`, `getLiveMusicSuggestions`, `removeRecentSearch`).
   - Passed `extractCoreEntity(clean)` to `itunesMetadataService.searchAlbums` and bridged `getAlbumTracks()` for movie/collection queries without `targetedArtist`.
   - Filtered `itunesAlbums` and Deezer albums through `QueryRelevanceEvaluator.evaluateAlbumRelevance(...)` and scoped Deezer discography expansion to `targetedArtist != null`.
6. `lib/features/search/data/local_search_service.dart`
   - Collapsed repeated internal whitespace in query normalization.
7. `lib/features/youtube/data/youtube_repository.dart`
   - Collapsed repeated internal whitespace and lowercased `_activeSearchLists` keys.
8. `lib/features/youtube/domain/music_result_classifier.dart`
   - Added food/recipe/cooking/shorts/folk-band/full-movie exclusions to `isValidMusicPlaylist`.
   - Required explicit music cues in title/author for single-token playlists in `filterAndRankMusicPlaylists` and recorded per-playlist accept/reject diagnostics.

## Added Tests
- `test/search_regression_fix_test.dart` (8/8 tests passing)

## Deliverables Created
- `MIEE_SEARCH_REGRESSION_ROOT_CAUSE.md`
- `MIEE_MOVIE_ALBUM_SEARCH_ANALYSIS.md`
- `MIEE_SEARCH_QUERY_NORMALIZATION_ANALYSIS.md`
- `MIEE_SEARCH_REGRESSION_BENCHMARK.csv`
- `MIEE_SEARCH_REGRESSION_TEST_PLAN.md`
- `MIEE_SEARCH_RELEVANCE_FILTER_ROOT_CAUSE.md`
- `MIEE_SEARCH_CATEGORY_FILTER_IMPLEMENTATION.md`
- `MIEE_SEARCH_FALSE_POSITIVE_REGRESSION_REPORT.md`
- `MIEE_SEARCH_RELEVANCE_BENCHMARK.csv`
- `MIEE_SEARCH_CHANGED_FILES.md`
