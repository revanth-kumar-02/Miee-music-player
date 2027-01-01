import 'package:flutter/foundation.dart';

import '../../../shared/models/music_item.dart';
import '../../library/domain/cloud_library_models.dart';
import '../../onboarding/data/artist_discovery_repository.dart';
import '../../search/domain/search_deduplicator.dart';
import '../../youtube/data/youtube_repository.dart';
import '../../youtube/domain/music_result_classifier.dart';
import '../../youtube/domain/song_language_classifier.dart';
import '../../youtube/domain/youtube_model.dart';
import '../domain/artist_normalizer.dart';
import '../domain/radio_models.dart';
import 'recommendation_service.dart';

/// Generates deterministic Song Radio and Artist Radio queues by reusing Miee's
/// existing discovery, language classification, deduplication, and music
/// authenticity validation pipelines (no parallel scoring architecture).
class RadioService {
  final YouTubeRepository _youtubeRepo;
  final ArtistRepository _artistRepo;

  /// Cross-round memory of recommended recording keys to prevent repetition
  /// across consecutive radio queue expansions.
  final Set<String> _recentRadioKeys = {};
  static const int _maxRecentMemory = 200;

  RadioService({
    YouTubeRepository? youtubeRepo,
    ArtistRepository? artistRepo,
  })  : _youtubeRepo = youtubeRepo ?? YouTubeRepository(),
        _artistRepo = artistRepo ?? DeezerArtistRepository();

  @visibleForTesting
  void clearRecentMemory() {
    _recentRadioKeys.clear();
  }

  /// Generates a ranked, diverse Song Radio batch seeded from [seedTrack].
  Future<RadioGenerationResult> generateSongRadio({
    required MusicItem seedTrack,
    RadioContextSignals signals = const RadioContextSignals(),
    int limit = 15,
    Set<String> excludeKeys = const {},
    List<MusicItem>? candidatePoolOverride,
  }) async {
    final seedLangClass =
        SongLanguageClassifier.classifyItemDetailed(seedTrack);
    final seedLang =
        seedLangClass.hasSupporting ? seedLangClass.language : null;
    final seed = RadioSeed.fromTrack(seedTrack, expectedLanguage: seedLang);
    final diagnostics = <String>[
      'Song radio seeded from "${seedTrack.displayTitle}" by "${seedTrack.artist}" (lang=${seedLang ?? 'unknown'})',
    ];

    final rawPool = candidatePoolOverride ??
        await _fetchSongRadioCandidates(seedTrack, seedLang, diagnostics);

    if (rawPool.isEmpty) {
      diagnostics.add('Empty candidate pool for song radio');
      return RadioGenerationResult(
        seed: seed,
        tracks: const [],
        diagnostics: diagnostics,
        isEmptyPool: true,
      );
    }

    final seedArtistNorm =
        ArtistNormalizer.normalize(seedTrack.artist).toLowerCase().trim();
    final seedRecKey =
        SearchDeduplicator.computeLanguageAgnosticRecordingKey(seedTrack);
    final seedIds = RecommendationService.extractAllTrackIds(seedTrack);

    final selected = _rankAndDiversify(
      pool: rawPool,
      seed: seed,
      signals: signals,
      limit: limit,
      seedArtistNorm: seedArtistNorm,
      similarArtists: const [],
      maxPerSeedArtist: 2,
      maxPerOtherArtist: 2,
      extraExcludedIds: seedIds,
      extraExcludedKeys: {
        ...excludeKeys,
        if (seedRecKey.isNotEmpty) seedRecKey,
      },
      diagnostics: diagnostics,
    );

    return RadioGenerationResult(
      seed: seed,
      tracks: selected,
      diagnostics: diagnostics,
      isEmptyPool: selected.isEmpty,
    );
  }

