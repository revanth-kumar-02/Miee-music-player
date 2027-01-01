import 'dart:math';
import '../../youtube/domain/song_language_classifier.dart';
import 'indic_transliterator.dart';
import 'lyrics_title_normalizer.dart';

/// Structured validation issues separating song identity from timeline alignment.
enum LyricsValidationIssue {
  titleMismatch,
  artistMismatch,
  versionMismatch,
  instrumentalMismatch,
  durationMismatch,
  missingDuration,
}

/// Duration alignment classification tiers.
enum DurationMatchTier {
  exact, // 0-2s
  close, // 3-5s
  moderate, // 6-15s
  substantial, // 16-60s (preserve timestamps; require strong identity)
  highUncertainty, // >60s (preserve only with strong identity; expose warning)
  missing, // actual or candidate duration unavailable (provisional)
}

/// Detailed result of candidate lyrics validation and matching.
class LyricsMatchResult {
  final bool isValid;
  final double confidence;
  final String reason;
  final double titleScore;
  final double artistScore;
  final double durationScore;
  final double languageScore;
  final double versionScore;
  final double identityConfidence;
  final Duration? durationDiff;
  final DurationMatchTier durationTier;
  final Set<LyricsValidationIssue> issues;
  final bool isProvisional;
  final bool needsSyncReview;

  const LyricsMatchResult({
    required this.isValid,
    required this.confidence,
    required this.reason,
    this.titleScore = 0.0,
    this.artistScore = 0.0,
    this.durationScore = 0.0,
    this.languageScore = 0.0,
    this.versionScore = 0.0,
    this.identityConfidence = 0.0,
    this.durationDiff,
    this.durationTier = DurationMatchTier.missing,
    this.issues = const {},
    this.isProvisional = false,
    this.needsSyncReview = false,
  });

  static const invalidEmpty = LyricsMatchResult(
    isValid: false,
    confidence: 0.0,
    reason: 'Empty query or candidate track name',
    issues: {LyricsValidationIssue.titleMismatch},
  );

  @override
  String toString() =>
      'LyricsMatchResult(valid: $isValid, conf: ${(confidence * 100).toStringAsFixed(1)}%, idConf: ${(identityConfidence * 100).toStringAsFixed(1)}%, tier: ${durationTier.name}, reason: $reason, T: $titleScore, A: $artistScore, D: $durationScore, L: $languageScore, V: $versionScore)';
}

/// Rigorous candidate validator to prevent false positives and verify that
/// returned lyrics legitimately correspond to the active track.
///
/// Explicitly separates **song/version identity validation** from
/// **timeline duration alignment** so valid LRC timestamps are never
/// discarded solely because a YouTube upload has a longer intro/outro.
class LyricsValidator {
  const LyricsValidator._();

  /// Minimum composite confidence required for normal matches (0-15s diff or provisional).
  static const double acceptanceThreshold = 0.75;

  /// Stronger identity confidence required when duration difference is substantial (16-60s).
  static const double substantialMismatchIdentityThreshold = 0.85;

  /// Very strong identity confidence required when duration difference exceeds 60s.
  static const double highUncertaintyIdentityThreshold = 0.90;

  /// Duration classification thresholds.
  static const int exactDurationMaxSec = 2;
  static const int closeDurationMaxSec = 5;
  static const int moderateDurationMaxSec = 15;
  static const int substantialDurationMaxSec = 60;

  /// General non-version promotional noises that can safely be ignored in title comparison.
  /// (Crucial: 'reprise', 'acoustic', 'remix' are version modifiers and NOT treated as noise).
  static const _nonVersionNoise = [
    'official',
    'video',
    'audio',
    'lyric',
    'lyrics',
    'lyrical',
    'remastered',
    'original',
    'soundtrack',
    'theme',
    'visualizer',
    'deluxe',
    'extended',
    'edit',
  ];

  /// Known record labels / film distributors / music channels that are NOT
  /// performing artists and must not be counted as artist identity matches.
  static const _knownRecordLabels = <String>{
    'think music india',
    'think music',
    'universal music south',
    'universal music india',
    'universal music',
    'sony music south',
    'sony music india',
    'sony music entertainment',
    'sony music',
    'saregama tamil',
    'saregama telugu',
    'saregama hindi',
    'saregama south',
    'saregama',
    't-series',
    't series',
    't-series tamil',
    't-series telugu',
    'lahari music',
    'lahari',
    'aditya music',
    'junglee music',
    'muzik247',
    'muzik 247',
    'zee music company',
    'zee music south',
    'zee music',
    'sun tv',
    'divo music',
    'divo',
    'tips official',
    'tips music',
    'yrf music',
    'yrf',
    'speed records',
    'mango music',
    'silly monks',
    'trendmusic',
    'trend music',
    'anand audio',
    'dharma productions',
    'eros now',
    'eros music',
    'geetha arts',
    'vyjayanthi movies',
    'red giant movies',
    'hombale films',
    'lyca productions',
  };

