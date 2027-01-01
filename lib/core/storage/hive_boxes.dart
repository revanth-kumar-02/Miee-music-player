/// Central registry of all Hive box names used in Miee.
///
/// Using constants prevents typos and makes renaming boxes a single-line change.
abstract class HiveBoxes {
  /// Stores favorited [TrackHiveModel] entries keyed by track id.
  static const String favorites = 'miee_favorites';

  /// Stores user-created [PlaylistHiveModel] entries keyed by playlist id.
  static const String playlists = 'miee_playlists';

  /// Stores [HistoryEntry] objects representing the last 100 played songs.
  static const String recentlyPlayed = 'miee_recently_played';

  /// Stores raw play-count integers keyed by track id.
  static const String mostPlayed = 'miee_most_played';

  /// Stores [PlaybackHistoryEntry] objects for session-level history.
  static const String playbackHistory = 'miee_playback_history';

  /// Stores a single [QueueSnapshot] under the key [queueSnapshotKey].
  static const String queueState = 'miee_queue_state';

  /// Key used inside [queueState] box for the current snapshot.
  static const String queueSnapshotKey = 'current';

  /// Stores recent search query strings (max 20).
  static const String searchHistory = 'miee_search_history';

  /// Stores user preference values keyed by [PreferenceKeys] constants.
  static const String preferences = 'miee_preferences';

  /// Stores local profile details and personal configuration settings.
  static const String profile = 'miee_profile';

  /// Stores pending offline operations to replay on connection return.
  static const String offlineQueue = 'miee_offline_queue';

  /// Stores persistent daily mix snapshots keyed by user id.
  static const String dailyMixes = 'miee_daily_mixes';

  /// Stores cached resolved artwork metadata keyed by normalized query key.
  static const String artworkCache = 'miee_artwork_cache';
}

/// Typed keys for the [HiveBoxes.preferences] box.
abstract class PreferenceKeys {
  static const String playbackSpeed = 'playback_speed';
  static const String repeatMode = 'repeat_mode';
  static const String shuffle = 'shuffle';
  static const String sleepTimerMinutes = 'sleep_timer_minutes';
  static const String audioQuality = 'audio_quality';
  static const String sourceSelection = 'source_selection';
  static const String resumePlayback = 'resume_playback';
  static const String autoPlayNext = 'auto_play_next';
  static const String shuffleDefault = 'shuffle_default';
  static const String repeatDefault = 'repeat_default';
  static const String crossfadeEnabled = 'crossfade_enabled';
  static const String crossfadeDurationSeconds = 'crossfade_duration_seconds';
  static const String smartShuffleEnabled = 'smart_shuffle_enabled';
  static const String gaplessPlaybackEnabled = 'gapless_playback';
  static const String lastScanTime = 'last_scan_time';
  static const String mediaNotificationEnabled = 'media_notification_enabled';
  static const String lastSignedInUserId = 'last_signed_in_user_id';
  static const String backgroundPlaybackEnabled = 'background_playback_enabled';
  static const String lockScreenControlsEnabled =
      'lock_screen_controls_enabled';
  static const String lastSyncTimestamp = 'last_sync_timestamp';
  static const String hasSeenWelcome = 'has_seen_welcome';
  static const String themeMode = 'theme_mode';
  static const String dismissedUpdateVersionCode =
      'dismissed_update_version_code';
  static const String cachedActiveReleaseJson = 'cached_active_release_json';
  static const String lastUpdateCheckTimestamp = 'last_update_check_timestamp';
  static const String recommendationMemoryPrefix = 'rec_memory_v1_';
}
