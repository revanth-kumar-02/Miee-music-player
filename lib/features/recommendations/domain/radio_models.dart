import '../../../shared/models/music_item.dart';

enum RadioMode { song, artist }

/// Describes the active seed for a Song or Artist Radio session.
class RadioSeed {
  final RadioMode mode;
  final MusicItem? track;
  final String artistName;
  final String? expectedLanguage;
  final String? genre;
  final String? albumName;

  const RadioSeed({
    required this.mode,
    required this.artistName,
    this.track,
    this.expectedLanguage,
    this.genre,
    this.albumName,
  });

  factory RadioSeed.fromTrack(MusicItem track, {String? expectedLanguage}) {
    return RadioSeed(
      mode: RadioMode.song,
      track: track,
      artistName: track.artist,
      expectedLanguage: expectedLanguage,
      albumName: track.album,
    );
  }

  factory RadioSeed.fromArtist(
    String artistName, {
    String? expectedLanguage,
    String? genre,
  }) {
    return RadioSeed(
      mode: RadioMode.artist,
      artistName: artistName.trim(),
      expectedLanguage: expectedLanguage,
      genre: genre,
    );
  }

  String get displayLabel {
    if (mode == RadioMode.song && track != null) {
      return '${track!.displayTitle} Radio';
    }
    return '$artistName Radio';
  }
}

/// Real persisted listener signals passed into radio generation without
/// fabricating any listening events.
class RadioContextSignals {
  final Set<String> likedTrackKeys;
  final Set<String> savedAlbumKeys;
  final Set<String> followedArtistKeys;
  final List<String> preferredLanguages;
  final Map<String, int> skipCountsByTrackKey;
  final Set<String> failedVideoIds;
  final Set<String> alreadyQueuedOrPlayedKeys;

  const RadioContextSignals({
    this.likedTrackKeys = const {},
    this.savedAlbumKeys = const {},
    this.followedArtistKeys = const {},
    this.preferredLanguages = const [],
    this.skipCountsByTrackKey = const {},
    this.failedVideoIds = const {},
    this.alreadyQueuedOrPlayedKeys = const {},
  });
}

class RadioGenerationResult {
  final RadioSeed seed;
  final List<MusicItem> tracks;
  final List<String> similarArtistsUsed;
  final List<String> diagnostics;
  final bool isEmptyPool;

  const RadioGenerationResult({
    required this.seed,
    required this.tracks,
    this.similarArtistsUsed = const [],
    this.diagnostics = const [],
    this.isEmptyPool = false,
  });
}

enum RadioSessionStatus {
  idle,
  loading,
  active,
  loadingMore,
  empty,
  error,
}

class RadioSessionState {
  final RadioSessionStatus status;
  final RadioSeed? seed;
  final String? errorMessage;
  final int generationCount;
  final int lastAppendedCount;
  final List<String> diagnostics;

  const RadioSessionState({
    this.status = RadioSessionStatus.idle,
    this.seed,
    this.errorMessage,
    this.generationCount = 0,
    this.lastAppendedCount = 0,
    this.diagnostics = const [],
  });

  bool get isActive =>
      status == RadioSessionStatus.active ||
      status == RadioSessionStatus.loadingMore ||
      status == RadioSessionStatus.loading;

  bool get isBusy =>
      status == RadioSessionStatus.loading ||
      status == RadioSessionStatus.loadingMore;

  RadioSessionState copyWith({
    RadioSessionStatus? status,
    RadioSeed? seed,
    bool clearSeed = false,
    String? errorMessage,
    bool clearError = false,
    int? generationCount,
    int? lastAppendedCount,
    List<String>? diagnostics,
  }) {
    return RadioSessionState(
      status: status ?? this.status,
      seed: clearSeed ? null : (seed ?? this.seed),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      generationCount: generationCount ?? this.generationCount,
      lastAppendedCount: lastAppendedCount ?? this.lastAppendedCount,
      diagnostics: diagnostics ?? this.diagnostics,
    );
  }
}