  /// High-frequency English function/prose words used to detect natural
  /// English lyrics vs Romanized/transliterated Indic lyrics.
  static const _commonEnglishStopWords = <String>{
    'the',
    'and',
    'for',
    'are',
    'but',
    'not',
    'you',
    'your',
    'all',
    'can',
    'had',
    'her',
    'was',
    'one',
    'our',
    'out',
    'day',
    'get',
    'has',
    'him',
    'his',
    'how',
    'its',
    'may',
    'new',
    'now',
    'old',
    'see',
    'two',
    'way',
    'who',
    'did',
    'let',
    'put',
    'say',
    'she',
    'too',
    'use',
    'with',
    'that',
    'this',
    'from',
    'have',
    'been',
    'what',
    'when',
    'where',
    'were',
    'will',
    'would',
    'could',
    'should',
    'into',
    'over',
    'under',
    'again',
    'always',
    'never',
    'every',
    'about',
    'there',
    'their',
    'here',
    'mine',
    'love',
    'time',
    'know',
    'like',
    'just',
    'make',
    'want',
    'need',
    'feel',
    'heart',
    'back',
    'down',
    'more',
    'some',
    'than',
    'them',
    'then',
    'they',
    'only',
    'even',
    'much',
    'most',
    'very',
    'also',
    'after',
    'before',
    'while',
    'through',
    'because',
    'without',
    'find',
    'start',
    'show',
    'give',
    'take',
    'took',
    'went',
    'come',
    'came',
    'said',
    'made',
    'wish',
    'still',
    'away',
    'home',
    'life',
    'eyes',
    'mind',
    'soul',
    'night',
    'world',
  };

