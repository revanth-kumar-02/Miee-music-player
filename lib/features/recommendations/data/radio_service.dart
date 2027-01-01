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

  /// Cross-round memory of recommended and rejected recording keys to prevent
  /// repetition and repeated junk across consecutive radio queue expansions.
  final Set<String> _recentRadioKeys = {};
  final Set<String> _recentBaseTitleKeys = {};
  final Set<String> _rejectedRadioIds = {};
  static const int _maxRecentMemory = 240;

  static const int _minTrackDurationSeconds = 60;
  static const int _maxTrackDurationSeconds =
      540; // 9 minutes max for individual radio tracks

  static final RegExp _bannedTitlePatterns = RegExp(
    r'(\breact(?:s|ing|ion|ions)?\b|\binterview\b|\bpodcast\b|\breview\b|\bexplained\b|\bexplanation\b|\bcommentary\b|\bgameplay\b|\bmeme(?:s)?\b|\bcomedy\b|\bcompilation\b|\bjukebox\b|\bvideo\s+playlist\b|\bfull\s+album\b|\bnon[\s-]?stop\b|\bbest\s+of\s+\d{4}\b|\bmashup\b|\bslowed\b|\breverb\b|\bnightcore\b|\bsped\s*up\b|\bspeed\s*up\b|\bbass\s*boosted\b|\b8d\s+audio\b|\bkaraoke\b|\binstrumental\b|\bfan\s*edit\b|\bstatus\s+video\b|\bwhatsapp\s+status\b|\bshorts\b|\breels?\b)',
    caseSensitive: false,
  );

  static final RegExp _mashupSeparatorPattern = RegExp(
    r'\s+(?:x|×|vs\.?)\s+',
    caseSensitive: false,
  );

  static final RegExp _bannedChannelPatterns = RegExp(
    r'(\beditz?\b|\bcutz?\b|\befx\b|\bvfx\b|\breact(?:s|ion)?\b|\bpodcast\b|\bclips?\b|\bmemes?\b|\breviews?\b|\bstatus\b|\bshorts\b)',
    caseSensitive: false,
  );

  RadioService({
    YouTubeRepository? youtubeRepo,
    ArtistRepository? artistRepo,
  })  : _youtubeRepo = youtubeRepo ?? YouTubeRepository(),
        _artistRepo = artistRepo ?? DeezerArtistRepository();

  @visibleForTesting
  void clearRecentMemory() {
    _recentRadioKeys.clear();
    _recentBaseTitleKeys.clear();
    _rejectedRadioIds.clear();
  }

  /// Extracts a normalized base song title key independent of uploader channel,
  /// stripping bracketed tags (`(Tamil)`, `(Lyrical)`, `(Slowed)`), separators
  /// (`|`, `-`), and promotional suffixes so alternate uploads of the same
  /// song collapse to one canonical key.
  static String extractBaseRadioTitleKey(String rawTitle) {
    var title = rawTitle.toLowerCase();
    // Drop everything after pipe or dash metadata separators if primary title precedes it.
    if (title.contains('|')) {
      title = title.split('|').first;
    }
    if (title.contains(' - ')) {
      title = title.split(' - ').first;
    }
    // Remove bracketed descriptors: (Tamil), (Lyrical), (Official Audio), (Slowed + Reverb), etc.
    title = title.replaceAll(RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]'), ' ');
    // Remove common trailing upload descriptors (do not strip language words
    // inside the main title body — bracketed `(Tamil)`/`[Telugu]` are already removed above).
    title = title.replaceAll(
      RegExp(
        r'\b(official|music|audio|video|lyrical|lyrics|lyric|full|song|songs|hd|4k|uhd|hq|version|ver|slowed|reverb|sped\s*up|speed\s*up|nightcore|lofi|remix|cover|karaoke|instrumental|edit)\b',
        caseSensitive: false,
      ),
      ' ',
    );
    // Keep letters (including Unicode/Indic scripts) and digits only.
    title =
        title.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();
    return title.replaceAll(RegExp(r'\s+'), ' ');
  }

  static int _parseDurationSeconds(String duration) {
    final trimmed = duration.trim();
    if (trimmed.isEmpty) return 0;
    final parts = trimmed.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = int.tryParse(parts[1]) ?? 0;
      return m * 60 + s;
    } else if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final s = int.tryParse(parts[2]) ?? 0;
      return h * 3600 + m * 60 + s;
    }
    return 0;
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
      ..._rejectedRadioIds,
      ...signals.failedVideoIds.map((id) => id.replaceFirst('youtube_', '')),
    };
    final seenRecKeys = <String>{
      ...extraExcludedKeys,
      ...signals.alreadyQueuedOrPlayedKeys,
      ..._recentRadioKeys,
    };
    final seedBaseTitle =
        seed.track != null ? extractBaseRadioTitleKey(seed.track!.title) : '';
    final seenBaseTitles = <String>{
      ..._recentBaseTitleKeys,
      if (seedBaseTitle.isNotEmpty) seedBaseTitle,
    };

    final scored = <_ScoredRadioItem>[];
    int nonMusicRejected = 0;
    int versionRejected = 0;
    int durationRejected = 0;
    int duplicateRejected = 0;

    for (final item in pool) {
      final allIds = RecommendationService.extractAllTrackIds(item);
      if (allIds.any(seenIds.contains)) {
        duplicateRejected++;
        continue;
      }

      // 1. Strict duration guard (reject teasers <60s and compilations >9m).
      final durSec = _parseDurationSeconds(item.duration);
      if (durSec > 0 &&
          (durSec < _minTrackDurationSeconds ||
              durSec > _maxTrackDurationSeconds)) {
        durationRejected++;
        _rejectedRadioIds.addAll(allIds);
        continue;
      }

      // 2. Strict non-music / fan-edit / mashup / slowed / lyrical-spam filtering.
      final titleLower = item.title.toLowerCase();
      final channelLower = item.artist.toLowerCase();
      final seedTitleLower = seed.track?.title.toLowerCase() ?? '';
      final isSeedExplicitVariant = seedTitleLower.isNotEmpty &&
          _bannedTitlePatterns.hasMatch(seedTitleLower);

      if (!isSeedExplicitVariant &&
          (_bannedTitlePatterns.hasMatch(titleLower) ||
              _mashupSeparatorPattern.hasMatch(item.title) ||
              _bannedChannelPatterns.hasMatch(channelLower))) {
        versionRejected++;
        _rejectedRadioIds.addAll(allIds);
        continue;
      }

      // 3. Shared music-content eligibility check (all providers) + YouTube classifier.
      final eligibility =
          MusicResultClassifier.evaluateRecommendationEligibility(
        title: item.title,
        artist: item.artist,
        album: item.album,
        duration: item.duration,
      );
      if (!eligibility.eligible) {
        nonMusicRejected++;
        _rejectedRadioIds.addAll(allIds);
        continue;
      }
      if (item is YouTubeVideo &&
          !MusicResultClassifier.isValidIndividualSong(item)) {
        nonMusicRejected++;
        _rejectedRadioIds.addAll(allIds);
        continue;
      }

      // 4. Cross-provider recording deduplication & recent-memory exclusion.
      final recKey =
          SearchDeduplicator.computeLanguageAgnosticRecordingKey(item);
      if (recKey.isNotEmpty && seenRecKeys.contains(recKey)) {
        duplicateRejected++;
        continue;
      }

      // 5. Base-title deduplication (collapses alternate uploads of the same
      // song across random YouTube channels e.g. Echo Haven vs Beat Wave).
      final baseTitleKey = extractBaseRadioTitleKey(item.title);
      if (baseTitleKey.length >= 4 && seenBaseTitles.contains(baseTitleKey)) {
        duplicateRejected++;
        continue;
      }

      // Record IDs/keys locally so duplicates inside this same pool never survive.
      seenIds.addAll(allIds);
      if (recKey.isNotEmpty) seenRecKeys.add(recKey);
      if (baseTitleKey.length >= 4) seenBaseTitles.add(baseTitleKey);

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

      scored
          .add(_ScoredRadioItem(item, normArtist, score, recKey, baseTitleKey));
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
      if (entry.baseTitleKey.length >= 4) {
        _recentBaseTitleKeys.add(entry.baseTitleKey);
      }
    }

    while (_recentRadioKeys.length > _maxRecentMemory) {
      _recentRadioKeys.remove(_recentRadioKeys.first);
    }
    while (_recentBaseTitleKeys.length > _maxRecentMemory) {
      _recentBaseTitleKeys.remove(_recentBaseTitleKeys.first);
    }
    while (_rejectedRadioIds.length > _maxRecentMemory * 2) {
      _rejectedRadioIds.remove(_rejectedRadioIds.first);
    }

    diagnostics.add(
      'raw=${pool.length}, accepted=${selected.length}, eligible=${scored.length}, '
      'nonMusicRejected=$nonMusicRejected, versionRejected=$versionRejected, '
      'durationRejected=$durationRejected, duplicateRejected=$duplicateRejected',
    );
    return selected;
  }
}

class _ScoredRadioItem {
  final MusicItem item;
  final String normArtist;
  final double score;
  final String recKey;
  final String baseTitleKey;

  const _ScoredRadioItem(
    this.item,
    this.normArtist,
    this.score,
    this.recKey,
    this.baseTitleKey,
  );
}
