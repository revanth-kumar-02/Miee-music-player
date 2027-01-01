import '../../features/youtube/domain/youtube_metadata_cleaner.dart';

/// Non-destructive display formatter that strips YouTube-specific metadata
/// noise (view counts, upload dates, trailing ellipses, video descriptors,
/// and non-performer attribution strings like `"Lyrics by ..."`) from
/// artist/subtitle strings for player UI presentation.
///
/// Original `MusicItem.artist` and `MusicItem.title` remain untouched for
/// lyrics lookup, recommendations, deduplication, and playback.
class DisplayArtistNormalizer {
  DisplayArtistNormalizer._();

  static final RegExp _viewCountPattern = RegExp(
    r'\b\d+(?:[.,]\d+)?\s*(?:k|m|b|lakh|lakhs|crore|crores)?\s*views?\b',
    caseSensitive: false,
  );

  static final RegExp _uploadDatePattern = RegExp(
    r'\b(?:streamed|premiered|uploaded|released)?\s*\d+\s*(?:sec|secs|second|seconds|min|mins|minute|minutes|hour|hours|hr|hrs|day|days|week|weeks|month|months|year|years)\s*ago\b',
    caseSensitive: false,
  );

  static final RegExp _videoDescriptorNoise = RegExp(
    r'\b(?:official\s+(?:music\s+)?video|official\s+audio|lyrical\s+video|lyric\s+video|full\s+video\s+song|full\s+song|4k\s+video|hd\s+video|video\s+song|teaser|trailer)\b',
    caseSensitive: false,
  );

  static final RegExp _dotSeparatorPattern = RegExp(r'\s*[·•|]\s*');
  static final RegExp _spacedDotNoisePattern = RegExp(r'\s+\.\s+');

  /// Returns a clean, music-oriented artist subtitle suitable for Now Playing,
  /// Immersive Lyrics, Playing Queue, and Mini Player surfaces.
  static String normalize(String rawArtist) {
    var input = rawArtist.trim();
    if (input.isEmpty) return 'Unknown Artist';

    // Strip trailing ellipses/dots commonly appended by truncated YouTube snippets.
    input = input.replaceAll(RegExp(r'[\.…]+$'), '').trim();
    if (input.isEmpty) return 'Unknown Artist';

    // Split on common YouTube metadata separators (·, •, |, or spaced ASCII period " . ").
    final segments = input
        .replaceAll(_spacedDotNoisePattern, ' · ')
        .split(_dotSeparatorPattern)
        .map((s) => s.replaceAll(RegExp(r'[\.…]+$'), '').trim())
        .where((s) => s.isNotEmpty)
        .toList();

    final kept = <String>[];
    for (var seg in segments) {
      // Remove inline view counts / upload dates / video descriptor tags.
      seg = seg.replaceAll(_viewCountPattern, ' ');
      seg = seg.replaceAll(_uploadDatePattern, ' ');
      seg = seg.replaceAll(_videoDescriptorNoise, ' ');
      seg = seg.replaceAll(RegExp(r'\s+'), ' ').trim();
      seg = seg.replaceAll(RegExp(r'^[\-\s\.,·•|]+|[\-\s\.,·•|]+$'), '').trim();

      if (seg.isEmpty) continue;
      if (_isPureNoiseSegment(seg)) continue;
      if (YouTubeMetadataCleaner.isNonPerformerCredit(seg)) continue;
      kept.add(seg);
    }

    if (kept.isEmpty) return 'Unknown Artist';
    return kept.join(' · ');
  }

  static bool _isPureNoiseSegment(String seg) {
    final lower = seg.toLowerCase().trim();
    if (lower.isEmpty) return true;
    if (RegExp(r'^[\d\s\.,kmb]+$').hasMatch(lower)) return true;
    if (lower == 'views' ||
        lower == 'view' ||
        lower == 'ago' ||
        lower == 'official' ||
        lower == 'unknown') {
      return true;
    }
    return false;
  }
}
