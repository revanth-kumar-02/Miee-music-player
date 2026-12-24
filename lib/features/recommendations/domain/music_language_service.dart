import 'dart:math' as math;

import '../../../shared/models/music_item.dart';
import '../../history/domain/listening_event.dart';
import '../../onboarding/data/artist_discovery_repository.dart';
import '../../profile/domain/user_profile.dart';
import '../../youtube/domain/song_language_classifier.dart';

/// Resolved primary & secondary music language preferences.
/// Supports tied primary languages without arbitrary selection and explicit empty fallback.
class PrimaryLanguagePreference {
  final List<String> primaryLanguages;
  final List<String> secondaryLanguages;

  const PrimaryLanguagePreference({
    this.primaryLanguages = const [],
    this.secondaryLanguages = const [],
  });

  static const none = PrimaryLanguagePreference();

  bool get hasPreference => primaryLanguages.isNotEmpty;
  bool get hasTie => primaryLanguages.length > 1;
  List<String> get allOrdered => [...primaryLanguages, ...secondaryLanguages];
}

/// Service responsible for conservative music language detection,
/// user listening-language preference aggregation, and language-aware
/// recommendation ranking.
class MusicLanguageService {
  /// Detects the language of a track using:
  /// 1. Unicode script detection (Tamil, Telugu, Devanagari/Hindi, Malayalam, Kannada, Punjabi, Bengali, Korean, Japanese).
  /// 2. Explicit keywords / brackets / language tags in title or channel title (e.g., "[Tamil]", "(Telugu)", "Hindi Song").
  /// 3. Curated single-language artist catalogs (only if the artist strictly records in ONE language).
  ///
  /// Returns 'Unknown' if the language cannot be determined conservatively.
  /// Never assumes multilingual artists record in only one language.
  /// Detects the language of a track by delegating directly to the shared
  /// [SongLanguageClassifier.classifyTextDetailed] policy.
  ///
  /// Returns `'Unknown'` when no reliable track/release/script/label evidence exists.
  /// Never infers definitive song language from artist identity alone.
  static String detectLanguage(
    String title, {
    String artist = '',
    String? channelTitle,
    String? albumName,
  }) {
    final res = SongLanguageClassifier.classifyTextDetailed(
      title: title,
      channelTitle: (channelTitle != null && channelTitle.trim().isNotEmpty)
          ? channelTitle
          : artist,
      albumName: albumName,
      artistHint: artist,
    );
    return (res.hasSupporting && res.language != null)
        ? res.language!
        : 'Unknown';
  }

  /// Retrieves known languages for curated artists from the discovery catalog.
  static List<String> _getKnownArtistLanguages(String artistName) {
    if (artistName.trim().isEmpty) return const [];
    final clean = artistName.trim().toLowerCase();

    for (final a in DeezerArtistRepository.staticCuratedArtists) {
      if (a.name.toLowerCase().trim() == clean) {
        return a.languages;
      }
    }
    return const [];
  }

  /// Determines if an artist is known to perform in [targetLang].
  static bool isArtistMultilingualInLang(String artistName, String targetLang) {
    final languages = _getKnownArtistLanguages(artistName);
    return languages.any((l) => l.toLowerCase() == targetLang.toLowerCase());
  }

  /// Calculates the user's preferred music languages using evidence in order:
  /// 1. Explicit preferences stored in [UserProfile.preferredLanguages].
  /// 2. Aggregate listening history weighted by duration and repeated plays.
  /// 3. Returns empty list if no reliable history exists (no hardcoded bias).
  static List<String> getPreferredLanguages({
    required List<ListeningEvent> history,
    UserProfile? profile,
  }) {
    // 1. Explicit preference check
    if (profile != null && profile.preferredLanguages.isNotEmpty) {
      return List<String>.from(profile.preferredLanguages);
    }

    // 2. Listening history aggregation
    if (history.isEmpty) return const [];

    final Map<String, double> scores = {};

    for (final event in history) {
      // Exclude short accidental clicks or skipped plays
      if (event.listenedSec < 10) continue;
      if (event.durationSec > 30 && event.completionRatio < 0.15) continue;

      final lang = detectLanguage(event.title, artist: event.artist);
      if (lang == 'Unknown') continue;

      // Base play weight + duration factor
      final durationMinutes = event.listenedSec / 60.0;
      final playScore = 1.0 + math.min(durationMinutes, 4.0);

      scores[lang] = (scores[lang] ?? 0.0) + playScore;
    }

    if (scores.isEmpty) return const [];

    // Sort by score descending
    final sorted = scores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final topScore = sorted.first.value;

    // Retain top language and any secondary language that has >= 25% of top score
    final result = <String>[];
    for (final entry in sorted) {
      if (entry.value >= topScore * 0.25) {
        result.add(entry.key);
      }
    }

    return result;
  }

