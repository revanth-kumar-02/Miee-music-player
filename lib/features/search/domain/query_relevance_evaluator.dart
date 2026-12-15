import '../../onboarding/data/artist_discovery_repository.dart';
import '../../onboarding/domain/artist_model.dart';
import '../../youtube/domain/youtube_model.dart';
import 'search_deduplicator.dart';
import 'search_diagnostics.dart';

class RelevanceEvaluation {
  final bool accepted;
  final String matchType;
  final List<String> matchedTokens;
  final double score;
  final String? rejectionReason;

  const RelevanceEvaluation({
    required this.accepted,
    required this.matchType,
    this.matchedTokens = const [],
    this.score = 0.0,
    this.rejectionReason,
  });
}

/// Evaluates relevance between search queries and music candidate items.
///
/// Prevents irrelevant search results (e.g., Apple iTunes returning unrelated
/// global tracks like Sia or Drake for queries like "OM All Songs Tamil") from
/// leaking into search results or being misidentified as canonical tracks.
class QueryRelevanceEvaluator {
  /// Common collection / discography stop words that indicate intent rather than
  /// track titles.
  static final Set<String> collectionStopWords = {
    'all',
    'song',
    'songs',
    'hit',
    'hits',
    'jukebox',
    'album',
    'audio',
    'video',
    'collection',
    'discography',
    'best',
    'top',
    'full',
    'ost',
    'theme',
    'track',
    'tracks',
    'of',
    'the',
    'movie',
    'movies',
    'film',
    'films',
    'soundtrack',
    'bgm',
    'motion',
    'picture',
    'cinema',
  };

  /// Common language markers that indicate target language / regional music.
  static final Set<String> languageMarkers = {
    'tamil',
    'telugu',
    'hindi',
    'malayalam',
    'kannada',
    'punjabi',
    'bengali',
    'marathi',
    'english',
    'spanish',
    'korean',
    'japanese',
  };

  static const Set<String> _descriptiveTokens = {
    'trending',
    'latest',
    'new',
    'top',
    'popular',
    'viral',
    'chart',
    'charts',
    'hit',
    'hits',
    'acoustic',
    'unplugged',
    'lofi',
    'chill',
    'chillout',
    'beats',
    'melody',
    'melodies',
    'romantic',
    'love',
    'sad',
    'party',
    'dance',
    'workout',
    'gym',
    'study',
    'sleep',
    'focus',
    'relax',
    'relaxing',
    'ambient',
    'instrumental',
    'pop',
    'rock',
    'jazz',
    'classical',
    'indie',
    'folk',
    'hiphop',
    'rap',
    'electronic',
    'edm',
    'devotional',
    'bhajan',
    'sufi',
    'retro',
    'evergreen',
    'mashup',
    'vibes',
    'international',
    'global',
  };

  static const Set<String> _descriptiveLanguageTokens = {
    'tamil',
    'hindi',
    'english',
    'telugu',
    'malayalam',
    'kannada',
    'punjabi',
    'bengali',
    'marathi',
  };

  static const Set<String> _descriptiveSuffixTokens = {
    'songs',
    'song',
    'tracks',
    'track',
    'music',
    'mix',
  };

  /// Returns true when [query] is a descriptive genre/mood/chart/activity
  /// music search (e.g. "Trending Hit Songs", "Chill Lofi Beats",
  /// "Tamil Melody Songs") rather than a specific song, artist, or movie.
  static bool isDescriptiveMusicQuery(String query) {
    final lower = query.trim().toLowerCase();
    if (lower.isEmpty) return false;
    final tokens = _tokenize(lower);
    if (tokens.length < 2) return false;

    const movieOrAlbumMarkers = {
      'movie',
      'movies',
      'soundtrack',
      'ost',
      'bgm',
      'album',
      'from',
    };
    if (tokens.any(movieOrAlbumMarkers.contains)) return false;

    bool hasDescriptor = false;
    for (final t in tokens) {
      if (_descriptiveTokens.contains(t)) {
        hasDescriptor = true;
        continue;
      }
      if (_descriptiveLanguageTokens.contains(t) ||
          _descriptiveSuffixTokens.contains(t) ||
          RegExp(r'^(19|20)\d{2}$').hasMatch(t)) {
        continue;
      }
      // Contains a specific entity/artist/title token (e.g. "anirudh", "scene")
      return false;
    }
    return hasDescriptor;
  }