  /// Comprehensive multi-factor candidate evaluation.
  ///
  /// Evaluates:
  /// 1. Title compatibility (35% weight)
  /// 2. Artist alignment (35% weight)
  /// 3. Duration divergence (15% weight)
  /// 4. Language tag compatibility (10% weight)
  /// 5. Version modifier alignment (5% weight)
  ///
  /// Applies hard vetoes for:
  /// - Disjoint known artists
  /// - Conflicting language tags (e.g. Hindi vs Tamil)
  /// - Version modifier mismatches (e.g. Reprise vs original)
  /// - Wild duration divergences (> 45 seconds)
  static LyricsMatchResult evaluateMatch({
    required String queryTrackName,
    required String candidateTrackName,
    String queryArtistName = '',
    String candidateArtistName = '',
    Duration? queryDuration,
    Duration? candidateDuration,
    String? queryAlbum,
    String? candidateAlbum,
    bool candidateIsInstrumental = false,
    bool queryIsInstrumental = false,
  }) {
    final rawQueryTitle = queryTrackName.trim();
    final rawCandTitle = candidateTrackName.trim();

    if (rawQueryTitle.isEmpty || rawCandTitle.isEmpty) {
      return LyricsMatchResult.invalidEmpty;
    }

    final issues = <LyricsValidationIssue>{};

    // ── Hard Veto 0: Instrumental vs Vocal Compatibility ──────────────────────
    if (candidateIsInstrumental != queryIsInstrumental) {
      final qLower = rawQueryTitle.toLowerCase();
      final cLower = rawCandTitle.toLowerCase();
      final qMarkedInst = qLower.contains('instrumental') ||
          qLower.contains('bgm') ||
          queryIsInstrumental;
      final cMarkedInst =
          cLower.contains('instrumental') || candidateIsInstrumental;
      if (qMarkedInst != cMarkedInst) {
        issues.add(LyricsValidationIssue.instrumentalMismatch);
        return LyricsMatchResult(
          isValid: false,
          confidence: 0.0,
          reason:
              'Instrumental mismatch: query instrumental=$qMarkedInst, candidate instrumental=$cMarkedInst',
          issues: issues,
        );
      }
    }

    // ── Timeline Validation: Duration Classification (NOT an identity veto) ───
    double durationScore = 0.75;
    Duration? durationDiff;
    DurationMatchTier durationTier = DurationMatchTier.missing;
    bool isProvisional = false;
    bool needsSyncReview = false;

    if (queryDuration != null &&
        candidateDuration != null &&
        queryDuration.inSeconds > 0 &&
        candidateDuration.inSeconds > 0) {
      final diffSec =
          (queryDuration.inSeconds - candidateDuration.inSeconds).abs();
      durationDiff = Duration(seconds: diffSec);
      if (diffSec <= exactDurationMaxSec) {
        durationTier = DurationMatchTier.exact;
        durationScore = 1.0;
      } else if (diffSec <= closeDurationMaxSec) {
        durationTier = DurationMatchTier.close;
        durationScore = 0.92;
      } else if (diffSec <= moderateDurationMaxSec) {
        durationTier = DurationMatchTier.moderate;
        durationScore = 0.72;
        issues.add(LyricsValidationIssue.durationMismatch);
      } else if (diffSec <= substantialDurationMaxSec) {
        durationTier = DurationMatchTier.substantial;
        durationScore = 0.40;
        needsSyncReview = true;
        issues.add(LyricsValidationIssue.durationMismatch);
      } else {
        durationTier = DurationMatchTier.highUncertainty;
        durationScore = 0.15;
        needsSyncReview = true;
        issues.add(LyricsValidationIssue.durationMismatch);
      }
    } else {
      isProvisional = true;
      issues.add(LyricsValidationIssue.missingDuration);
    }

    // ── Hard Veto 1: Version Modifier Alignment ───────────────────────────────
    // e.g. "Urugi Urugi" vs "Urugi Urugi - Reprise", or "Rathinamo (Male Version)" vs "(Female Version)"
    final queryVersion = _extractEffectiveVersion(rawQueryTitle);
    final candVersion = _extractEffectiveVersion(rawCandTitle);
    double versionScore = 1.0;

    if (queryVersion != null || candVersion != null) {
      if (queryVersion != candVersion) {
        issues.add(LyricsValidationIssue.versionMismatch);
        return LyricsMatchResult(
          isValid: false,
          confidence: 0.0,
          reason:
              'Version modifier mismatch: query has "${queryVersion ?? 'original'}", candidate has "${candVersion ?? 'original'}"',
          versionScore: 0.0,
          durationDiff: durationDiff,
          durationTier: durationTier,
          issues: issues,
          isProvisional: isProvisional,
        );
      }
      versionScore = 1.0;
    }

    // ── Hard Veto 3: Language Tag Alignment ───────────────────────────────────
    // e.g. "Veezha Veera [Tamil]" vs "Veezha Veera [Hindi]"
    final queryLang = LyricsTitleNormalizer.extractLanguageTag(rawQueryTitle) ??
        (queryAlbum != null
            ? LyricsTitleNormalizer.extractLanguageTag(queryAlbum)
            : null);
    final candLang = LyricsTitleNormalizer.extractLanguageTag(rawCandTitle) ??
        (candidateAlbum != null
            ? LyricsTitleNormalizer.extractLanguageTag(candidateAlbum)
            : null);
    double languageScore = 1.0;

    if (queryLang != null && candLang != null) {
      if (queryLang != candLang) {
        return LyricsMatchResult(
          isValid: false,
          confidence: 0.0,
          reason:
              'Conflicting language tags: query is "$queryLang", candidate is "$candLang"',
          languageScore: 0.0,
        );
      }
      languageScore = 1.0;
    } else if (queryLang != null && candLang == null) {
      // Candidate not explicitly tagged, neutral
      languageScore = 0.9;
    } else if (queryLang == null && candLang != null) {
      // Candidate has a specific language tag while query did not specify one.
      // Infer expected language(s) from canonical artist metadata and veto
      // any conflicting dubbed language tag (e.g. Telugu/Hindi/Malayalam/Kannada
      // for a Tamil-only artist).
      final canonicalLangs =
          SongLanguageClassifier.canonicalLanguagesForArtist(queryArtistName)
              .map((l) => l.toLowerCase())
              .toSet();
      if (canonicalLangs.isNotEmpty && !canonicalLangs.contains(candLang)) {
        return LyricsMatchResult(
          isValid: false,
          confidence: 0.0,
          reason:
              'Language conflict: candidate tagged [$candLang], not in artist canonical languages $canonicalLangs',
          languageScore: 0.0,
        );
      }

      final qArtists = LyricsTitleNormalizer.splitArtists(queryArtistName)
          .map((a) => a.toLowerCase())
          .toSet();
      const tamilOnlyComposers = {
        'sai abhyankkar',
        'yuvan shankar raja',
        'harris jayaraj',
        'hiphop tamizha',
        'vijay antony',
        'g. v. prakash kumar',
        'd. imman',
        'sean roldan',
      };
      const dubbedLangs = {'hindi', 'telugu', 'malayalam', 'kannada'};
      if (dubbedLangs.contains(candLang) &&
          qArtists.any(tamilOnlyComposers.contains)) {
        return LyricsMatchResult(
          isValid: false,
          confidence: 0.0,
          reason:
              'Language conflict: candidate tagged [$candLang] for Tamil composer',
          languageScore: 0.0,
        );
      }
      languageScore = 0.85;
    }

    // ── Scoring: Title Compatibility (evaluated before artist veto) ───────────
    final titleScore = _computeTitleScore(rawQueryTitle, rawCandTitle);
    if (titleScore < 0.50) {
      issues.add(LyricsValidationIssue.titleMismatch);
      return LyricsMatchResult(
        isValid: false,
        confidence: 0.0,
        reason:
            'Title mismatch: similarity ${(titleScore * 100).toStringAsFixed(1)}% is below 50%',
        titleScore: titleScore,
        durationDiff: durationDiff,
        durationTier: durationTier,
        issues: issues,
        isProvisional: isProvisional,
      );
    }

    // ── Hard Veto 4 & Scoring: Artist Compatibility ───────────────────────────
    // Do not bypass conflicting artists for generic single English words
    // (prevents an unrelated English song sharing a title like "Aeroplane"
    // from matching a Tamil film track). Allow a narrow override when:
    //  (a) Both query and candidate share a matching album/film name,
    //      exact/near-exact title (>=0.95), and tight duration (<=5s); OR
    //  (b) Title is a distinctive multi-word or non-English soundtrack title
    //      (e.g. "Alaakaa Loova", "Vazhithunaiye") where YouTube lists the
    //      movie actor instead of the composer, with exact/near-exact title
    //      (>=0.95), tight duration (<=5s), and no language-tag conflict.
    var artistScore = _computeArtistScore(queryArtistName, candidateArtistName);
    final strippedQueryArtists = stripRecordLabels(queryArtistName);
    final strippedCandidateArtists = stripRecordLabels(candidateArtistName);
    final hasMatchingAlbum = _albumsAlign(queryAlbum, candidateAlbum);
    final hasConflictingAlbum = queryAlbum != null &&
        queryAlbum.trim().isNotEmpty &&
        candidateAlbum != null &&
        candidateAlbum.trim().isNotEmpty &&
        !hasMatchingAlbum;
    final hasTightDurationMatch = durationTier == DurationMatchTier.exact ||
        durationTier == DurationMatchTier.close;
    final normQueryForOverride = _cleanTitle(rawQueryTitle);
    final isDistinctiveSoundtrackTitle =
        _isDistinctiveNonGenericTitle(normQueryForOverride);
    final queryCanonicalLangs =
        SongLanguageClassifier.canonicalLanguagesForArtist(queryArtistName)
            .map((l) => l.toLowerCase())
            .toSet();
    final candCanonicalLangs =
        SongLanguageClassifier.canonicalLanguagesForArtist(candidateArtistName)
            .map((l) => l.toLowerCase())
            .toSet();
    final sameIndustrySoundtrack = queryCanonicalLangs.isEmpty ||
        (candCanonicalLangs.isNotEmpty &&
            queryCanonicalLangs.intersection(candCanonicalLangs).isNotEmpty);
    final noLangConflict = queryLang == null ||
        candLang == null ||
        queryLang.toLowerCase() == candLang.toLowerCase();
    final hasAllowableMvDuration = hasTightDurationMatch ||
        durationTier == DurationMatchTier.moderate ||
        durationTier == DurationMatchTier.substantial;
    final allowSoundtrackArtistMismatch = artistScore <= 0.0 &&
        titleScore >= 0.95 &&
        noLangConflict &&
        ((hasMatchingAlbum && hasTightDurationMatch) ||
            (!hasConflictingAlbum &&
                sameIndustrySoundtrack &&
                isDistinctiveSoundtrackTitle &&
                hasAllowableMvDuration));

    if (allowSoundtrackArtistMismatch) {
      artistScore = 0.78;
    } else if (artistScore <= 0.0 &&
        strippedQueryArtists.isNotEmpty &&
        strippedCandidateArtists.isNotEmpty) {
      issues.add(LyricsValidationIssue.artistMismatch);
      return LyricsMatchResult(
        isValid: false,
        confidence: 0.0,
        reason:
            'Conflicting artist: candidate "$candidateArtistName" does not match query "$queryArtistName"',
        artistScore: 0.0,
        durationDiff: durationDiff,
        durationTier: durationTier,
        issues: issues,
        isProvisional: isProvisional,
      );
    }

    // ── Separate Identity Confidence vs Composite Confidence ──────────────────
    // Identity: Title (42%), Artist (42%), Language (10%), Version (6%)
    final identityConfidence = (0.42 * titleScore) +
        (0.42 * artistScore) +
        (0.10 * languageScore) +
        (0.06 * versionScore);

    // Composite: Title (35%), Artist (35%), Duration (15%), Language (10%), Version (5%)
    final totalConfidence = (0.35 * titleScore) +
        (0.35 * artistScore) +
        (0.15 * durationScore) +
        (0.10 * languageScore) +
        (0.05 * versionScore);

    // Require stronger identity confidence when duration divergence is substantial or high.
    final bool isValid;
    final String reason;
    if (durationTier == DurationMatchTier.highUncertainty) {
      isValid = identityConfidence >= highUncertaintyIdentityThreshold;
      reason = isValid
          ? 'Strong identity (${(identityConfidence * 100).toStringAsFixed(1)}%) with high duration uncertainty (${durationDiff!.inSeconds}s)'
          : 'Identity ${(identityConfidence * 100).toStringAsFixed(1)}% insufficient for >${substantialDurationMaxSec}s mismatch';
    } else if (durationTier == DurationMatchTier.substantial) {
      isValid = identityConfidence >= substantialMismatchIdentityThreshold;
      reason = isValid
          ? 'Strong identity (${(identityConfidence * 100).toStringAsFixed(1)}%) with substantial duration mismatch (${durationDiff!.inSeconds}s)'
          : 'Identity ${(identityConfidence * 100).toStringAsFixed(1)}% insufficient for 16-${substantialDurationMaxSec}s mismatch';
    } else {
      isValid = totalConfidence >= acceptanceThreshold;
      reason = isValid
          ? 'Matched with ${(totalConfidence * 100).toStringAsFixed(1)}% confidence'
          : 'Confidence ${(totalConfidence * 100).toStringAsFixed(1)}% below threshold ${(acceptanceThreshold * 100).toStringAsFixed(0)}%';
    }

    return LyricsMatchResult(
      isValid: isValid,
      confidence: totalConfidence,
      reason: reason,
      titleScore: titleScore,
      artistScore: artistScore,
      durationScore: durationScore,
      languageScore: languageScore,
      versionScore: versionScore,
      identityConfidence: identityConfidence,
      durationDiff: durationDiff,
      durationTier: durationTier,
      issues: issues,
      isProvisional: isProvisional,
      needsSyncReview: needsSyncReview,
    );
  }

