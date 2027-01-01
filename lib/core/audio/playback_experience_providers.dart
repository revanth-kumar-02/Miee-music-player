import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';

import '../storage/hive_boxes.dart';
import 'playback_experience_config.dart';
import 'youtube_audio_service.dart';

/// Persists and coordinates Audio Quality, Crossfade duration, and Smart Shuffle
/// preferences across app restarts without adding new dependencies.
class PlaybackExperienceNotifier
    extends StateNotifier<PlaybackExperienceState> {
  final Box<dynamic>? _prefsBox;
  final void Function(AudioQualityPreference quality)? onQualityChanged;
  final void Function(int durationSeconds)? onCrossfadeChanged;

  PlaybackExperienceNotifier({
    Box<dynamic>? prefsBox,
    this.onQualityChanged,
    this.onCrossfadeChanged,
  })  : _prefsBox = prefsBox ??
            (Hive.isBoxOpen(HiveBoxes.preferences)
                ? Hive.box(HiveBoxes.preferences)
                : null),
        super(_loadInitial(
          prefsBox ??
              (Hive.isBoxOpen(HiveBoxes.preferences)
                  ? Hive.box(HiveBoxes.preferences)
                  : null),
        )) {
    onQualityChanged?.call(state.audioQuality);
    onCrossfadeChanged?.call(state.crossfadeDurationSeconds);
  }

  static PlaybackExperienceState _loadInitial(Box<dynamic>? box) {
    if (box == null) return const PlaybackExperienceState();
    final quality = AudioQualityPreference.fromStorageKey(
      box.get(PreferenceKeys.audioQuality) as String?,
    );
    final rawDuration =
        (box.get(PreferenceKeys.crossfadeDurationSeconds) as num?)?.toInt();
    final legacyEnabled = box.get(PreferenceKeys.crossfadeEnabled,
            defaultValue: false) as bool? ??
        false;
    final duration = rawDuration != null
        ? normalizeCrossfadeDurationSeconds(rawDuration)
        : (legacyEnabled ? 4 : 0);
    final smartShuffle = box.get(
          PreferenceKeys.smartShuffleEnabled,
          defaultValue: false,
        ) as bool? ??
        false;
    return PlaybackExperienceState(
      audioQuality: quality,
      crossfadeDurationSeconds: duration,
      smartShuffleEnabled: smartShuffle,
    );
  }

  Future<void> setAudioQuality(AudioQualityPreference quality) async {
    state = state.copyWith(
      audioQuality: quality,
      lastQualityProviderNote: quality == AudioQualityPreference.automatic
          ? 'Selects best available audio-only bitrate per stream.'
          : 'Applies to newly resolved YouTube streams; local files play as stored.',
    );
    onQualityChanged?.call(quality);
    await _prefsBox?.put(PreferenceKeys.audioQuality, quality.storageKey);
  }

  Future<void> setCrossfadeDurationSeconds(int seconds) async {
    final normalized = normalizeCrossfadeDurationSeconds(seconds);
    state = state.copyWith(crossfadeDurationSeconds: normalized);
    onCrossfadeChanged?.call(normalized);
    await _prefsBox?.put(PreferenceKeys.crossfadeDurationSeconds, normalized);
    await _prefsBox?.put(PreferenceKeys.crossfadeEnabled, normalized > 0);
  }

  Future<void> setSmartShuffleEnabled(
    bool enabled, {
    Set<String> recommendedKeys = const {},
  }) async {
    state = state.copyWith(
      smartShuffleEnabled: enabled,
      smartShuffleRecommendedKeys: enabled ? recommendedKeys : const <String>{},
    );
    await _prefsBox?.put(PreferenceKeys.smartShuffleEnabled, enabled);
  }

  void recordActualBitrate(int? bitrateKbps, {String? note}) {
    state = state.copyWith(
      lastActualBitrateKbps: bitrateKbps,
      clearActualBitrate: bitrateKbps == null,
      lastQualityProviderNote: note,
    );
  }
}

final playbackExperienceProvider =
    StateNotifierProvider<PlaybackExperienceNotifier, PlaybackExperienceState>(
        (ref) {
  return PlaybackExperienceNotifier(
    onQualityChanged: (quality) {
      YouTubeAudioService().preferredQuality = quality;
    },
  );
});