  /// Computes a normalized language affinity distribution (values sum to 1.0)
  /// from meaningful listening history events.
  ///
  /// Considers:
  /// - Meaningful playback duration (`listenedSec >= 10`, `completionRatio >= 0.15` when duration > 30s)
  /// - Repetition across distinct plays (deduplicates identical rapid re-logs)
  /// - Recency decay (half-life ~14 days)
  /// - Track-level language confidence (`known` weighted higher than `supporting`)
  ///
  /// Returns an empty map when no reliable language evidence exists.
  static Map<String, double> getLanguageDistribution({
    required List<ListeningEvent> history,
    DateTime? now,
    int minMeaningfulPlays = 2,
  }) {
    if (history.isEmpty) return const {};

    final referenceTime = now ?? DateTime.now();
    final Map<String, double> weightedScores = {};
    final Set<String> seenEventKeys = {};
    int meaningfulCount = 0;

    for (final event in history) {
      if (event.listenedSec < 10) continue;
      if (event.durationSec > 30 && event.completionRatio < 0.15) continue;

      // Deduplicate identical play events logged within the same minute.
      final minuteBucket = event.timestamp.millisecondsSinceEpoch ~/ 60000;
      final eventKey =
          '${event.trackId}|${event.title.toLowerCase().trim()}|$minuteBucket';
      if (!seenEventKeys.add(eventKey)) continue;

      final classification = SongLanguageClassifier.classifyTextDetailed(
        title: event.title,
        artistHint: event.artist,
      );
      if (!classification.hasSupporting || classification.language == null) {
        continue;
      }

      meaningfulCount++;
      final lang = classification.language!;
      final durationMinutes = event.listenedSec / 60.0;
      final playWeight = 1.0 + math.min(durationMinutes, 4.0);
      final confidenceWeight =
          classification.certainty == LanguageCertainty.known ? 1.0 : 0.85;

      final ageDays = math.max(
        0.0,
        referenceTime.difference(event.timestamp).inHours / 24.0,
      );
      // 14-day half-life exponential recency decay.
      final recencyWeight = math.pow(0.5, ageDays / 14.0).toDouble();

      weightedScores[lang] =
          (weightedScores[lang] ?? 0.0) +
          (playWeight * confidenceWeight * recencyWeight);
    }

    if (meaningfulCount < minMeaningfulPlays || weightedScores.isEmpty) {
      return const {};
    }

    final total = weightedScores.values.fold<double>(0.0, (a, b) => a + b);
    if (total <= 0.0) return const {};

    final sortedEntries = weightedScores.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return {
      for (final entry in sortedEntries)
        entry.key: double.parse((entry.value / total).toStringAsFixed(4)),
    };
  }

  /// Resolves [PrimaryLanguagePreference] from onboarding selection counts
  /// (preserving ties at the highest count), persisted [UserProfile.preferredLanguages],
  /// or listening history. Returns [PrimaryLanguagePreference.none] when no
  /// preference exists (never hardcoding a default language).
  static PrimaryLanguagePreference resolvePrimaryPreference({
    required List<ListeningEvent> history,
    UserProfile? profile,
    Map<String, int>? onboardingSelectionCounts,
  }) {
    if (onboardingSelectionCounts != null &&
        onboardingSelectionCounts.values.any((c) => c > 0)) {
      final positive =
          onboardingSelectionCounts.entries.where((e) => e.value > 0).toList()
            ..sort((a, b) => b.value.compareTo(a.value));
      final maxCount = positive.first.value;
      final primary = positive
          .where((e) => e.value == maxCount)
          .map((e) => e.key)
          .toList();
      final secondary = positive
          .where((e) => e.value < maxCount)
          .map((e) => e.key)
          .toList();
      return PrimaryLanguagePreference(
        primaryLanguages: primary,
        secondaryLanguages: secondary,
      );
    }

    if (profile != null && profile.preferredLanguages.isNotEmpty) {
      final clean = profile.preferredLanguages
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (clean.isNotEmpty) {
        return PrimaryLanguagePreference(
          primaryLanguages: [clean.first],
          secondaryLanguages: clean.skip(1).toList(),
        );
      }
    }

    final historyLangs = getPreferredLanguages(history: history, profile: null);
    if (historyLangs.isEmpty) return PrimaryLanguagePreference.none;

    return PrimaryLanguagePreference(
      primaryLanguages: [historyLangs.first],
      secondaryLanguages: historyLangs.skip(1).toList(),
    );
  }

