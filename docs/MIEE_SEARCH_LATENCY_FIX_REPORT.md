# MIEE Search Latency Fix Report

## Summary of Fixes

1. **In-Flight Partial Callback Forwarding & Replay (`lib/features/search/data/search_repository.dart`)**
   - Added `_inFlightPartialCallbacks` and `_inFlightPartialResults` keyed by normalized query in `SearchRepository.searchYouTube`.
   - When a second caller (e.g., `SearchNotifier.searchNow`) joins an already in-flight `searchYouTube` request, it immediately receives any already-emitted partial results and subscribes to subsequent partial emissions instead of waiting silently for all providers to complete.

2. **Bounded Provider Timeouts (`lib/features/youtube/data/youtube_repository.dart`, `lib/features/search/data/search_repository.dart`)**
   - Added a `6s` timeout to `_yt.search.search(cleanQuery)` in `YouTubeRepository._runNativeExplodeSearch` so stalled YouTube sockets fail fast and fall back to `WebMusicDiscoverySource`.
   - Added explicit timeouts in `SearchRepository._executeYouTubeSearch` (`5s` iTunes songs, `6s` YouTube, `1.5s` artists, `1.5s` albums) and `SearchRepository._executeSearchArtists` (`2.5s` Deezer, `1.5s` MusicBrainz, `2s` iTunes).

3. **Lazy MusicBrainz Recording Lookup (`lib/features/search/data/search_repository.dart`)**
   - Removed eager `musicBrainzService.searchRecordings` execution at the start of `_executeYouTubeSearch`.
   - MusicBrainz recording search is now invoked lazily only when both `itunesSongs` and `ytVideos` return empty, eliminating unnecessary `MusicBrainzRateLimiter` contention and HTTP 503 stalls.

4. **In-Flight iTunes Song Deduplication & Primary Artist Extraction (`lib/features/metadata/data/itunes_metadata_service.dart`, `lib/features/search/data/search_repository.dart`)**
   - Added `_inFlightSongSearches` in `ItunesMetadataService.searchSongs` to deduplicate concurrent identical song queries.
   - Updated `_executeSearchArtists` to extract the primary artist name from multi-artist credits (e.g., `"Sushin Shyam, The Indian Choral Ensemble & Vaasi"` -> `"Sushin Shyam"`) before curated/Deezer lookup.

5. **Artist/Entity Collision & Top Result Protection (`lib/features/search/domain/top_result_selector.dart`, `lib/features/search/presentation/search_page.dart`, `lib/features/onboarding/domain/artist_model.dart`)**
   - Extracted `TopResultSelector` so exact song matches (including parenthetical soundtrack suffixes like `(From "Scene")`) are never displaced by unrelated artist-name homonyms.
   - Preserved `provider`, `entityType`, `country`, `verified`, and `alternateProviderIds` on `ArtistModel` and removed fabricated `fanCount` values in `MusicBrainzService` (`score * 100`) and `ItunesMetadataService` (`5000`).
