import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../shared/models/music_item.dart';
import '../data/lyrics_repository.dart';
import '../domain/lyrics_model.dart';

/// Immutable lookup key pairing a track with its authoritative loaded player
/// duration (in whole seconds so sub-second jitter never triggers re-fetches).
@immutable
class LyricsLookupKey {
  final MusicItem track;
  final int? actualDurationSeconds;

  const LyricsLookupKey({
    required this.track,
    this.actualDurationSeconds,
  });

  Duration? get actualDuration =>
      actualDurationSeconds != null && actualDurationSeconds! > 0
          ? Duration(seconds: actualDurationSeconds!)
          : null;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is LyricsLookupKey &&
          runtimeType == other.runtimeType &&
          track.id == other.track.id &&
          actualDurationSeconds == other.actualDurationSeconds;

  @override
  int get hashCode => track.id.hashCode ^ (actualDurationSeconds ?? -1).hashCode;
}

/// Provider for the [LyricsRepository] abstraction.
/// Can be overridden in tests with mock or deterministic fixture implementations.
final lyricsRepositoryProvider = Provider<LyricsRepository>((ref) {
  return LrclibLyricsRepository();
});

/// Backward-compatible provider that resolves lyrics using track metadata.
final lyricsProvider =
    FutureProvider.family<LyricsData, MusicItem?>((ref, track) async {
  if (track == null) return LyricsData.empty;

  final repository = ref.watch(lyricsRepositoryProvider);
  return await repository.getLyrics(track);
});

/// Resolves lyrics using the actual loaded audio player duration when available,
/// falling back provisionally to track metadata while the stream is loading.
final lyricsWithDurationProvider =
    FutureProvider.family<LyricsData, LyricsLookupKey>((ref, key) async {
  final repository = ref.watch(lyricsRepositoryProvider);
  return await repository.getLyrics(
    key.track,
    actualDuration: key.actualDuration,
  );
});

/// Manages per-recording manual lyrics sync offset persisted via Hive.
class LyricsOffsetNotifier extends StateNotifier<Duration> {
  final String storageKey;

  LyricsOffsetNotifier(this.storageKey)
      : super(LyricsSyncOffsetStore.readOffset(storageKey));

  void adjustBy(Duration delta) {
    final next = state + delta;
    state = next;
    LyricsSyncOffsetStore.writeOffset(storageKey, next);
  }

  void setOffset(Duration offset) {
    state = offset;
    LyricsSyncOffsetStore.writeOffset(storageKey, offset);
  }

  void reset() {
    state = Duration.zero;
    LyricsSyncOffsetStore.writeOffset(storageKey, Duration.zero);
  }
}

final lyricsOffsetProvider =
    StateNotifierProvider.family<LyricsOffsetNotifier, Duration, String>(
  (ref, storageKey) => LyricsOffsetNotifier(storageKey),
);
