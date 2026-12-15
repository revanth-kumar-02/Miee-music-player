import '../../onboarding/data/artist_discovery_repository.dart';
import '../../onboarding/domain/artist_model.dart';
import '../../youtube/domain/youtube_model.dart';
import 'query_relevance_evaluator.dart';

enum TopResultKind { none, song, artist }

class TopResultSelection {
  final TopResultKind kind;
  final YouTubeVideo? song;
  final ArtistModel? artist;

  const TopResultSelection._({
    required this.kind,
    this.song,
    this.artist,
  });

  const TopResultSelection.none() : this._(kind: TopResultKind.none);

  const TopResultSelection.song(YouTubeVideo song)
      : this._(kind: TopResultKind.song, song: song);

  const TopResultSelection.artist(ArtistModel artist)
      : this._(kind: TopResultKind.artist, artist: artist);
}

/// Selects the Top Result entity for unified search without letting
/// unrelated artist-name homonyms displace exact song matches.
class TopResultSelector {
  static String _normalizeWords(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\s]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static String _stripTitleQualifiers(String s) =>
      s.replaceAll(RegExp(r'\s*[\(\[].*?[\)\]]'), ' ').trim();

  static TopResultSelection select({
    required String query,
    required String filter,
    required List<ArtistModel> artists,
    required List<YouTubeVideo> songs,
    bool isSongsLoading = false,
  }) {
    final cleanQuery = query.trim().toLowerCase();
    final normQueryWords = _normalizeWords(cleanQuery);

    final matchingArtist = artists.cast<ArtistModel?>().firstWhere(
      (a) {
        if (a == null) return false;
        final aNorm = _normalizeWords(a.name);
        final isProminent =
            DeezerArtistRepository.findCuratedByName(a.name) != null ||
                a.fanCount >= 5000;
        if (!isProminent) return false;
        return aNorm == normQueryWords ||
            a.name.toLowerCase() == cleanQuery ||
            (a.name.toLowerCase().startsWith(cleanQuery) &&
                a.fanCount >= 50000);
      },
      orElse: () =>
          (filter == 'Artists' && artists.isNotEmpty ? artists.first : null),
    );

    YouTubeVideo? exactSongMatch;
    for (final v in songs) {
      final rawTitle = (v.canonicalTitle ?? v.title).toLowerCase();
      final coreNorm = _normalizeWords(_stripTitleQualifiers(rawTitle));
      final fullNorm = _normalizeWords(rawTitle);
      if (normQueryWords.isNotEmpty &&
          (coreNorm == normQueryWords ||
              fullNorm == normQueryWords ||
              rawTitle == cleanQuery)) {
        exactSongMatch = v;
        break;
      }
    }

    final matchingSong = exactSongMatch ??
        songs.cast<YouTubeVideo?>().firstWhere(
          (v) {
            if (v == null) return false;
            final t = (v.canonicalTitle ?? v.title).toLowerCase();
            final tNorm = _normalizeWords(_stripTitleQualifiers(t));
            return tNorm == normQueryWords ||
                t == cleanQuery ||
                t.startsWith(cleanQuery) ||
                cleanQuery.startsWith(t);
          },
          orElse: () => (songs.isNotEmpty ? songs.first : null),
        );

    if (filter == 'Artists') {
      return matchingArtist != null
          ? TopResultSelection.artist(matchingArtist)
          : const TopResultSelection.none();
    }

    if (filter == 'Songs') {
      return matchingSong != null
          ? TopResultSelection.song(matchingSong)
          : const TopResultSelection.none();
    }

    final isCuratedArtist = matchingArtist != null &&
        DeezerArtistRepository.findCuratedByName(matchingArtist.name) != null;
    final hasProminentExactArtist = matchingArtist != null &&
        _normalizeWords(matchingArtist.name) == normQueryWords &&
        (isCuratedArtist || matchingArtist.fanCount >= 50000);

    final hasExactSong = exactSongMatch != null;

    if (hasExactSong) {
      // Only let a curated artist win over an exact song title match if the
      // matched song is actually performed by that curated artist.
      if (isCuratedArtist) {
        final songArtist =
            (exactSongMatch.canonicalArtist ?? exactSongMatch.channelTitle)
                .trim();
        if (QueryRelevanceEvaluator.matchesCreditedArtist(
            songArtist, matchingArtist.name)) {
          return TopResultSelection.artist(matchingArtist);
        }
      }
      return TopResultSelection.song(exactSongMatch);
    }

    // Avoid flashing a low-prominence / unverified artist homonym as Top Result
    // while song results are still loading.
    if (isSongsLoading && matchingSong == null && !hasProminentExactArtist) {
      return const TopResultSelection.none();
    }

    if (hasProminentExactArtist) {
      return TopResultSelection.artist(matchingArtist);
    }

    if (matchingSong != null) {
      return TopResultSelection.song(matchingSong);
    }

    if (hasProminentExactArtist) {
      return TopResultSelection.artist(matchingArtist);
    }

    return const TopResultSelection.none();
  }
}
