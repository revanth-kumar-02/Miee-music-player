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
      final qMarkedInst =
          qLower.contains('instrumental') || qLower.contains('bgm') || queryIsInstrumental;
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
        (queryAlbum != null ? LyricsTitleNormalizer.extractLanguageTag(queryAlbum) : null);
    final candLang = LyricsTitleNormalizer.extractLanguageTag(rawCandTitle) ??
        (candidateAlbum != null ? LyricsTitleNormalizer.extractLanguageTag(candidateAlbum) : null);
    double languageScore = 1.0;

    if (queryLang != null && candLang != null) {
      if (queryLang != candLang) {
        return LyricsMatchResult(
          isValid: false,
          confidence: 0.0,
          reason: 'Conflicting language tags: query is "$queryLang", candidate is "$candLang"',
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

    // ── Hard Veto 4 & Scoring: Artist Compatibility ───────────────────────────
    final artistScore = _computeArtistScore(queryArtistName, candidateArtistName);
    if (artistScore <= 0.0 && queryArtistName.trim().isNotEmpty && candidateArtistName.trim().isNotEmpty) {
      issues.add(LyricsValidationIssue.artistMismatch);
      return LyricsMatchResult(
        isValid: false,
        confidence: 0.0,
        reason: 'Conflicting artist: candidate "$candidateArtistName" does not match query "$queryArtistName"',
        artistScore: 0.0,
        durationDiff: durationDiff,
        durationTier: durationTier,
        issues: issues,
        isProvisional: isProvisional,
      );
    }

    // ── Scoring: Title Compatibility ──────────────────────────────────────────
    final titleScore = _computeTitleScore(rawQueryTitle, rawCandTitle);
    if (titleScore < 0.50) {
      issues.add(LyricsValidationIssue.titleMismatch);
      return LyricsMatchResult(
        isValid: false,
        confidence: 0.0,
        reason: 'Title mismatch: similarity ${(titleScore * 100).toStringAsFixed(1)}% is below 50%',
        titleScore: titleScore,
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
    if (RegExp(r'\bfemale\b(?:\s*(?:version|ver|vocal|edition))?').hasMatch(lower)) {
      return 'female';
    }
    if (RegExp(r'\bmale\b(?:\s*(?:version|ver|vocal|edition))?').hasMatch(lower)) {
      return 'male';
    }
    if (RegExp(r'\bduet\b(?:\s*(?:version|ver|vocal|edition))?').hasMatch(lower)) {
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

  /// Computes artist alignment score between 0.0 and 1.0.
  /// Hard 0.0 indicates completely disjoint, conflicting artists.
  static double _computeArtistScore(String queryArtist, String candidateArtist) {
    final cleanQ = queryArtist.trim().toLowerCase();
    final cleanC = candidateArtist.trim().toLowerCase();

    if (cleanQ.isEmpty || cleanC.isEmpty) {
      // Unspecified artist: neutral baseline
      return 0.65;
    }

    if (cleanQ == cleanC) return 1.0;

    final qArtists = LyricsTitleNormalizer.splitArtists(queryArtist)
        .map((a) => a.toLowerCase().trim())
        .where((a) => a.isNotEmpty)
        .toList();
    final cArtists = LyricsTitleNormalizer.splitArtists(candidateArtist)
        .map((a) => a.toLowerCase().trim())
        .where((a) => a.isNotEmpty)
        .toList();

    if (qArtists.isEmpty || cArtists.isEmpty) return 0.65;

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
    final qTokens = qArtists.expand((a) => a.split(RegExp(r'\s+'))).where((t) => t.length > 2).toSet();
    final cTokens = cArtists.expand((a) => a.split(RegExp(r'\s+'))).where((t) => t.length > 2).toSet();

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
    if (coreQ.isNotEmpty && (coreQ == normCand || normQuery == coreC)) return 0.92;

    // Indic transliteration / phonetic matching
    final hasIndicQ = IndicTransliterator.hasIndicScript(normQuery);
    final hasIndicC = IndicTransliterator.hasIndicScript(normCand);
    if (hasIndicQ || hasIndicC) {
      final latinQ = hasIndicQ ? IndicTransliterator.transliterate(normQuery) : normQuery;
      final latinC = hasIndicC ? IndicTransliterator.transliterate(normCand) : normCand;

      final stemQ = IndicTransliterator.phoneticStem(latinQ);
      final stemC = IndicTransliterator.phoneticStem(latinC);

      if (stemQ == stemC) return 0.90;
      final stemFuzzy = _fuzzySimilarity(stemQ, stemC);
      if (stemFuzzy >= 0.75) return 0.85;

      final coreStemQ = IndicTransliterator.phoneticStem(_stripNonVersionNoise(latinQ));
      final coreStemC = IndicTransliterator.phoneticStem(_stripNonVersionNoise(latinC));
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
      if (coreTokens.length == 1 && coreTokens.contains(qTokens.first)) return 0.90;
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
    str = str.replaceAll(RegExp(r'\bfrom\s+[a-z0-9\s]+', caseSensitive: false), ' ');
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