  /// Backward-compatible boolean validation helper.
  static String? _extractEffectiveVersion(String rawTitle) {
    final base = LyricsTitleNormalizer.extractVersionModifier(rawTitle);
    if (base != null && base.isNotEmpty) return base;
    final lower = rawTitle.toLowerCase();
    if (RegExp(r'\bfemale\b(?:\s*(?:version|ver|vocal|edition))?')
        .hasMatch(lower)) {
      return 'female';
    }
    if (RegExp(r'\bmale\b(?:\s*(?:version|ver|vocal|edition))?')
        .hasMatch(lower)) {
      return 'male';
    }
    if (RegExp(r'\bduet\b(?:\s*(?:version|ver|vocal|edition))?')
        .hasMatch(lower)) {
      return 'duet';
    }
    return null;
  }

  static bool validate({
    required String queryTrackName,
    required String candidateTrackName,
    String queryArtistName = '',
    String candidateArtistName = '',
    Duration? queryDuration,
    Duration? candidateDuration,
  }) {
    final result = evaluateMatch(
      queryTrackName: queryTrackName,
      candidateTrackName: candidateTrackName,
      queryArtistName: queryArtistName,
      candidateArtistName: candidateArtistName,
      queryDuration: queryDuration,
      candidateDuration: candidateDuration,
    );
    return result.isValid;
  }

