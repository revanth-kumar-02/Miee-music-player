import '../../../shared/models/music_item.dart';
import '../../../shared/models/track.dart';
import '../../lyrics/domain/lyrics_title_normalizer.dart';
import '../../onboarding/data/artist_discovery_repository.dart';
import 'youtube_model.dart';

/// Compatibility between a candidate recording's language and a requested language context.
enum LanguageCompatibility {
  /// Candidate has known/supporting evidence matching the requested language.
  match,

  /// No requested language, or candidate has no reliable language evidence.
  unknown,

  /// Candidate has conflicting/multiple plausible languages.
  ambiguous,

  /// Candidate has known/supporting evidence for a different language than requested.
  mismatch,
}

/// Represents how certain Miee is about a recording's language.
enum LanguageCertainty {
  /// Explicit track-level language metadata (e.g. `[Tamil]`, `(Telugu Version)`).
  known,

  /// Supporting track/release evidence (e.g. Unicode script, album tag, single-language label),
  /// not definitive proof of audio language.
  supporting,

  /// Multiple candidate languages are plausible or track/album metadata conflict.
  ambiguous,

  /// No reliable language evidence is available.
  unknown,
}

/// Structured result of song-language classification with explicit uncertainty.
class SongLanguageClassification {
  final String? language;
  final LanguageCertainty certainty;
  final List<String> possibleLanguages;
  final String reason;

  const SongLanguageClassification({
    required this.language,
    required this.certainty,
    this.possibleLanguages = const [],
    this.reason = '',
  });

  bool get isKnown => certainty == LanguageCertainty.known && language != null;

  bool get hasSupporting =>
      (certainty == LanguageCertainty.known ||
          certainty == LanguageCertainty.supporting) &&
      language != null;

  static const unknownResult = SongLanguageClassification(
    language: null,
    certainty: LanguageCertainty.unknown,
    reason: 'No track-level language evidence',
  );
}

/// Language-independent classifier for songs, albums, and artists.
///
/// Precedence:
/// 1. Explicit recording-level language tag in track title (`known`)
/// 2. Unicode script in track title (`supporting` — not definitive audio proof)
/// 3. Explicit release/album-level language tag (`supporting`)
/// 4. Single-language record label signal (`supporting`)
/// 5. Artist canonical metadata (`ambiguous` / `unknown` weak context only;
///    never assigns a definitive song-language label on its own)
class SongLanguageClassifier {
  const SongLanguageClassifier._();

  static const Map<String, String> _canonicalNames = {
    'tamil': 'Tamil',
    'tamizh': 'Tamil',
    'telugu': 'Telugu',
    'hindi': 'Hindi',
    'bollywood': 'Hindi',
    'malayalam': 'Malayalam',
    'kannada': 'Kannada',
    'punjabi': 'Punjabi',
    'bengali': 'Bengali',
    'bangla': 'Bengali',
    'marathi': 'Marathi',
    'english': 'English',
    'korean': 'Korean',
    'k-pop': 'Korean',
    'kpop': 'Korean',
    'spanish': 'Spanish',
    'español': 'Spanish',
    'latino': 'Spanish',
  };

  static final RegExp _explicitKeywordRegex = RegExp(
    r'\b(tamil|tamizh|telugu|hindi|bollywood|malayalam|kannada|punjabi|bengali|bangla|marathi|english|korean|k-pop|kpop|spanish|español|latino)\b',
    caseSensitive: false,
  );

  /// Classifies any [MusicItem] ([Track] or [YouTubeVideo]) while preserving
  /// previously resolved track-level language metadata and album/raw fields.
  static SongLanguageClassification classifyItemDetailed(MusicItem item) {
    if (item is YouTubeVideo) {
      return classifyVideoDetailed(item);
    }
    if (item is Track) {
      if (item.expectedLanguage != null &&
          item.expectedLanguage!.trim().isNotEmpty &&
          (item.languageCertainty == LanguageCertainty.known ||
              item.languageCertainty == LanguageCertainty.supporting)) {
        return SongLanguageClassification(
          language: item.expectedLanguage!.trim(),
          certainty: item.languageCertainty!,
          possibleLanguages: [item.expectedLanguage!.trim()],
          reason: 'Preserved Track expectedLanguage metadata',
        );
      }
      final primaryTitle = (item.rawTitle?.trim().isNotEmpty == true)
          ? item.rawTitle!
          : item.title;
      final channel = (item.rawArtist?.trim().isNotEmpty == true)
          ? item.rawArtist!
          : item.artist;
      return classifyTextDetailed(
        title: primaryTitle,
        channelTitle: channel,
        albumName: item.albumName,
        artistHint: item.artist,
      );
    }
    return classifyTextDetailed(
      title: item.title,
      channelTitle: item.artist,
      albumName: item.album,
      artistHint: item.artist,
    );
  }