  /// Detects whether the query has collection / jukebox / discography intent.
  static bool isCollectionQuery(String query) {
    final lower = query.toLowerCase();
    final tokens = _tokenize(lower);
    for (final token in tokens) {
      if (token == 'all' ||
          token == 'songs' ||
          token == 'jukebox' ||
          token == 'discography' ||
          token == 'hits' ||
          token == 'hit' ||
          token == 'collection' ||
          token == 'movie' ||
          token == 'movies' ||
          token == 'soundtrack' ||
          token == 'ost' ||
          token == 'bgm') {
        return true;
      }
    }
    return lower.contains('all song') ||
        lower.contains('all songs') ||
        lower.contains('audio songs') ||
        lower.contains('video songs') ||
        lower.contains('best of');
  }

  /// Extracts core search entities by removing collection stopwords and optional
  /// release-year or soundtrack-title qualifiers while preserving language markers.
  static String extractCoreEntity(String query) {
    final lower = query.toLowerCase();
    final tokens = _tokenize(lower);
    final core = tokens.where((t) => !collectionStopWords.contains(t)).toList();
    if (core.isEmpty) return query.trim();
    final refined = _stripSoundtrackQualifiers(core, tokens);
    return refined.join(' ');
  }

  static final RegExp _releaseYearRegex = RegExp(r'^(?:19|20)\d{2}$');

  static const Set<String> _soundtrackContextTokens = {
    'song',
    'songs',
    'track',
    'tracks',
    'music',
    'ost',
    'bgm',
    'soundtrack',
    'theme',
    'movie',
    'movies',
    'film',
    'films',
  };

  /// Removes optional release-year modifiers (e.g. "2025" in "Dude 2025 songs")
  /// and modifier "title" (e.g. "Dude title song") ONLY when other entity tokens
  /// remain, preserving standalone year titles like "1999" or "2024".
  static List<String> _stripSoundtrackQualifiers(
    List<String> core,
    List<String> allQueryTokens,
  ) {
    if (core.length <= 1) return core;
    final hasNonYearEntity = core.any(
      (t) => !_releaseYearRegex.hasMatch(t) && !languageMarkers.contains(t),
    );
    var refined = hasNonYearEntity
        ? core.where((t) => !_releaseYearRegex.hasMatch(t)).toList()
        : core;
    if (refined.isEmpty) return core;

    final hasSoundtrackContext =
        allQueryTokens.any(_soundtrackContextTokens.contains);
    if (hasSoundtrackContext && refined.length > 1) {
      final nonTitle = refined.where((t) => t != 'title').toList();
      if (nonTitle.isNotEmpty) {
        refined = nonTitle;
      }
    }
    return refined;
  }

  static List<String> _effectiveQueryTokens(String cleanQuery) {
    final queryTokens = _tokenize(cleanQuery);
    if (queryTokens.isEmpty) return const [];
    final coreTokens =
        queryTokens.where((t) => !collectionStopWords.contains(t)).toList();
    final base = coreTokens.isNotEmpty ? coreTokens : queryTokens;
    return _stripSoundtrackQualifiers(base, queryTokens);
  }

  static ({Set<String> tokens, String combined}) _candidateMatchFields(
    YouTubeVideo candidate,
  ) {
    final candidateTitle =
        (candidate.canonicalTitle ?? candidate.title).toLowerCase();
    final candidateArtist =
        (candidate.canonicalArtist ?? candidate.channelTitle).toLowerCase();
    final candidateRawTitle = (candidate.rawTitle ?? '').toLowerCase();
    final candidateRawChannel = (candidate.rawChannelTitle ?? '').toLowerCase();
    final candidateAlbum = (candidate.albumName ?? '').toLowerCase();

    final tokens = <String>{
      ..._tokenize(candidateTitle),
      ..._tokenize(candidateArtist),
      ..._tokenize(candidateAlbum),
      if (candidateRawTitle.isNotEmpty) ..._tokenize(candidateRawTitle),
      if (candidateRawChannel.isNotEmpty) ..._tokenize(candidateRawChannel),
    };
    final combined =
        '$candidateTitle $candidateArtist $candidateAlbum $candidateRawTitle $candidateRawChannel';
    return (tokens: tokens, combined: combined);
  }

