# MIEE Search Latency & Artist Collision — Changed Files

| File | Purpose |
| --- | --- |
| [artist_model.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/onboarding/domain/artist_model.dart) | Added `provider`, `entityType`, `country`, `verified`, `alternateProviderIds`, and `resolvedProvider`. |
| [musicbrainz_service.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/metadata/data/musicbrainz_service.dart) | Fielded `artist:` Lucene query, filtered low-score/`Character` hits, removed fabricated `score * 100` fanCount. |
| [itunes_metadata_service.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/metadata/data/itunes_metadata_service.dart) | Added `_inFlightSongSearches` deduplication and removed fabricated `5000` artist fanCount. |
| [youtube_repository.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/youtube/data/youtube_repository.dart) | Added 6s timeout on `_yt.search.search` in `_runNativeExplodeSearch`. |
| [search_repository.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/search/data/search_repository.dart) | Added in-flight `onPartialResults` replay/forwarding, bounded provider timeouts, lazy MusicBrainz recording lookup, primary-artist credit splitting, identity-preserving artist merging, and homonym-safe live suggestion intent. |
| [top_result_selector.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/search/domain/top_result_selector.dart) | Extracted Top Result selection ensuring exact song matches are not displaced by unrelated artist-name homonyms. |
| [search_page.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/lib/features/search/presentation/search_page.dart) | Wired `TopResultSelector.select` into the search results view. |
| [search_regression_fix_test.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/test/search_regression_fix_test.dart) | Added `aeroplane` false-positive and artist-deduplication regression benchmarks. |
| [search_latency_25_songs_benchmark_test.dart](file:///c:/Users/revanth%20kumar/Pictures/news/Projects/Unfinished/Miee/test/search_latency_25_songs_benchmark_test.dart) | Added in-flight partial replay test and 25-song live search latency regression benchmark. |
