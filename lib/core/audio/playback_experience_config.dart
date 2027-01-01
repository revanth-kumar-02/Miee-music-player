import '../../features/recommendations/domain/artist_normalizer.dart';
import '../../features/recommendations/data/recommendation_service.dart';
import '../../features/search/domain/search_deduplicator.dart';
import '../../features/youtube/domain/song_language_classifier.dart';
import '../../shared/models/music_item.dart';

/// User-configurable playback audio quality preference.
enum AudioQualityPreference {
  automatic('automatic', 'Automatic', 'Best available bitrate from provider'),
  low('low', 'Low', 'Lower bitrate to save mobile data (~64 kbps)'),
  normal('normal', 'Normal', 'Balanced quality and data use (~128 kbps)'),
  high('high', 'High', 'Highest available audio-only bitrate');

  final String storageKey;
  final String label;
  final String description;

  const AudioQualityPreference(this.storageKey, this.label, this.description);

  static AudioQualityPreference fromStorageKey(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    for (final value in AudioQualityPreference.values) {
      if (value.storageKey == norm) return value;
    }
    return AudioQualityPreference.automatic;
  }
}

/// Allowed crossfade durations in seconds (`0` means Off).
const List<int> kCrossfadeDurationOptions = [0, 2, 4, 6, 8, 10];

/// Normalizes an arbitrary integer to the nearest valid crossfade option.
int normalizeCrossfadeDurationSeconds(int seconds) {
  if (seconds <= 0) return 0;
  int best = kCrossfadeDurationOptions[1];
  int bestDiff = (seconds - best).abs();
  for (final option in kCrossfadeDurationOptions.skip(1)) {
    final diff = (seconds - option).abs();
    if (diff < bestDiff) {
      best = option;
      bestDiff = diff;
    }
  }
  return best;
}

class PlaybackExperienceState {
  final AudioQualityPreference audioQuality;
  final int crossfadeDurationSeconds;
  final bool smartShuffleEnabled;
  final int? lastActualBitrateKbps;
  final String? lastQualityProviderNote;
  final Set<String> smartShuffleRecommendedKeys;

  const PlaybackExperienceState({
    this.audioQuality = AudioQualityPreference.automatic,
    this.crossfadeDurationSeconds = 0,
    this.smartShuffleEnabled = false,
    this.lastActualBitrateKbps,
    this.lastQualityProviderNote,
    this.smartShuffleRecommendedKeys = const {},
  });

  bool get crossfadeEnabled => crossfadeDurationSeconds > 0;

  PlaybackExperienceState copyWith({
    AudioQualityPreference? audioQuality,
    int? crossfadeDurationSeconds,
    bool? smartShuffleEnabled,
    int? lastActualBitrateKbps,
    bool clearActualBitrate = false,
    String? lastQualityProviderNote,
    Set<String>? smartShuffleRecommendedKeys,
  }) {
    return PlaybackExperienceState(
      audioQuality: audioQuality ?? this.audioQuality,
      crossfadeDurationSeconds:
          crossfadeDurationSeconds ?? this.crossfadeDurationSeconds,
      smartShuffleEnabled: smartShuffleEnabled ?? this.smartShuffleEnabled,
      lastActualBitrateKbps: clearActualBitrate
          ? null
          : (lastActualBitrateKbps ?? this.lastActualBitrateKbps),
      lastQualityProviderNote:
          lastQualityProviderNote ?? this.lastQualityProviderNote,
      smartShuffleRecommendedKeys:
          smartShuffleRecommendedKeys ?? this.smartShuffleRecommendedKeys,
    );
  }
}

class SmartShufflePlan {
  final List<MusicItem> queue;
  final Set<String> recommendedKeys;
  final int insertedCount;

  const SmartShufflePlan({
    required this.queue,
    required this.recommendedKeys,
    required this.insertedCount,
  });
}

/// Pure, deterministic Smart Shuffle planner that blends original queue tracks
/// with relevant recommendations while preserving the active track, all
/// original/manual tracks, cross-provider uniqueness, artist diversity, and
/// language affinity — without a fixed insertion ratio.
class SmartShufflePlanner {
  const SmartShufflePlanner._();