  /// Tokenizes a string into alphanumeric lower-case words, including collapsed
  /// single-letter initials (e.g. 'a', 'r' produces 'ar' to match 'AR Rahman' vs 'A.R. Rahman').
  /// Supports Unicode letters, marks, and numbers.
  static List<String> _tokenize(String input) {
    final words = input
        .toLowerCase()
        .replaceAll(RegExp(r'[^\p{L}\p{N}\p{M}\s]', unicode: true), ' ')
        .split(RegExp(r'\s+'))
        .where((t) => t.isNotEmpty)
        .toList();
    final combined = <String>[...words];
    for (int i = 0; i < words.length - 1; i++) {
      if (words[i].length == 1 && words[i + 1].length == 1) {
        combined.add('${words[i]}${words[i + 1]}');
      }
    }
    return combined;
  }

  /// Checks whether [token] matches as a complete word/token in [candidateTokens]
  /// or with strict word-boundary matching in [candidateCombined].
  ///
  /// Prevents short tokens (<= 3 chars such as 'om', 'dj', 'in', 'on') from
  /// matching substrings of unrelated words (e.g., 'om' inside 'from', 'tom', 'homeland').
  /// Generates conservative phonetic/transliteration keys for Romanized
  /// multilingual song tokens (e.g. "paathi" <-> "pathi", "naan" <-> "naa")
  /// while preserving strict isolation for short tokens (< 3 chars).
  static Set<String> transliterationKeys(String token) {
    final t = token.trim().toLowerCase();
    if (t.isEmpty) return const {};
    final keys = <String>{t};
    if (t.length < 3) return keys;

    // Indic long-vowel nasal ending: "naan" <-> "naa", "thaan" <-> "thaa"
    if (t.endsWith('aan') && t.length >= 4) {
      keys.add(t.substring(0, t.length - 1));
    } else if (t.endsWith('aa') && t.length >= 3) {
      keys.add('${t}n');
    }

    // Collapse consecutive doubled letters (e.g. "paathi" -> "pathi",
    // "vaanam" -> "vanam") only for tokens >= 4 chars whose collapsed form >= 3 chars.
    if (t.length >= 4) {
      final collapsed = t.replaceAllMapped(
        RegExp(r'([\p{L}\p{N}])\1+', unicode: true),
        (m) => m.group(1)!,
      );
      if (collapsed.length >= 3) {
        keys.add(collapsed);
        if (t.endsWith('aan') && collapsed.endsWith('an')) {
          keys.add('${collapsed.substring(0, collapsed.length - 1)}a');
        }
      }
    }

    return keys;
  }

  /// Returns the subset of [effectiveTokens] matched in [candidateTokens] or
  /// [candidateCombined], including adjacent compound joins (e.g. "first strike" <-> "firststrike").
  static Set<String> _matchedTokenSet(
    List<String> effectiveTokens,
    Set<String> candidateTokens,
    String candidateCombined,
  ) {
    final matched = <String>{};
    for (int i = 0; i < effectiveTokens.length; i++) {
      final token = effectiveTokens[i];
      if (_matchesToken(token, candidateTokens, candidateCombined)) {
        matched.add(token);
      }
      if (i + 1 < effectiveTokens.length) {
        final next = effectiveTokens[i + 1];
        if (token.length >= 2 && next.length >= 2) {
          final joined = '$token$next';
          if (candidateTokens.contains(joined) ||
              _matchesToken(joined, candidateTokens, candidateCombined)) {
            matched.add(token);
            matched.add(next);
          }
        }
      }
    }
    return matched;
  }

