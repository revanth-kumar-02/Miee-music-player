# MIEE Search Latency Root Cause Analysis (`aathiram`)

## 1. Observed Symptom
- **Query**: `aathiram`
- **Expected Song**: `Aathiram` from *Scene (Original Motion Picture Soundtrack)*, performed by Sushin Shyam, The Indian Choral Ensemble & Vaasi (iTunes `trackId: 6831049104`).
- **Actual Behaviour**:
  - `Sushin Shyam` (`2K fans`) appeared under **Artists**.
  - No **Songs** section appeared in the search results for an extended period (reported multi-minute delay).
  - The mini-player already held another track from the same soundtrack (`Aeroplane (From "Scene")`).

## 2. Candidate Discovery & Rejection Audit
Live provider verification against Apple iTunes (`https://itunes.apple.com/search?term=aathiram&entity=song&media=music&limit=5`) confirmed that `Aathiram` is **discovered immediately** by iTunes:
- **Provider / ID**: `itunes` / `6831049104`
- **Track Name**: `Aathiram`
- **Artist Name**: `Sushin Shyam, The Indian Choral Ensemble & Vaasi`
- **Collection Name**: `Scene (Original Motion Picture Soundtrack)`
- **Normalized Query**: `aathiram`
- **Filtering Decision**: **Accepted** by `QueryRelevanceEvaluator.isCandidateRelevant`, `CanonicalMusicRanker.rankVideos`, and `SearchRepository._filterToRealSongs`.
- **Classification**: **Discovered, NOT rejected, but delayed & starved by downstream blocking + in-flight partial callback loss.**

## 3. Exact Bottlenecks Identified

### Bottleneck A — `SearchNotifier.searchNow` joining `_inFlightYouTubeSearches` dropped `onPartialResults`
1. Typing `aathiram` triggered `SearchNotifier.updateQuery` (250ms debounce) -> `SearchRepository.searchYouTube('aathiram', onPartialResults: ...)`.
2. Submitting the search (`searchNow('aathiram')`) incremented `_searchRequestId`, cleared `state.youtubeResults = const []`, and called `SearchRepository.searchYouTube('aathiram', onPartialResults: ...)`.
3. `SearchRepository.searchYouTube` hit `if (_inFlightYouTubeSearches.containsKey(cacheKey)) return await _inFlightYouTubeSearches[cacheKey]!;`, **discarding the new caller's `onPartialResults` callback**.
4. Meanwhile, `artistsTask` completed independently and rendered `Sushin Shyam (2K fans)`, while `ytTask` was forced to wait for the entire `_executeYouTubeSearch` `Future.wait([itunesFuture, artistsFuture, ytFuture])` before updating `state.youtubeResults`.

### Bottleneck B — Unbounded `YoutubeExplode` Search in `YouTubeRepository._runNativeExplodeSearch`
- `_yt.search.search(cleanQuery)` in `lib/features/youtube/data/youtube_repository.dart` had **no timeout**. When YouTube throttled or stalled on a socket, `_executeYouTubeSearch` blocked on `Future.wait([itunesFuture, artistsFuture, ytFuture])` until OS-level socket timeouts (minutes).

### Bottleneck C — Unbounded MusicBrainz Rate-Limiter Contention
- `SearchRepository._executeYouTubeSearch` eagerly invoked `musicBrainzService.searchRecordings(clean, limit: 15)` on every search, even when iTunes/YouTube had results. Because `MusicBrainzRateLimiter` enforces a global 1,050ms sequential queue across the app (shared with `ArtworkResolver`, `ArtistDiscovery`, and `searchArtists`), eager calls queued behind background work and HTTP 503 retries (observed in live benchmark runs).
- `SearchRepository._executeSearchArtists` invoked `musicBrainzService.searchArtistsAsArtistModels` with **no timeout**, and `SearchRepository._executeYouTubeSearch` waited on `artistsFuture` inside `Future.wait([itunesFuture, artistsFuture, ytFuture])`.

### Bottleneck D — Duplicate iTunes Song Requests & Unsplit Multi-Artist Lookups
- `ItunesMetadataService.searchSongs` lacked in-flight request deduplication (`_inFlightSongSearches`), causing `_executeYouTubeSearch` and `_executeSearchArtists` to issue duplicate HTTP requests.
- `_executeSearchArtists` passed the full multi-artist credit (`"Sushin Shyam, The Indian Choral Ensemble & Vaasi"`) to `DeezerArtistRepository.findCuratedByName` / `searchArtists` instead of splitting the primary artist (`"Sushin Shyam"`).