  /// Resolves the active language context according to Miee's unified precedence:
  /// 1. Explicit language requested by the user.
  /// 2. Verified (`known` / `supporting`) language of the seed track.
  /// 3. User-configured preferred music language.
  /// 4. Returns `null` when unknown (never invents a default language).
  static String? resolveLanguageContext({
    String? explicitLanguage,
    MusicItem? seedTrack,
    List<String> preferredLanguages = const [],
  }) {
    if (explicitLanguage != null && explicitLanguage.trim().isNotEmpty) {
      final norm = _canonicalNames[explicitLanguage.trim().toLowerCase()];
      return norm ?? explicitLanguage.trim();
    }
    if (seedTrack != null) {
      final seedClass = classifyItemDetailed(seedTrack);
      if (seedClass.hasSupporting && seedClass.language != null) {
        return seedClass.language;
      }
    }
    for (final lang in preferredLanguages) {
      final clean = lang.trim();
      if (clean.isNotEmpty) {
        return _canonicalNames[clean.toLowerCase()] ?? clean;
      }
    }
    return null;
  }

  /// Evaluates compatibility between a requested language and a candidate's
  /// detailed language classification without conflating unknown with match.
  static LanguageCompatibility evaluateCompatibility({
    required String? requestedLanguage,
    required SongLanguageClassification candidate,
  }) {
    final req = requestedLanguage?.trim().toLowerCase() ?? '';
    if (req.isEmpty || req == 'unknown') {
      return LanguageCompatibility.unknown;
    }
    if (candidate.certainty == LanguageCertainty.ambiguous) {
      return LanguageCompatibility.ambiguous;
    }
    if (!candidate.hasSupporting || candidate.language == null) {
      return LanguageCompatibility.unknown;
    }
    return candidate.language!.trim().toLowerCase() == req
        ? LanguageCompatibility.match
        : LanguageCompatibility.mismatch;
  }

  /// Detailed certainty-aware classification for a [YouTubeVideo].
  static SongLanguageClassification classifyVideoDetailed(YouTubeVideo video) {
    final primaryTitle = video.rawTitle?.trim().isNotEmpty == true
        ? video.rawTitle!
        : (video.canonicalTitle?.trim().isNotEmpty == true
            ? video.canonicalTitle!
            : video.title);
    final channel = video.rawChannelTitle?.trim().isNotEmpty == true
        ? video.rawChannelTitle!
        : (video.canonicalArtist?.trim().isNotEmpty == true
            ? video.canonicalArtist!
            : video.channelTitle);
    return classifyTextDetailed(
      title: primaryTitle,
      channelTitle: channel,
      albumName: video.albumName,
      artistHint: video.canonicalArtist ?? video.channelTitle,
    );
  }

  /// Convenience classification returning a displayable language only when
  /// track/release/script evidence supports it (never from artist metadata alone).
  static String? classifyVideo(YouTubeVideo video) {
    final res = classifyVideoDetailed(video);
    return res.hasSupporting ? res.language : null;
  }

  /// Detailed certainty-aware classification from track title, channel, and optional album/artist.
  static SongLanguageClassification classifyTextDetailed({
    required String title,
    String channelTitle = '',
    String? albumName,
    String? artistHint,
  }) {
    // 1. Track-specific explicit language tags or keywords in title -> known (or ambiguous on conflict)
    final trackTags = _extractExplicitLanguagesFromText(title);
    final albumTags = albumName != null
        ? _extractExplicitLanguagesFromText(albumName)
        : const <String>{};

    if (trackTags.length > 1) {
      return SongLanguageClassification(
        language: null,
        certainty: LanguageCertainty.ambiguous,
        possibleLanguages: trackTags.toList(),
        reason: 'Conflicting language tags in track title: $trackTags',
      );
    }

    final trackTag = trackTags.firstOrNull;
    final albumTag = albumTags.length == 1 ? albumTags.first : null;

    if (trackTag != null && albumTag != null && trackTag != albumTag) {
      return SongLanguageClassification(
        language: null,
        certainty: LanguageCertainty.ambiguous,
        possibleLanguages: [trackTag, albumTag],
        reason: 'Track tag "$trackTag" conflicts with album tag "$albumTag"',
      );
    }

    if (trackTag != null) {
      return SongLanguageClassification(
        language: trackTag,
        certainty: LanguageCertainty.known,
        possibleLanguages: [trackTag],
        reason: 'Explicit track-level language tag',
      );
    }

    // 2. Unicode script in track title -> supporting (not definitive audio proof)
    final titleScript = detectScriptLanguage(title);
    if (titleScript != null) {
      return SongLanguageClassification(
        language: titleScript,
        certainty: LanguageCertainty.supporting,
        possibleLanguages: [titleScript],
        reason: 'Indic Unicode script in track title (supporting)',
      );
    }

    // 3. Album/release-level explicit language tag -> supporting
    if (albumTag != null) {
      return SongLanguageClassification(
        language: albumTag,
        certainty: LanguageCertainty.supporting,
        possibleLanguages: [albumTag],
        reason: 'Album-level language tag (supporting)',
      );
    }

    // 4. Single-language label/channel signal -> supporting
    final labelLang = _detectSingleLanguageLabel(channelTitle);
    if (labelLang != null) {
      return SongLanguageClassification(
        language: labelLang,
        certainty: LanguageCertainty.supporting,
        possibleLanguages: [labelLang],
        reason: 'Single-language label/channel signal (supporting)',
      );
    }

    // 5. Artist metadata is weak context only: never sets a song language alone
    final artistSource = (artistHint != null && artistHint.trim().isNotEmpty)
        ? artistHint
        : channelTitle;
    final artistLangs = canonicalLanguagesForArtist(artistSource);
    if (artistLangs.length > 1) {
      return SongLanguageClassification(
        language: null,
        certainty: LanguageCertainty.ambiguous,
        possibleLanguages: artistLangs,
        reason: 'Multilingual artist metadata without track language tag',
      );
    }
    if (artistLangs.length == 1) {
      return SongLanguageClassification(
        language: null,
        certainty: LanguageCertainty.unknown,
        possibleLanguages: artistLangs,
        reason:
            'Only artist-level context available; track language unverified',
      );
    }

    return SongLanguageClassification.unknownResult;
  }