  static bool _matchesToken(
    String token,
    Set<String> candidateTokens,
    String candidateCombined,
  ) {
    if (candidateTokens.contains(token)) return true;
    final tokenKeys = transliterationKeys(token);
    for (final cand in candidateTokens) {
      final candKeys = transliterationKeys(cand);
      if (tokenKeys.any(candKeys.contains)) {
        return true;
      }
    }
    if (token.length <= 3) {
      // Short tokens must match as whole tokens to avoid accidental sub-word matches
      return false;
    }
    // For longer tokens (>= 4 chars), allow word-boundary matching
    final pattern = RegExp(
      r'(^|\s|[^\p{L}\p{N}\p{M}])' +
          RegExp.escape(token) +
          r'($|\s|[^\p{L}\p{N}\p{M}])',
      unicode: true,
    );
    return pattern.hasMatch(candidateCombined);
  }

  /// Known artist spelling variants and canonical aliases for multilingual/global artists.
  static final Map<String, Set<String>> _artistAliasGroups = {
    'arrahman': {
      'a r rahman',
      'ar rahman',
      'a r rehman',
      'ar rehman',
      'rahman'
    },
    'anirudhravichander': {'anirudh ravichander', 'anirudh'},
    'yuvanshankarraja': {'yuvan shankar raja', 'yuvan', 'ysr'},
    'spbalasubrahmanyam': {
      's p balasubrahmanyam',
      'sp balasubrahmanyam',
      'spb'
    },
    'ilaiyaraaja': {'ilaiyaraaja', 'ilaiyaraja', 'ilayaraja'},
    'saiabhyankkar': {'sai abhyankkar', 'sai abhyankar'},
    'santhoshnarayanan': {'santhosh narayanan', 'sana'},
    'arijitsingh': {'arijit singh', 'arijit'},
    'shreyaghoshal': {'shreya ghoshal'},
    'harrisjayaraj': {'harris jayaraj'},
    'gvprakashkumar': {'g v prakash kumar', 'gv prakash kumar', 'gv prakash'},
  };