  /// Splits an artist string and strips known record labels / distributors so
  /// label names (e.g. "Think Music India") are never treated as performers.
  static List<String> stripRecordLabels(String artistField) {
    if (artistField.trim().isEmpty) return const [];
    final rawParts = LyricsTitleNormalizer.splitArtists(artistField);
    final result = <String>[];
    for (final raw in rawParts) {
      final clean = raw.toLowerCase().replaceAll(RegExp(r'\s+'), ' ').trim();
      if (clean.isEmpty) continue;
      if (_knownRecordLabels.contains(clean)) continue;
      // Handle "and" joined names when splitArtists didn't split on " and ".
      if (clean.contains(' and ')) {
        final subParts = clean
            .split(RegExp(r'\s+and\s+'))
            .map((p) => p.trim())
            .where((p) => p.isNotEmpty && !_knownRecordLabels.contains(p));
        result.addAll(subParts);
        continue;
      }
      result.add(clean);
    }
    return result;
  }

  /// Checks whether a normalized title is distinctive enough for a narrow
  /// soundtrack actor-vs-composer override (exact title + <=5s duration).
  /// Single common English words (like "aeroplane", "hello", "love") return
  /// false so unrelated English songs are never accepted without album proof.
  static bool _isDistinctiveNonGenericTitle(String normalizedTitle) {
    final clean = normalizedTitle.trim().toLowerCase();
    if (clean.isEmpty) return false;
    final tokens =
        clean.split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
    if (tokens.length >= 2) {
      // Multi-word titles with >= 9 total chars (e.g. "alaakaa loova", "aathi iva yarraa").
      return clean.length >= 9;
    }
    final word = tokens.first;
    // Non-ASCII / Indic script single-word title is always distinctive.
    if (RegExp(r'[^\x00-\x7F]').hasMatch(word) && word.length >= 4) {
      return true;
    }
    // Single ASCII word must be long (>= 10 chars, e.g. "vazhithunaiye") and
    // not a common English dictionary word.
    const blockedSingleEnglish = {
      'aeroplane',
      'butterfly',
      'beautiful',
      'wonderful',
      'heartbeat',
      'memories',
      'remember',
      'tomorrow',
      'midnight',
      'sunshine',
      'starlight',
      'everything',
      'somewhere',
      'everywhere',
      'happiness',
      'loneliness',
    };
    if (blockedSingleEnglish.contains(word)) return false;
    return word.length >= 11;
  }