  /// Generates a ranked, diverse Artist Radio batch seeded from [artistName].
  Future<RadioGenerationResult> generateArtistRadio({
    required String artistName,
    RadioContextSignals signals = const RadioContextSignals(),
    int limit = 15,
    Set<String> excludeKeys = const {},
    List<MusicItem>? candidatePoolOverride,
    List<String>? similarArtistsOverride,
    String? expectedLanguage,
  }) async {
    final cleanArtist = artistName.trim();
    final seed = RadioSeed.fromArtist(
      cleanArtist,
      expectedLanguage: expectedLanguage,
    );
    final diagnostics = <String>[
      'Artist radio seeded from "$cleanArtist" (lang=${expectedLanguage ?? 'unknown'})',
    ];

    final similarArtists = similarArtistsOverride ??
        await _fetchSimilarArtistsSafe(cleanArtist, diagnostics);

    if (similarArtists.isEmpty) {
      diagnostics.add(
        'No reliable similar-artist metadata available; falling back to seed artist/genre queries without fabricating similar artists.',
      );
    }

    final rawPool = candidatePoolOverride ??
        await _fetchArtistRadioCandidates(
          cleanArtist,
          similarArtists,
          expectedLanguage,
          diagnostics,
        );

    if (rawPool.isEmpty) {
      diagnostics.add('Empty candidate pool for artist radio');
      return RadioGenerationResult(
        seed: seed,
        tracks: const [],
        similarArtistsUsed: similarArtists,
        diagnostics: diagnostics,
        isEmptyPool: true,
      );
    }

    final seedArtistNorm =
        ArtistNormalizer.normalize(cleanArtist).toLowerCase().trim();
    final selected = _rankAndDiversify(
      pool: rawPool,
      seed: seed,
      signals: signals,
      limit: limit,
      seedArtistNorm: seedArtistNorm,
      similarArtists: similarArtists,
      maxPerSeedArtist: 3,
      maxPerOtherArtist: 2,
      extraExcludedIds: const {},
      extraExcludedKeys: excludeKeys,
      diagnostics: diagnostics,
    );

    return RadioGenerationResult(
      seed: seed,
      tracks: selected,
      similarArtistsUsed: similarArtists,
      diagnostics: diagnostics,
      isEmptyPool: selected.isEmpty,
    );
  }

  Future<List<MusicItem>> _fetchSongRadioCandidates(
    MusicItem seedTrack,
    String? seedLang,
    List<String> diagnostics,
  ) async {
    final out = <MusicItem>[];
    final queries = <String>[
      '${seedTrack.artist} ${seedTrack.title} similar songs',
      '${seedTrack.artist} hit songs',
      if (seedLang != null && seedLang.isNotEmpty) '$seedLang hit songs',
    ];
    for (final q in queries) {
      try {
        final results = await _youtubeRepo.search(q, page: 1);
        out.addAll(results);
      } catch (e) {
        diagnostics.add('Search failed for "$q"');
      }
    }
    return out;
  }

  Future<List<String>> _fetchSimilarArtistsSafe(
    String artistName,
    List<String> diagnostics,
  ) async {
    try {
      final results = await _artistRepo.searchArtists(artistName);
      final normalizedSeed =
          ArtistNormalizer.normalize(artistName).toLowerCase().trim();
      final out = <String>[];
      for (final a in results) {
        final norm = ArtistNormalizer.normalize(a.name).toLowerCase().trim();
        if (norm.isNotEmpty &&
            norm != normalizedSeed &&
            !out.contains(a.name)) {
          out.add(a.name);
        }
        if (out.length >= 4) break;
      }
      return out;
    } catch (_) {
      diagnostics.add('Similar artist lookup failed for "$artistName"');
      return const [];
    }
  }

  Future<List<MusicItem>> _fetchArtistRadioCandidates(
    String artistName,
    List<String> similarArtists,
    String? expectedLanguage,
    List<String> diagnostics,
  ) async {
    final out = <MusicItem>[];
    final queries = <String>[
      '$artistName best songs',
      for (final sim in similarArtists.take(3)) '$sim songs',
      if (expectedLanguage != null && expectedLanguage.isNotEmpty)
        '$expectedLanguage songs',
    ];
    for (final q in queries) {
      try {
        final results = await _youtubeRepo.search(q, page: 1);
        out.addAll(results);
      } catch (_) {
        diagnostics.add('Search failed for "$q"');
      }
    }
    return out;
  }