  static SmartShufflePlan build({
    required List<MusicItem> originalQueue,
    required int currentIndex,
    required List<MusicItem> recommendationPool,
    List<String> preferredLanguages = const [],
    Set<String> previouslyRecommendedKeys = const {},
    int maxTracksPerArtist = 2,
  }) {
    if (originalQueue.isEmpty) {
      return const SmartShufflePlan(
        queue: [],
        recommendedKeys: {},
        insertedCount: 0,
      );
    }

    final safeIndex = currentIndex.clamp(0, originalQueue.length - 1);
    final activeTrack = originalQueue[safeIndex];
    final remainingOriginals = <MusicItem>[
      for (int i = 0; i < originalQueue.length; i++)
        if (i != safeIndex) originalQueue[i],
    ];

    final seenIds = <String>{};
    final seenRecKeys = <String>{...previouslyRecommendedKeys};
    final artistCounts = <String, int>{};

    void registerTrack(MusicItem item) {
      seenIds.addAll(RecommendationService.extractAllTrackIds(item));
      final recKey =
          SearchDeduplicator.computeLanguageAgnosticRecordingKey(item);
      if (recKey.isNotEmpty) seenRecKeys.add(recKey);
      final normArtist =
          ArtistNormalizer.normalize(item.artist).toLowerCase().trim();
      artistCounts[normArtist] = (artistCounts[normArtist] ?? 0) + 1;
    }

    registerTrack(activeTrack);
    for (final orig in remainingOriginals) {
      registerTrack(orig);
    }

    final prefLangs = preferredLanguages
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.isNotEmpty)
        .toSet();
    final activeLangClass =
        SongLanguageClassifier.classifyItemDetailed(activeTrack);
    final activeLang = activeLangClass.hasSupporting
        ? activeLangClass.language?.trim().toLowerCase()
        : null;

    // Filter eligible recommendations while strictly preserving uniqueness and diversity.
    final eligibleRecs = <MusicItem>[];
    for (final rec in recommendationPool) {
      final ids = RecommendationService.extractAllTrackIds(rec);
      if (ids.any(seenIds.contains)) continue;
      final recKey =
          SearchDeduplicator.computeLanguageAgnosticRecordingKey(rec);
      if (recKey.isNotEmpty && seenRecKeys.contains(recKey)) continue;

      final normArtist =
          ArtistNormalizer.normalize(rec.artist).toLowerCase().trim();
      if ((artistCounts[normArtist] ?? 0) >= maxTracksPerArtist) continue;

      seenIds.addAll(ids);
      if (recKey.isNotEmpty) seenRecKeys.add(recKey);
      artistCounts[normArtist] = (artistCounts[normArtist] ?? 0) + 1;
      eligibleRecs.add(rec);
    }

    // Rank eligible recommendations adaptively by language & diversity fit.
    eligibleRecs.sort((a, b) {
      int langScore(MusicItem item) {
        final lc = SongLanguageClassifier.classifyItemDetailed(item);
        if (!lc.hasSupporting || lc.language == null) return 1;
        final lang = lc.language!.trim().toLowerCase();
        if (activeLang != null && lang == activeLang) return 3;
        if (prefLangs.contains(lang)) return 2;
        return 0;
      }

      final cmp = langScore(b).compareTo(langScore(a));
      if (cmp != 0) return cmp;
      return a.title.compareTo(b.title);
    });

    // Adaptive insertion: space recommendations organically based on pool size
    // relative to original queue length (never a fixed hardcoded ratio).
    final blended = <MusicItem>[activeTrack];
    final recommendedKeys = <String>{};

    if (eligibleRecs.isEmpty) {
      blended.addAll(remainingOriginals);
      return SmartShufflePlan(
        queue: blended,
        recommendedKeys: const {},
        insertedCount: 0,
      );
    }

    final maxToInsert = eligibleRecs.length;
    final spacing = remainingOriginals.isEmpty
        ? 1
        : (remainingOriginals.length / (maxToInsert + 1)).ceil().clamp(1, 4);

    int recIdx = 0;
    for (int i = 0; i < remainingOriginals.length; i++) {
      blended.add(remainingOriginals[i]);
      if ((i + 1) % spacing == 0 && recIdx < eligibleRecs.length) {
        final rec = eligibleRecs[recIdx++];
        blended.add(rec);
        recommendedKeys
            .add(SearchDeduplicator.computeLanguageAgnosticRecordingKey(rec));
      }
    }
    while (recIdx < eligibleRecs.length && remainingOriginals.isEmpty) {
      final rec = eligibleRecs[recIdx++];
      blended.add(rec);
      recommendedKeys
          .add(SearchDeduplicator.computeLanguageAgnosticRecordingKey(rec));
    }

    return SmartShufflePlan(
      queue: blended,
      recommendedKeys: recommendedKeys,
      insertedCount: recommendedKeys.length,
    );
  }

  /// Removes only unplayed Smart Shuffle recommended additions when switching
  /// back to normal shuffle, preserving the active track and all originals.
  static List<MusicItem> stripRecommendations({
    required List<MusicItem> queue,
    required int currentIndex,
    required Set<String> recommendedKeys,
  }) {
    if (queue.isEmpty || recommendedKeys.isEmpty) return queue;
    final out = <MusicItem>[];
    for (int i = 0; i < queue.length; i++) {
      final item = queue[i];
      if (i == currentIndex) {
        out.add(item);
        continue;
      }
      final key = SearchDeduplicator.computeLanguageAgnosticRecordingKey(item);
      if (!recommendedKeys.contains(key)) {
        out.add(item);
      }
    }
    return out;
  }
}