  /// Checks whether two album/film strings meaningfully refer to the same release.
  static bool _albumsAlign(String? queryAlbum, String? candidateAlbum) {
    if (queryAlbum == null || candidateAlbum == null) return false;
    final q = _stripNonVersionNoise(_cleanTitle(queryAlbum));
    final c = _stripNonVersionNoise(_cleanTitle(candidateAlbum));
    if (q.length < 3 || c.length < 3) return false;
    if (q == c) return true;
    if (q.contains(c) || c.contains(q)) {
      final shorter = min(q.length, c.length);
      return shorter >= 4;
    }
    return _fuzzySimilarity(q, c) >= 0.85;
  }

  /// Strips LRC timestamp markers (e.g. `[01:23.45]`) and metadata tags.
  static String _stripLrcTags(String text) {
    return text.replaceAll(RegExp(r'\[[^\]]*\]'), ' ').trim();
  }

  /// Detects the dominant script/language of candidate lyric text without
  /// fabricating metadata. Returns `'ta'`, `'te'`, `'hi'`, `'ml'`, `'kn'`,
  /// `'bn'`, `'pa'`, `'en'` (only when natural English prose is detected),
  /// `'latin'`, or `'unknown'`.
  static String detectCandidateScriptLanguage(String text) {
    final cleaned = _stripLrcTags(text);
    if (cleaned.isEmpty) return 'unknown';

    final counts = <String, int>{
      'ta': RegExp(r'[\u0B80-\u0BFF]').allMatches(cleaned).length,
      'te': RegExp(r'[\u0C00-\u0C7F]').allMatches(cleaned).length,
      'kn': RegExp(r'[\u0C80-\u0CFF]').allMatches(cleaned).length,
      'hi': RegExp(r'[\u0900-\u097F]').allMatches(cleaned).length,
      'ml': RegExp(r'[\u0D00-\u0D7F]').allMatches(cleaned).length,
      'bn': RegExp(r'[\u0980-\u09FF]').allMatches(cleaned).length,
      'pa': RegExp(r'[\u0A00-\u0A7F]').allMatches(cleaned).length,
    };
    final latinCount = RegExp(r'[A-Za-z]').allMatches(cleaned).length;
    final totalIndic = counts.values.fold<int>(0, (sum, v) => sum + v);
    final totalLetters = totalIndic + latinCount;
    if (totalLetters == 0) return 'unknown';

    if (totalIndic > 0) {
      String topLang = 'unknown';
      int topCount = 0;
      counts.forEach((lang, count) {
        if (count > topCount) {
          topCount = count;
          topLang = lang;
        }
      });
      if (topCount / totalLetters >= 0.10) {
        return topLang;
      }
    }

    if (latinCount > 0) {
      return looksLikeNaturalEnglishProse(cleaned) ? 'en' : 'latin';
    }
    return 'unknown';
  }

  /// Heuristic detector for natural English prose lyrics so unrelated English
  /// songs are not mistakenly accepted for Indic/regional tracks when artist
  /// identity is not strongly verified.
  static bool looksLikeNaturalEnglishProse(String text) {
    final cleaned = _stripLrcTags(text);
    if (cleaned.isEmpty) return false;

    final indicCount = RegExp(r'[\u0900-\u0DFF]').allMatches(cleaned).length;
    final latinCount = RegExp(r'[A-Za-z]').allMatches(cleaned).length;
    if (latinCount == 0) return false;
    if (indicCount > 0 && indicCount / (indicCount + latinCount) >= 0.10) {
      return false;
    }

    final words = RegExp(r'[A-Za-z]+')
        .allMatches(cleaned.toLowerCase())
        .map((m) => m.group(0)!)
        .toList();
    if (words.length < 12) return false;

    int stopHits = 0;
    final distinctStopHits = <String>{};
    for (final w in words) {
      if (_commonEnglishStopWords.contains(w)) {
        stopHits++;
        distinctStopHits.add(w);
      }
    }
    final ratio = stopHits / words.length;
    return ratio >= 0.22 || distinctStopHits.length >= 6;
  }