  List<MusicItem> _rankAndDiversify({
    required List<MusicItem> pool,
    required RadioSeed seed,
    required RadioContextSignals signals,
    required int limit,
    required String seedArtistNorm,
    required List<String> similarArtists,
    required int maxPerSeedArtist,
    required int maxPerOtherArtist,
    required Set<String> extraExcludedIds,
    required Set<String> extraExcludedKeys,
    required List<String> diagnostics,
  }) {
    final similarNorms = similarArtists
        .map((a) => ArtistNormalizer.normalize(a).toLowerCase().trim())
        .where((a) => a.isNotEmpty)
        .toSet();
    final preferredLangsLower = signals.preferredLanguages
        .map((l) => l.trim().toLowerCase())
        .where((l) => l.isNotEmpty)
        .toSet();
    final seedLangLower = seed.expectedLanguage?.trim().toLowerCase();

    final seenIds = <String>{
      ...extraExcludedIds,
      ...signals.failedVideoIds.map((id) => id.replaceFirst('youtube_', '')),
    };
    final seenRecKeys = <String>{
      ...extraExcludedKeys,
      ...signals.alreadyQueuedOrPlayedKeys,
      ..._recentRadioKeys,
    };

    final scored = <_ScoredRadioItem>[];

    for (final item in pool) {
      // 1. Exclude non-music uploads safely.
      if (item is YouTubeVideo &&
          !MusicResultClassifier.isValidMusicTrack(item)) {
        continue;
      }

      // 2. Cross-provider ID & failed-source exclusion.
      final allIds = RecommendationService.extractAllTrackIds(item);
      if (allIds.any(seenIds.contains)) continue;

      // 3. Cross-provider recording deduplication & recent-memory exclusion.
      final recKey =
          SearchDeduplicator.computeLanguageAgnosticRecordingKey(item);
      if (recKey.isNotEmpty && seenRecKeys.contains(recKey)) continue;

      // Record IDs/keys locally so duplicates inside this same pool never survive.
      seenIds.addAll(allIds);
      if (recKey.isNotEmpty) seenRecKeys.add(recKey);

      double score = 10.0;
      final normArtist =
          ArtistNormalizer.normalize(item.artist).toLowerCase().trim();

      // Seed & similar artist relevance.
      if (normArtist == seedArtistNorm) {
        score += seed.mode == RadioMode.artist ? 22.0 : 12.0;
      } else if (similarNorms.contains(normArtist)) {
        score += 18.0;
      }

      // Adaptive language affinity: verified match > preferred > unknown > different (never hard-rejected).
      final langClass = SongLanguageClassifier.classifyItemDetailed(item);
      if (langClass.hasSupporting && langClass.language != null) {
        final candLang = langClass.language!.trim().toLowerCase();
        if (seedLangLower != null && candLang == seedLangLower) {
          score += 20.0;
        } else if (preferredLangsLower.contains(candLang)) {
          score += 14.0;
        } else if (seedLangLower != null) {
          // Different language is gently lowered, NEVER hard-rejected.
          score += 2.0;
        }
      } else {
        // Unknown-language candidates do not dominate verified matches.
        score += 4.0;
      }

      // Positive personalization signals (real persisted data only).
      final normTrackKey =
          RecommendationService.normalizeKey(item.title, item.artist);
      if (signals.likedTrackKeys.contains(normTrackKey) ||
          allIds.any(signals.likedTrackKeys.contains)) {
        score += 12.0;
      }
      if (item.album != null && item.album!.trim().isNotEmpty) {
        final albKey = SavedAlbum.computeKey(
          title: item.album!,
          artists: [item.artist],
        );
        if (signals.savedAlbumKeys.contains(albKey)) {
          score += 8.0;
        }
      }
      final artKey = FollowedArtist.computeKey(item.artist);
      if (signals.followedArtistKeys.contains(artKey)) {
        score += 10.0;
      }

      // Soft skip feedback ONLY when reliably skipped >= 2 times.
      final skips = signals.skipCountsByTrackKey[normTrackKey] ?? 0;
      if (skips >= 2) {
        score -= (skips * 4.0).clamp(0.0, 20.0);
      }

      scored.add(_ScoredRadioItem(item, normArtist, score, recKey));
    }

    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return a.item.title.compareTo(b.item.title);
    });

    // Enforce artist diversity caps so one artist cannot dominate the radio queue.
    final artistCounts = <String, int>{};
    final selected = <MusicItem>[];
    for (final entry in scored) {
      if (selected.length >= limit) break;
      final cap = entry.normArtist == seedArtistNorm
          ? maxPerSeedArtist
          : maxPerOtherArtist;
      final current = artistCounts[entry.normArtist] ?? 0;
      if (current >= cap) continue;

      artistCounts[entry.normArtist] = current + 1;
      selected.add(entry.item);
      if (entry.recKey.isNotEmpty) {
        _recentRadioKeys.add(entry.recKey);
      }
    }

    while (_recentRadioKeys.length > _maxRecentMemory) {
      _recentRadioKeys.remove(_recentRadioKeys.first);
    }

    diagnostics.add(
      'Selected ${selected.length} diverse tracks from ${scored.length} eligible candidates',
    );
    return selected;
  }
}

class _ScoredRadioItem {
  final MusicItem item;
  final String normArtist;
  final double score;
  final String recKey;

  const _ScoredRadioItem(this.item, this.normArtist, this.score, this.recKey);
}