  /// Convenience text classification returning a language only when track/release
  /// evidence exists (never from artist metadata alone).
  static String? classifyText({
    required String title,
    String channelTitle = '',
    String? albumName,
    String? artistHint,
  }) {
    final res = classifyTextDetailed(
      title: title,
      channelTitle: channelTitle,
      albumName: albumName,
      artistHint: artistHint,
    );
    return res.hasSupporting ? res.language : null;
  }

  static Set<String> _extractExplicitLanguagesFromText(String text) {
    if (text.trim().isEmpty) return const {};
    final found = <String>{};
    final tagged = LyricsTitleNormalizer.extractLanguageTag(text);
    if (tagged != null) {
      final canonical = _canonicalNames[tagged.toLowerCase()];
      if (canonical != null) found.add(canonical);
    }
    for (final match in _explicitKeywordRegex.allMatches(text)) {
      final key = match.group(1)!.toLowerCase();
      final canonical = _canonicalNames[key];
      if (canonical != null) found.add(canonical);
    }
    return found;
  }

  static String? _detectSingleLanguageLabel(String channelTitle) {
    final lowerChannel = channelTitle.toLowerCase();
    if (lowerChannel.contains('aditya music')) return 'Telugu';
    if (lowerChannel.contains('think music')) return 'Tamil';
    if (lowerChannel.contains('muzik247') ||
        lowerChannel.contains('manorama music')) {
      return 'Malayalam';
    }
    if (lowerChannel.contains('anand audio') ||
        lowerChannel.contains('dbeats')) {
      return 'Kannada';
    }
    if ((lowerChannel.contains('t-series') &&
            !lowerChannel.contains('telugu') &&
            !lowerChannel.contains('tamil') &&
            !lowerChannel.contains('malayalam') &&
            !lowerChannel.contains('kannada')) ||
        lowerChannel.contains('zee music') ||
        lowerChannel.contains('tips official') ||
        lowerChannel.contains('yrf')) {
      return 'Hindi';
    }
    return null;
  }

  /// Detects script language from Unicode character ranges.
  static String? detectScriptLanguage(String text) {
    if (RegExp(r'[\u0B80-\u0BFF]').hasMatch(text)) return 'Tamil';
    if (RegExp(r'[\u0C00-\u0C7F]').hasMatch(text)) return 'Telugu';
    if (RegExp(r'[\u0900-\u097F]').hasMatch(text)) return 'Hindi';
    if (RegExp(r'[\u0D00-\u0D7F]').hasMatch(text)) return 'Malayalam';
    if (RegExp(r'[\u0C80-\u0CFF]').hasMatch(text)) return 'Kannada';
    if (RegExp(r'[\u0980-\u09FF]').hasMatch(text)) return 'Bengali';
    if (RegExp(r'[\u0A00-\u0A7F]').hasMatch(text)) return 'Punjabi';
    if (RegExp(r'[\uAC00-\uD7AF\u1100-\u11FF]').hasMatch(text)) return 'Korean';
    if (RegExp(r'[\u3040-\u30FF]').hasMatch(text)) return 'Japanese';
    return null;
  }

  /// Returns canonical languages for the first recognized artist in [artistName],
  /// or an empty list if not present in the curated artist catalog.
  static List<String> canonicalLanguagesForArtist(String artistName) {
    if (artistName.trim().isEmpty) return const [];
    final parts = LyricsTitleNormalizer.splitArtists(artistName)
        .map((e) => e.toLowerCase().trim())
        .where((e) => e.isNotEmpty)
        .toList();

    for (final part in parts) {
      for (final curated in DeezerArtistRepository.staticCuratedArtists) {
        if (curated.name.toLowerCase().trim() == part) {
          return curated.languages;
        }
      }
    }
    return const [];
  }

  /// Returns a single canonical language only when the artist's metadata is
  /// unambiguous (used as weak context for lyrics/recommendations, never as
  /// definitive song-language proof).
  static String? unambiguousLanguageForArtist(String artistName) {
    final langs = canonicalLanguagesForArtist(artistName);
    if (langs.length == 1) return langs.first;
    return null;
  }
}