  /// Validates whether candidate lyric text is language-compatible with the
  /// expected recording language. Preserves Tamil/Indic-English mixed lyrics
  /// and transliterated lyrics when backed by a strong artist match.
  static bool isLyricLanguageCompatible({
    required String text,
    required String expectedLangCode,
    bool hasStrongArtistMatch = false,
  }) {
    final cleaned = _stripLrcTags(text);
    if (cleaned.isEmpty) return true;

    final lang = expectedLangCode.toLowerCase();
    final counts = <String, int>{
      'ta': RegExp(r'[\u0B80-\u0BFF]').allMatches(cleaned).length,
      'te': RegExp(r'[\u0C00-\u0C7F]').allMatches(cleaned).length,
      'kn': RegExp(r'[\u0C80-\u0CFF]').allMatches(cleaned).length,
      'hi': RegExp(r'[\u0900-\u097F]').allMatches(cleaned).length,
      'ml': RegExp(r'[\u0D00-\u0D7F]').allMatches(cleaned).length,
      'bn': RegExp(r'[\u0980-\u09FF]').allMatches(cleaned).length,
      'pa': RegExp(r'[\u0A00-\u0A7F]').allMatches(cleaned).length,
    };
    final latinCount = RegExp(r'[A-Za-z]').allMatches(cleaned).length;
    final totalIndic = counts.values.fold<int>(0, (sum, v) => sum + v);
    final totalLetters = totalIndic + latinCount;
    if (totalLetters == 0) return true;

    if (counts.containsKey(lang)) {
      final expectedCount = counts[lang]!;
      // Reject if a conflicting Indic script dominates the lyrics.
      for (final entry in counts.entries) {
        if (entry.key == lang) continue;
        if (entry.value > expectedCount && entry.value / totalLetters >= 0.15) {
          return false;
        }
      }

      // Expected script is meaningfully present (allows mixed Indic + English).
      if (expectedCount / totalLetters >= 0.10) {
        return true;
      }

      // Candidate is overwhelmingly Latin/English script.
      if (latinCount / totalLetters >= 0.90) {
        if (hasStrongArtistMatch) return true;
        if (looksLikeNaturalEnglishProse(cleaned)) return false;
      }
      return true;
    }

    if (lang == 'en') {
      if (totalIndic / totalLetters >= 0.30) {
        if (hasStrongArtistMatch && latinCount / totalLetters >= 0.20) {
          return true;
        }
        return false;
      }
    }

    return true;
  }

  /// Computes artist alignment score between 0.0 and 1.0.
  /// Hard 0.0 indicates completely disjoint, conflicting artists.
  static double _computeArtistScore(
      String queryArtist, String candidateArtist) {
    final qArtists = stripRecordLabels(queryArtist);
    final cArtists = stripRecordLabels(candidateArtist);

    if (qArtists.isEmpty || cArtists.isEmpty) {
      // Unspecified artist (or record-label-only credit): neutral baseline
      return 0.65;
    }

    if (qArtists.join(', ') == cArtists.join(', ')) return 1.0;

    // Check exact primary artist match
    final primaryQ = qArtists.first;
    final primaryC = cArtists.first;
    if (primaryQ == primaryC) return 0.95;

    // Check cross-artist match (e.g. "Sai Abhyankkar" in "Sai Abhyankkar & Dhanush")
    for (final q in qArtists) {
      for (final c in cArtists) {
        if (q == c) return 0.90;
        if (q.contains(c) || c.contains(q)) return 0.85;
      }
    }

    // Token intersection on artist names
    final qTokens = qArtists
        .expand((a) => a.split(RegExp(r'\s+')))
        .where((t) => t.length > 2)
        .toSet();
    final cTokens = cArtists
        .expand((a) => a.split(RegExp(r'\s+')))
        .where((t) => t.length > 2)
        .toSet();

    if (qTokens.isNotEmpty && cTokens.isNotEmpty) {
      final intersection = qTokens.intersection(cTokens);
      if (intersection.isNotEmpty) {
        return 0.80;
      }
    }

    // Both artists are non-empty and have zero overlap -> Conflicting artist!
    return 0.0;
  }

