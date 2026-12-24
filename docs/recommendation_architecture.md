# Miee Recommendation & Language-Aware Queue Architecture

## 1. Observable Principles from Spotify and YouTube Music

> Note: This document is based solely on observable product behaviour and publicly documented recommendation principles. It does not claim to know or reproduce proprietary internal algorithms or scoring formulas.

| Dimension | Spotify Radio / Autoplay | YouTube Music Radio / Autoplay | Miee Equivalent |
| --- | --- | --- | --- |
| Seed anchoring | Anchors on seed track audio/editorial/collaborative neighborhood | Anchors on seed recording, co-play graph, and channel/topic | Multi-strategy seed anchoring (`related_tracks`, `same_artist`, `same_album`, `related_artist`, `related_genre`, `language_discovery`) |
| Language affinity | Keeps autoplay predominantly in the seed/session language unless user history is strongly multilingual | Preserves regional/language context strongly for South Asian catalogs | Explicit `LanguageContext` with precedence: explicit user preference → verified seed language → reliable listening history → unknown |
| Unknown-language handling | Conservative; rarely fills the queue with untagged cross-language tracks | Uses co-listening signals to keep regional continuity | Unknown/ambiguous candidates receive lower confidence scores and are capped in queue composition (e.g. max 20% / 2 of 10) |
| Artist diversity | Avoids consecutive same-artist tracks and introduces adjacent artists | Balances familiar artists with adjacent discovery | Hard cap (`maxTracksPerArtist = 2`) + consecutive artist/album/genre spacing penalties |
| Popularity | Surfaces popular compatible tracks without overriding session context | Mixes hits with related uploads | Popularity/chart score is strictly secondary and can never override a language mismatch |
| Repetition avoidance | Tracks recently played and session queue | Deduplicates recordings and alternate uploads | Recording key + language-agnostic base key + version filtering + recency fatigue |

## 2. Root Causes Identified in Miee's Existing Pipeline

Tracing `RecommendationService.getUpcomingQueueRecommendations` ([recommendation_service.dart](file:///home/antigravity/revanth-kumar-02/Miee-music-player/lib/features/recommendations/data/recommendation_service.dart)):

1. **Unknown-language tracks outrank verified same-language tracks**:
   - `related_tracks` assigned `baseRelevanceScore = 100.0`.
   - `related_genre` assigned `62.0` and `language_discovery` assigned `54.0`.
   - Verified language match only added `+30.0` (`known`) or `+22.0` (`supporting`).
   - Result: an untagged/Romanized Telugu track from `related_tracks` (`100.0`) outranked a verified Tamil track from `related_genre` (`92.0`) or `language_discovery` (`84.0`).
2. **No queue composition cap for uncertain/unknown-language tracks**:
   - `collectCandidate` rejected `LanguageCompatibility.mismatch`, but accepted `LanguageCompatibility.unknown` and `ambiguous` with zero penalty and no cap in `selectDiverseUpcoming`.
3. **Listening-history language distribution not used in queue context**:
   - `getUpcomingQueueRecommendations` only queried listening history when `preferredLanguages.isEmpty && seedLanguage == 'Unknown'`.
   - `MusicLanguageService.getPreferredLanguages` returned a flat list of strings instead of a normalized probability distribution (e.g., `Tamil: 0.75, Telugu: 0.15, English: 0.10`).
4. **Incomplete `AutoplayDiag` observability**:
   - Logs lacked per-strategy counts, per-language counts, confidence counts, and per-selected-track score breakdowns.

## 3. Language-Affinity Context & Precedence

1. **Explicit user language preference** (`profile.preferredLanguages`, when explicitly set by user).
2. **Verified seed-track language** (`SongLanguageClassifier.classifyItemDetailed(seedTrack)` with `known` or `supporting` certainty).
3. **Reliable recent listening-language distribution** (weighted by meaningful playback duration, repetition, and recency; ignoring accidental clicks `< 10s` or skips `< 15%` completion).
4. **Provider metadata** (preserved on `Track.expectedLanguage` / `Track.languageCertainty`).
5. **Unknown** (never defaults to Tamil or any hardcoded language).

## 4. Transparent Scoring Model

All weights are configurable constants and documented in `LanguageAwareScoringWeights`:

- `verifiedMatchBonus`: `+60.0` (`known`) / `+45.0` (`supporting`) — ensures verified seed-language matches consistently outrank unknown-language tracks from any single strategy.
- `unknownLanguagePenalty`: `-25.0` — lowers confidence of untagged tracks without discarding them when compatible evidence exists.
- `ambiguousLanguagePenalty`: `-35.0` — conservatively demotes conflicting/multilingual tags.
- `mismatchPenalty`: `-140.0` — guarantees popularity or artist similarity can never override confirmed language contradiction (and confirmed mismatches are rejected in Stage 1 for single-language queues).
- `userDistributionBonusScale`: `+20.0` — scaled by the user's normalized listening-history share for that language.
- `seedArtistBonus`: `+12.0` / `diverseArtistBonus`: `+6.0` — modest affinity without letting one artist dominate.
- `onboardingArtistBonus`: `+8.0` — light secondary signal.

## 5. Two-Stage Selection & Queue Composition

- **Stage 1 (Quality & compatibility filtering)**:
  - Reject invalid durations, non-music/derivative edits, duplicate recordings/versions, and confirmed incompatible language versions.
- **Stage 2 (Ranking, language composition, and diversity)**:
  - For a confidently single-language queue (e.g., Tamil seed):
    - Prioritize verified matching-language tracks (target: 8+ of 10).
    - Cap uncertain/unknown-language tracks at `maxUnknownTracks = max(1, (limit * 0.20).floor())` (i.e., up to 2 of 10).
    - Exclude explicitly mismatched languages (0 of 10) unless the user has a multilingual context.
  - Apply diversity constraints: `maxTracksPerArtist = 2`, consecutive artist/album/genre spacing penalties.
  - If fewer compatible candidates exist, return fewer tracks rather than filling the queue with incompatible songs.