  /// Calculates a ranking score for a candidate track based on [preferredLanguages]
  /// using track-level [SongLanguageClassifier] certainty (`known` / `supporting`).
  ///
  /// - Primary language (`known`): +140, (`supporting`): +110
  /// - Secondary language (`known`): +55, (`supporting`): +35
  /// - Ambiguous or unknown language: +0 (never promoted as verified)
  /// - Conflicting known/supporting language: -100
  static double scoreTrack(
    MusicItem track,
    List<String> preferredLanguages, {
    double baseRank = 100.0,
    List<String>? tiedPrimaryLanguages,
  }) {
    if (preferredLanguages.isEmpty) {
      return baseRank;
    }

    final classification = SongLanguageClassifier.classifyItemDetailed(track);

    if (!classification.hasSupporting || classification.language == null) {
      return baseRank;
    }

    final detLower = classification.language!.toLowerCase().trim();
    final primarySet =
        (tiedPrimaryLanguages != null && tiedPrimaryLanguages.isNotEmpty)
        ? tiedPrimaryLanguages.map((l) => l.toLowerCase().trim()).toSet()
        : {preferredLanguages.first.toLowerCase().trim()};

    if (primarySet.contains(detLower)) {
      return baseRank +
          (classification.certainty == LanguageCertainty.known ? 140.0 : 110.0);
    }

    final isSecondary = preferredLanguages.any(
      (l) => l.toLowerCase().trim() == detLower,
    );
    if (isSecondary) {
      return baseRank +
          (classification.certainty == LanguageCertainty.known ? 55.0 : 35.0);
    }

    // Mismatched known/supporting language (heavily penalized so popularity cannot override)
    return baseRank - 140.0;
  }

  /// Normalizes track key for deduplication.
  static String normalizeTrackKey(String title, String artist) {
    // Strip common tags: (From "..."), [Tamil], - Official, (Lyric Video), etc.
    var cleanTitle = title
        .toLowerCase()
        .replaceAll(RegExp(r'\[.*?\]|\(.*?\)|\|.*$|\-.*$'), '')
        .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '')
        .trim();
    if (cleanTitle.isEmpty) cleanTitle = title.toLowerCase().trim();
    var cleanArtist = artist
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '')
        .trim();
    if (cleanArtist.isEmpty) cleanArtist = artist.toLowerCase().trim();
    return '$cleanTitle|$cleanArtist';
  }

  /// Reranks a list of candidate [tracks] according to user's [preferredLanguages],
  /// preserving order for tied scores and strictly preventing empty lists.
  static List<MusicItem> rankAndDeduplicate(
    List<MusicItem> tracks,
    List<String> preferredLanguages, {
    int? limit,
  }) {
    if (tracks.isEmpty) return const [];

    final scored = <({MusicItem track, double score, int originalIndex})>[];
    for (int i = 0; i < tracks.length; i++) {
      final t = tracks[i];
      // YouTube relevance provides initial descending base score
      final baseScore = 100.0 - (i * 1.5);
      final finalScore = scoreTrack(t, preferredLanguages, baseRank: baseScore);
      scored.add((track: t, score: finalScore, originalIndex: i));
    }

    // Sort by final score descending; break ties with original index
    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return a.originalIndex.compareTo(b.originalIndex);
    });

    final result = <MusicItem>[];
    final seenIds = <String>{};
    final seenKeys = <String>{};

    for (final item in scored) {
      final t = item.track;
      final key = normalizeTrackKey(t.title, t.artist);
      if (seenIds.add(t.id) && seenKeys.add(key)) {
        result.add(t);
        if (limit != null && result.length >= limit) break;
      }
    }

    return result;
  }
}