  /// Computes title alignment score between 0.0 and 1.0.
  static double _computeTitleScore(String queryTitle, String candidateTitle) {
    final normQuery = _cleanTitle(queryTitle);
    final normCand = _cleanTitle(candidateTitle);

    if (normQuery.isEmpty || normCand.isEmpty) return 0.0;
    if (normQuery == normCand) return 1.0;

    // Check acronym normalized equivalence: e.g. "om special duty" == "o m special duty"
    final acQuery = LyricsTitleNormalizer.normalizeAcronyms(normQuery);
    final acCand = LyricsTitleNormalizer.normalizeAcronyms(normCand);
    if (acQuery == acCand || acQuery == normCand || normQuery == acCand) {
      return 0.98;
    }

    // Check core stripped noise
    final coreQ = _stripNonVersionNoise(normQuery);
    final coreC = _stripNonVersionNoise(normCand);
    if (coreQ == coreC) return 0.95;
    if (coreQ.isNotEmpty && (coreQ == normCand || normQuery == coreC))
      return 0.92;

    // Indic transliteration / phonetic matching
    final hasIndicQ = IndicTransliterator.hasIndicScript(normQuery);
    final hasIndicC = IndicTransliterator.hasIndicScript(normCand);
    if (hasIndicQ || hasIndicC) {
      final latinQ =
          hasIndicQ ? IndicTransliterator.transliterate(normQuery) : normQuery;
      final latinC =
          hasIndicC ? IndicTransliterator.transliterate(normCand) : normCand;

      final stemQ = IndicTransliterator.phoneticStem(latinQ);
      final stemC = IndicTransliterator.phoneticStem(latinC);

      if (stemQ == stemC) return 0.90;
      final stemFuzzy = _fuzzySimilarity(stemQ, stemC);
      if (stemFuzzy >= 0.75) return 0.85;

      final coreStemQ =
          IndicTransliterator.phoneticStem(_stripNonVersionNoise(latinQ));
      final coreStemC =
          IndicTransliterator.phoneticStem(_stripNonVersionNoise(latinC));
      if (coreStemQ == coreStemC) return 0.88;
      if (_fuzzySimilarity(coreStemQ, coreStemC) >= 0.75) return 0.82;
    }

    // Token analysis
    final qTokens = normQuery.split(' ').where((w) => w.length > 1).toSet();
    final cTokens = normCand.split(' ').where((w) => w.length > 1).toSet();

    if (qTokens.isEmpty || cTokens.isEmpty) return 0.0;

    final intersection = qTokens.intersection(cTokens).length;
    final union = qTokens.union(cTokens).length;
    final jaccard = union > 0 ? (intersection / union) : 0.0;

    // Single-word titles require exact match
    if (qTokens.length == 1) {
      if (cTokens.length == 1 && jaccard == 1.0) return 1.0;
      final coreTokens = coreC.split(' ').where((w) => w.length > 1).toSet();
      if (coreTokens.length == 1 && coreTokens.contains(qTokens.first))
        return 0.90;
      return 0.0;
    }

    if (jaccard >= 0.75) return 0.85;
    if (jaccard >= 0.50) return 0.70;

    // Fuzzy string similarity
    final fuzzy = _fuzzySimilarity(normQuery, normCand);
    return fuzzy;
  }

  static String _cleanTitle(String s) {
    final normalized = LyricsTitleNormalizer.normalize(s);
    var str = normalized.toLowerCase();
    str = LyricsTitleNormalizer.stripInvisibleChars(str);
    str = str.replaceAll(RegExp(r'[^\p{L}\p{M}\p{N}\s]', unicode: true), ' ');
    str = LyricsTitleNormalizer.normalizeWhitespace(str);
    return str;
  }

  static String _stripNonVersionNoise(String s) {
    var str = s;
    for (final noise in _nonVersionNoise) {
      str = str.replaceAll(RegExp('\\b$noise\\b', caseSensitive: false), ' ');
    }
    // Strip "from <movie>"
    str = str.replaceAll(
        RegExp(r'\bfrom\s+[a-z0-9\s]+', caseSensitive: false), ' ');
    str = LyricsTitleNormalizer.normalizeWhitespace(str);
    return str;
  }

  static double _fuzzySimilarity(String s1, String s2) {
    if (s1 == s2) return 1.0;
    final maxLen = max(s1.length, s2.length);
    if (maxLen == 0) return 1.0;
    final dist = _levenshtein(s1, s2);
    return 1.0 - (dist / maxLen);
  }

  static int _levenshtein(String s1, String s2) {
    if (s1 == s2) return 0;
    if (s1.isEmpty) return s2.length;
    if (s2.isEmpty) return s1.length;

    List<int> v0 = List<int>.filled(s2.length + 1, 0);
    List<int> v1 = List<int>.filled(s2.length + 1, 0);

    for (int i = 0; i <= s2.length; i++) {
      v0[i] = i;
    }

    for (int i = 0; i < s1.length; i++) {
      v1[0] = i + 1;
      for (int j = 0; j < s2.length; j++) {
        int cost = (s1[i] == s2[j]) ? 0 : 1;
        v1[j + 1] = min(v1[j] + 1, min(v0[j + 1] + 1, v0[j] + cost));
      }
      for (int j = 0; j <= s2.length; j++) {
        v0[j] = v1[j];
      }
    }

    return v1[s2.length];
  }
}
