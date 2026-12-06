# MIEE — Search Regression Investigation: Files Inspected & Proposed Target Files

## Status
**Investigation Only — Zero Source Files Modified.**
All findings are documented from read-only code inspection and live benchmark execution (`task-878`).

## Files Inspected
1. `lib/features/search/providers/search_providers.dart` — `SearchNotifier.updateQuery`, `searchNow`, `_runSearch`, debounce/cancellation, state clearing.
2. `lib/features/search/presentation/search_page.dart` — `_handleSearchQueryChange`, `_searchController` listener, `AppSearchBar` wiring.
3. `lib/shared/widgets/app_search_bar.dart` — `TextField` input handling and clear action.
4. `lib/features/search/data/search_repository.dart` — `searchYouTube`, `_executeYouTubeSearch`, `searchAlbums`, `getLiveMusicSuggestions`, cache keys.
5. `lib/features/search/domain/query_relevance_evaluator.dart` — `collectionStopWords`, `isCollectionQuery`, `extractCoreEntity`, `isCandidateRelevant`.
6. `lib/features/search/domain/search_state.dart` — `SearchState.hasQuery`, `isEmpty`.
7. `lib/features/search/data/local_search_service.dart` — `LocalSearchService` query normalization.
8. `lib/features/youtube/data/youtube_repository.dart` — `YouTubeRepository.search`, `_searchWithExplode`, circuit breakers, `_activeSearchLists`.
9. `lib/features/youtube/data/youtube_data_source.dart` — `YouTubeDataSource` API key check.
10. `lib/features/youtube/data/web_music_discovery_source.dart` — `WebMusicDiscoverySource` iTunes fallback.

## Minimal Implementation Plan (Awaiting Explicit Approval)
1. **`lib/features/search/providers/search_providers.dart`:**
   - Normalize whitespace (`trim().replaceAll(RegExp(r'\s+'), ' ')`) and short-circuit `updateQuery` when the normalized query equals the previous normalized query so trailing spaces never wipe `youtubeResults`/`liveSuggestions` or re-trigger debounce.
2. **`lib/features/search/presentation/search_page.dart`:**
   - Guard `_handleSearchQueryChange` with `if (_searchController.text == _searchQuery) return;` so cursor/selection/IME events don't re-fire `updateQuery`.
3. **`lib/features/search/domain/query_relevance_evaluator.dart`:**
   - Add movie/soundtrack intent tokens (`'movie'`, `'film'`, `'soundtrack'`, `'bgm'`, `'motion'`, `'picture'`, `'cinema'`) to `collectionStopWords` and `isCollectionQuery`.
4. **`lib/features/search/data/search_repository.dart`:**
   - Collapse repeated internal whitespace in cache keys and normalized queries.
   - Bridge `albumsFuture` -> `getAlbumTracks()` for movie/album queries even when `targetedArtist == null` when an album title strongly matches `extractCoreEntity(clean)`.
   - Respect `cancelToken` before launching/awaiting downstream provider calls to prevent iTunes 403/429 rate-limiting during rapid typing.
5. **`lib/features/youtube/data/youtube_repository.dart`:**
   - Normalize `_activeSearchLists` key with `.toLowerCase()` + collapsed whitespace to match `_searchCache`.
6. **Regression Tests:**
   - Add `test/search_query_normalization_test.dart` and `test/movie_album_search_test.dart`.

## Investigation Deliverables Created
- `MIEE_SEARCH_REGRESSION_ROOT_CAUSE.md`
- `MIEE_MOVIE_ALBUM_SEARCH_ANALYSIS.md`
- `MIEE_SEARCH_QUERY_NORMALIZATION_ANALYSIS.md`
- `MIEE_SEARCH_REGRESSION_BENCHMARK.csv`
- `MIEE_SEARCH_REGRESSION_TEST_PLAN.md`
- `MIEE_SEARCH_CHANGED_FILES.md`