  static String _normArtistKey(String input) => input
      .toLowerCase()
      .replaceAll(RegExp(r'\s*-\s*topic\s*$', caseSensitive: false), '')
      .replaceAll(RegExp(r'[\.\,\-\–\—]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _compactAlphaNum(String input) => input
      .toLowerCase()
      .replaceAll(RegExp(r'[^\p{L}\p{N}]', unicode: true), '');

  static Set<String> expandArtistAliases(String artistName) {
    final norm = _normArtistKey(artistName);
    final compact = _compactAlphaNum(norm);
    final result = <String>{
      if (norm.isNotEmpty) norm,
      if (compact.isNotEmpty) compact
    };
    for (final entry in _artistAliasGroups.entries) {
      if (entry.key == compact ||
          entry.value.any((a) => a == norm || _compactAlphaNum(a) == compact)) {
        result.add(entry.key);
        result.addAll(entry.value);
        result.addAll(entry.value.map(_compactAlphaNum));
      }
    }
    return result;
  }

  /// Splits featured and collaborating artist strings into individual credited artists,
  /// always keeping the intact full artist name first (preserves bands like "She & Him").
  static List<String> extractCreditedArtists(String artistField) {
    final clean = artistField.trim();
    if (clean.isEmpty) return const [];
    final credits = <String>[clean];
    final splitRegex = RegExp(
      r'\s*(?:,|/|&|\||\bfeat\.?\b|\bft\.?\b|\bfeaturing\b|\bwith\b|\bx\b|\bvs\.?)\s*',
      caseSensitive: false,
    );
    if (splitRegex.hasMatch(clean)) {
      for (final part in clean.split(splitRegex)) {
        final trimmed = part.trim();
        if (trimmed.isNotEmpty && !credits.contains(trimmed)) {
          credits.add(trimmed);
        }
      }
    }
    return credits;
  }

  /// Checks whether [candidateArtistField] matches [expectedArtist] via exact match,
  /// normalized match, alias expansion, or collaborating/featured credit match.
  static bool matchesCreditedArtist(
    String candidateArtistField,
    String expectedArtist, {
    String? titleOrCredits,
  }) {
    final cleanExpected = _normArtistKey(expectedArtist);
    if (cleanExpected.isEmpty) return false;
    final expectedAliases = expandArtistAliases(cleanExpected);

    final creditedList = extractCreditedArtists(candidateArtistField);
    for (final credit in creditedList) {
      final normCredit = _normArtistKey(credit);
      final compactCredit = _compactAlphaNum(normCredit);
      if (normCredit.isEmpty) continue;
      if (expectedAliases.contains(normCredit) ||
          (compactCredit.isNotEmpty &&
              expectedAliases.contains(compactCredit))) {
        return true;
      }
    }

    // Check explicit featured/collaboration credits embedded in song title
    // (e.g. "Song (feat. ArtistName)", "Song - Movie | Music: ArtistName")
    if (titleOrCredits != null && titleOrCredits.trim().isNotEmpty) {
      final titleNorm = _normArtistKey(titleOrCredits);
      for (final alias in expectedAliases) {
        if (alias.length < 3) continue;
        final escaped = RegExp.escape(alias);
        final creditContextPattern = RegExp(
          '(?:\\b(?:feat\\.?|ft\\.?|featuring|with|by|music|composer|singer|singers)\\b[^\\|\\)]*\\b$escaped\\b|\\b$escaped\\b\\s*(?:,|&|x|\\|))',
          caseSensitive: false,
        );
        if (creditContextPattern.hasMatch(titleNorm)) {
          return true;
        }
      }
    }

    return false;
  }

  /// Evaluates whether [candidate] has sufficient semantic relevance to [query],
  /// enforcing artist relevance whenever [expectedArtist] is targeted by the query.
  static bool isCandidateRelevant(
    YouTubeVideo candidate, {
    required String query,
    QueryIntent? intent,
    String? expectedArtist,
  }) {
    final cleanQuery = query.trim().toLowerCase();
    if (cleanQuery.isEmpty) return true;

    if (isDescriptiveMusicQuery(cleanQuery)) {
      return candidate.title.trim().isNotEmpty;
    }

    final effectiveTokens = _effectiveQueryTokens(cleanQuery);
    if (effectiveTokens.isEmpty) return true;
    final candidateTitle =
        (candidate.canonicalTitle ?? candidate.title).toLowerCase();
    final candidateArtist =
        (candidate.canonicalArtist ?? candidate.channelTitle).toLowerCase();
    final candidateRawArtist =
        (candidate.rawChannelTitle ?? candidate.channelTitle).toLowerCase();
    final candidateRawTitle =
        (candidate.rawTitle ?? candidate.title).toLowerCase();

    // Strict artist gate when caller identified an explicit artist target for this query:
    // Matching title tokens alone cannot override an unrelated artist.
    if (expectedArtist != null && expectedArtist.trim().isNotEmpty) {
      final artistMatched = matchesCreditedArtist(
            candidateArtist,
            expectedArtist,
            titleOrCredits: candidateRawTitle,
          ) ||
          (candidateRawArtist != candidateArtist &&
              matchesCreditedArtist(
                candidateRawArtist,
                expectedArtist,
                titleOrCredits: candidateRawTitle,
              ));
      if (!artistMatched) {
        return false;
      }
    }

    final matchFields = _candidateMatchFields(candidate);
    final candidateTokens = matchFields.tokens;
    final candidateCombined = matchFields.combined;

    // 1. Exact or whole-phrase match (for queries >= 4 chars) in title
    if (cleanQuery.length >= 4 && candidateTitle.contains(cleanQuery)) {
      return true;
    }

    // 2. Exact match of core entity in title (when coreEntity >= 4 chars)
    final coreEntity = extractCoreEntity(cleanQuery);
    if (coreEntity.length >= 4 && candidateTitle.contains(coreEntity)) {
      return true;
    }

    // 3. Token containment check (with adjacent compound matching)
    final matchedTokens =
        _matchedTokenSet(effectiveTokens, candidateTokens, candidateCombined);
    int matchCount = effectiveTokens.where(matchedTokens.contains).length;

    // If query has language marker (e.g. "tamil"), require strong coverage of non-language tokens
    final queryHasLanguage =
        effectiveTokens.any((t) => languageMarkers.contains(t));
    if (queryHasLanguage && effectiveTokens.length > 1) {
      final nonLangTokens =
          effectiveTokens.where((t) => !languageMarkers.contains(t)).toList();
      if (nonLangTokens.isEmpty) return true;
      int nonLangMatches = 0;
      for (final t in nonLangTokens) {
        if (matchedTokens.contains(t)) {
          nonLangMatches++;
        }
      }
      final required =
          nonLangTokens.length == 1 ? 1 : (nonLangTokens.length * 0.65).ceil();
      return nonLangMatches >= required;
    }

    // For single-word queries, direct token match or substring match required
    if (effectiveTokens.length == 1) {
      final singleToken = effectiveTokens.first;
      return matchedTokens.contains(singleToken) ||
          candidateTitle.contains(singleToken) ||
          candidateArtist.contains(singleToken);
    }

    // For multi-token queries (>= 2 effective tokens):
    if (effectiveTokens.length >= 2) {
      // Deduplicate repeated chorus words (e.g. "pathi nee pathi naa" -> ['pathi', 'nee', 'naa'])
      final uniqueTokens = <String>[];
      for (final t in effectiveTokens) {
        if (!uniqueTokens.contains(t)) {
          uniqueTokens.add(t);
        }
      }
      int uniqueMatchCount = 0;
      for (final t in uniqueTokens) {
        if (matchedTokens.contains(t)) {
          uniqueMatchCount++;
        }
      }

      if (uniqueTokens.length == 1) {
        return uniqueMatchCount >= 1;
      }

      final firstToken = uniqueTokens.first;
      final hasFirstToken = matchedTokens.contains(firstToken);

      // If the candidate has 100% full query coverage, it is unconditionally relevant
      if (uniqueMatchCount >= uniqueTokens.length) {
        return true;
      }

      // If missing the leading entity token, reject unless it's a generic collection stopword
      // or the candidate explicitly matches expectedArtist / alias
      if (!hasFirstToken && !collectionStopWords.contains(firstToken)) {
        return false;
      }

      // Require >= 65% of effective tokens (prevents 1-of-2 partial token collisions)
      return uniqueMatchCount >= (uniqueTokens.length * 0.65).ceil();
    }

    return matchCount >= (effectiveTokens.length / 2).ceil();
  }

  /// Evaluates song relevance with explainable diagnostics recorded in [SearchDiagnostics].
  static RelevanceEvaluation evaluateSongRelevance(
    YouTubeVideo candidate, {
    required String query,
    QueryIntent? intent,
    String? expectedArtist,
  }) {
    final cleanQuery =
        query.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    final queryTokens = _effectiveQueryTokens(cleanQuery);
    final title = (candidate.canonicalTitle ?? candidate.title);
    final artist = (candidate.canonicalArtist ?? candidate.channelTitle);
    final album = candidate.albumName ?? '';
    final matchFields = _candidateMatchFields(candidate);
    final matched = _matchedTokenSet(
      queryTokens,
      matchFields.tokens,
      matchFields.combined,
    ).toList();

    final accepted = isCandidateRelevant(
      candidate,
      query: query,
      intent: intent,
      expectedArtist: expectedArtist,
    );
    final matchType = !accepted
        ? 'rejected'
        : (title.toLowerCase() == cleanQuery
            ? 'exact_title'
            : (matched.length >= queryTokens.length
                ? 'full_token_coverage'
                : 'partial_token_match'));
    final score = accepted
        ? (title.toLowerCase() == cleanQuery
            ? 100.0
            : 50.0 + matched.length * 15.0)
        : 0.0;
    final reason = accepted
        ? null
        : (expectedArtist != null &&
                !matchesCreditedArtist(artist, expectedArtist,
                    titleOrCredits: candidate.rawTitle ?? title)
            ? 'artist_mismatch'
            : 'insufficient_token_overlap (${matched.length}/${queryTokens.length})');

    SearchDiagnostics().recordRelevanceDecision(
      RelevanceDecisionRecord(
        videoId: candidate.id,
        title: candidate.rawTitle ?? title,
        category: 'song',
        artist: candidate.rawChannelTitle ?? artist,
        album: album,
        duration: candidate.duration,
        provider: candidate.metadataProvider ?? 'youtube',
        normalizedQuery: cleanQuery,
        matchedTokens: matched,
        matchType: matchType,
        score: score,
        accepted: accepted,
        rejectionReason: reason,
        stage: 'relevance_evaluator',
      ),
    );
    return RelevanceEvaluation(
      accepted: accepted,
      matchType: matchType,
      matchedTokens: matched,
      score: score,
      rejectionReason: reason,
    );
  }

  /// Category-aware album relevance check.
  ///
  /// Rejects fuzzy iTunes homonym albums (e.g. "Athiran" when searching "aathiram")
  /// unless the album title genuinely matches the query tokens/transliteration,
  /// belongs to an explicitly targeted artist, or contains a verified song match.
  static RelevanceEvaluation evaluateAlbumRelevance(
    ArtistAlbum album, {
    required String query,
    String? targetedArtist,
    List<String> matchedSongAlbums = const [],
  }) {
    final cleanQuery =
        query.trim().replaceAll(RegExp(r'\s+'), ' ').toLowerCase();
    if (cleanQuery.isEmpty) {
      return const RelevanceEvaluation(
          accepted: true, matchType: 'empty_query');
    }

    final coreQuery = extractCoreEntity(cleanQuery);
    final queryTokens = _tokenize(coreQuery.isNotEmpty ? coreQuery : cleanQuery)
        .where((t) => !collectionStopWords.contains(t))
        .toList();
    final effectiveTokens =
        queryTokens.isNotEmpty ? queryTokens : _tokenize(cleanQuery);

    final albumTitleLower = album.title.trim().toLowerCase();
    final albumTitleTokens = _tokenize(albumTitleLower).toSet();

    // 1. Exact or full-token album title match (using strict transliterationKeys)
    final matchedTitleTokens = _matchedTokenSet(
      effectiveTokens,
      albumTitleTokens,
      albumTitleLower,
    ).toList();

    bool accepted = false;
    String matchType = 'rejected';
    double score = 0.0;
    String? rejectionReason;

    if (albumTitleLower == cleanQuery || albumTitleLower == coreQuery) {
      accepted = true;
      matchType = 'exact_album_title';
      score = 100.0;
    } else if (effectiveTokens.isNotEmpty &&
        matchedTitleTokens.length >=
            (effectiveTokens.length == 1
                ? 1
                : (effectiveTokens.length * 0.65).ceil())) {
      accepted = true;
      matchType = 'album_title_token_match';
      score = 70.0 + matchedTitleTokens.length * 10.0;
    } else if (targetedArtist != null &&
        targetedArtist.trim().isNotEmpty &&
        matchesCreditedArtist(album.artistName, targetedArtist)) {
      accepted = true;
      matchType = 'targeted_artist_discography';
      score = 65.0;
    } else if (matchedSongAlbums.any((sa) {
      final saLower = sa.trim().toLowerCase();
      return saLower.isNotEmpty &&
          (saLower == albumTitleLower ||
              albumTitleLower.contains(saLower) ||
              saLower.contains(albumTitleLower));
    })) {
      accepted = true;
      matchType = 'contains_matched_song';
      score = 60.0;
    } else {
      rejectionReason =
          'album_title_and_artist_mismatch ("${album.title}" by "${album.artistName}" for "$cleanQuery")';
    }

    SearchDiagnostics().recordRelevanceDecision(
      RelevanceDecisionRecord(
        title: album.title,
        category: 'album',
        artist: album.artistName,
        album: album.title,
        provider: album.id.startsWith('itunes_') ? 'itunes' : 'deezer',
        normalizedQuery: cleanQuery,
        matchedTokens: matchedTitleTokens,
        matchType: matchType,
        score: score,
        accepted: accepted,
        rejectionReason: rejectionReason,
      ),
    );

    return RelevanceEvaluation(
      accepted: accepted,
      matchType: matchType,
      matchedTokens: matchedTitleTokens,
      score: score,
      rejectionReason: rejectionReason,
    );
  }

  /// Checks whether [candidate] has 100% token coverage for the effective tokens in [query]
  /// across its title, artist, or album.
  static bool hasFullQueryCoverage(
    YouTubeVideo candidate, {
    required String query,
  }) {
    final cleanQuery = query.trim().toLowerCase();
    if (cleanQuery.isEmpty) return true;

    if (isDescriptiveMusicQuery(cleanQuery)) {
      return candidate.title.trim().isNotEmpty;
    }
    final effectiveTokens = _effectiveQueryTokens(cleanQuery);
    if (effectiveTokens.isEmpty) return true;

    final matchFields = _candidateMatchFields(candidate);
    final matchedTokens = _matchedTokenSet(
      effectiveTokens,
      matchFields.tokens,
      matchFields.combined,
    );
    for (final token in effectiveTokens) {
      if (!matchedTokens.contains(token)) {
        return false;
      }
    }
    return true;
  }

  /// Validates whether a candidate artist is genuinely relevant to the query.
  /// Avoids raw short-substring collisions while supporting full names, multi-artist
  /// credits, and known artist aliases.
  static bool isArtistRelevant(String artistName, {required String query}) {
    final cleanQuery = _normArtistKey(query);
    final artistNorm = _normArtistKey(artistName);

    if (cleanQuery.isEmpty || artistNorm.isEmpty) return false;
    if (matchesCreditedArtist(artistName, cleanQuery)) return true;

    final queryTokens = _tokenize(cleanQuery);
    final coreTokens =
        queryTokens.where((t) => !collectionStopWords.contains(t)).toList();
    final effectiveTokens = coreTokens.isNotEmpty ? coreTokens : queryTokens;
    if (effectiveTokens.isEmpty) return false;

    final artistTokens = _tokenize(artistNorm).toSet();

    // Check exact/alias token match when query is a single word (never substring/prefix collision like "Aria" -> "Ariana")
    if (effectiveTokens.length == 1) {
      final qTok = effectiveTokens.first;
      return artistTokens.contains(qTok);
    }

    // For multi-word queries (e.g. "Lana Del Rey"), require all core tokens
    // to appear in artistTokens (or query itself contains the artist's full name)
    final allInArtist = effectiveTokens.every((t) => artistTokens.contains(t));
    if (allInArtist) return true;

    final artistCore = artistTokens.where((t) => t.length >= 2).toList();
    if (artistCore.isNotEmpty &&
        artistCore.every((t) => effectiveTokens.contains(t))) {
      return true;
    }

    return false;
  }

  /// Identifies if [query] directly targets a specific verified, prominent artist
  /// from [artists] (or curated catalog), returning that canonical artist name if matched.
  ///
  /// Requires the matched artist to be curated or have >= 50,000 fans so obscure
  /// homonym artists named after famous song titles (e.g. "Brooklyn Baby", "Vaseegara")
  /// never hijack song searches.
  static String? detectTargetedArtist(
    String query,
    List<ArtistModel> artists,
  ) {
    final cleanQuery = _normArtistKey(query);
    if (cleanQuery.isEmpty || cleanQuery.length < 3) return null;
    if (isCollectionQuery(cleanQuery)) return null;

    final queryAliases = expandArtistAliases(cleanQuery);
    for (final artist in artists) {
      final isCurated =
          DeezerArtistRepository.findCuratedByName(artist.name) != null;
      if (!isCurated && artist.fanCount < 50000) {
        continue;
      }
      final normArtist = _normArtistKey(artist.name);
      final compactArtist = _compactAlphaNum(normArtist);
      if (queryAliases.contains(normArtist) ||
          (compactArtist.isNotEmpty && queryAliases.contains(compactArtist))) {
        return artist.name;
      }
    }
    return null;
  }
}
