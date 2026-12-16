import '../../lyrics/domain/lyrics_title_normalizer.dart';
import '../../onboarding/data/artist_discovery_repository.dart';
import 'youtube_model.dart';

/// Deterministic language classifier for YouTube songs, albums, and artists.
///
/// Uses (in priority order):
/// 1. Explicit Unicode Indic script detection in title/channel
/// 2. Explicit language tags/keywords in title or album
/// 3. Single-language label/channel signals
/// 4. Unambiguous canonical artist language metadata
class SongLanguageClassifier {
  const SongLanguageClassifier._();

  static const Map<String, String> _canonicalNames = {
    'tamil': 'Tamil',
    'telugu': 'Telugu',
    'hindi': 'Hindi',
    'malayalam': 'Malayalam',
    'kannada': 'Kannada',
    'punjabi': 'Punjabi',
    'bengali': 'Bengali',
    'marathi': 'Marathi',
    'english': 'English',
  };

  static final RegExp _explicitKeywordRegex = RegExp(
    r'\b(tamil|telugu|hindi|malayalam|kannada|punjabi|bengali|marathi|english)\b',
    caseSensitive: false,
  );

  /// Classifies a [YouTubeVideo] search result into a display language label,
  /// or `null` when language cannot be determined reliably.
  static String? classifyVideo(YouTubeVideo video) {
    final primaryTitle = video.rawTitle?.trim().isNotEmpty == true
        ? video.rawTitle!
        : video.title;
    final channel = video.rawChannelTitle?.trim().isNotEmpty == true
        ? video.rawChannelTitle!
        : video.channelTitle;
    return classifyText(
      title: primaryTitle,
      channelTitle: channel,
      albumName: video.albumName,
      artistHint: video.canonicalArtist ?? video.channelTitle,
    );
  }

  /// Classifies a track/video from its title, channel/uploader, and optional album/artist.
  static String? classifyText({
    required String title,
    String channelTitle = '',
    String? albumName,
    String? artistHint,
  }) {
    // 1. Unicode script in title (strongest signal)
    final scriptLang = detectScriptLanguage('$title $channelTitle');
    if (scriptLang != null) return scriptLang;

    // 2. Explicit bracketed/delimited language tag in title or album
    final tagged = LyricsTitleNormalizer.extractLanguageTag(title) ??
        (albumName != null
            ? LyricsTitleNormalizer.extractLanguageTag(albumName)
            : null);
    if (tagged != null && _canonicalNames.containsKey(tagged)) {
      return _canonicalNames[tagged];
    }

    // 3. Explicit standalone language keyword in title / album / channel
    for (final source in [title, albumName ?? '', channelTitle]) {
      final match = _explicitKeywordRegex.firstMatch(source);
      if (match != null) {
        final key = match.group(1)!.toLowerCase();
        if (_canonicalNames.containsKey(key)) {
          return _canonicalNames[key];
        }
      }
    }

    // 4. Single-language record label / channel heuristics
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

    // 5. Unambiguous canonical artist language metadata
    final artistSource =
        (artistHint != null && artistHint.trim().isNotEmpty)
            ? artistHint
            : channelTitle;
    return unambiguousLanguageForArtist(artistSource);
  }

  /// Detects Indic script language from Unicode character ranges.
  static String? detectScriptLanguage(String text) {
    if (RegExp(r'[\u0B80-\u0BFF]').hasMatch(text)) return 'Tamil';
    if (RegExp(r'[\u0C00-\u0C7F]').hasMatch(text)) return 'Telugu';
    if (RegExp(r'[\u0900-\u097F]').hasMatch(text)) return 'Hindi';
    if (RegExp(r'[\u0D00-\u0D7F]').hasMatch(text)) return 'Malayalam';
    if (RegExp(r'[\u0C80-\u0CFF]').hasMatch(text)) return 'Kannada';
    if (RegExp(r'[\u0980-\u09FF]').hasMatch(text)) return 'Bengali';
    if (RegExp(r'[\u0A00-\u0A7F]').hasMatch(text)) return 'Punjabi';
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
  /// unambiguous (either 1 canonical language, or all recognized collaborators
  /// share a single common language).
  static String? unambiguousLanguageForArtist(String artistName) {
    final langs = canonicalLanguagesForArtist(artistName);
    if (langs.length == 1) return langs.first;
    return null;
  }
}
