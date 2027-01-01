import '../../../shared/models/music_item.dart';
import '../../../shared/models/track.dart';
import '../../history/domain/listening_event.dart';
import '../../search/domain/search_deduplicator.dart';
import '../data/radio_service.dart';

/// Describes why a recommendation queue generation occurred.
enum RecommendationTriggerReason {
  /// User manually selected a track to start a new listening session.
  manualPlayback,

  /// User manually replayed a track that was already played earlier.
  manualReplay,

  /// Automatic queue continuation while listening through an existing session.
  automaticContinuation,
}

/// Tracks identity and state for a single independent recommendation session.
class RecommendationSession {
  final String sessionId;
  final MusicItem seedTrack;
  final String seedArtist;
  final String? seedAlbum;
  final String? seedGenre;
  final String? seedLanguage;
  final RecommendationTriggerReason triggerReason;
  final DateTime createdAt;
  final int generationRound;
  final Set<String> recommendedKeys;
  final Set<String> playedKeys;
  final Set<String> skippedKeys;
  final Set<String> manualEntryKeys;

  const RecommendationSession({
    required this.sessionId,
    required this.seedTrack,
    required this.seedArtist,
    this.seedAlbum,
    this.seedGenre,
    this.seedLanguage,
    required this.triggerReason,
    required this.createdAt,
    this.generationRound = 0,
    this.recommendedKeys = const {},
    this.playedKeys = const {},
    this.skippedKeys = const {},
    this.manualEntryKeys = const {},
  });

  factory RecommendationSession.create({
    required String sessionId,
    required MusicItem seedTrack,
    required RecommendationTriggerReason triggerReason,
    String? seedGenre,
    String? seedLanguage,
    DateTime? createdAt,
  }) {
    final album = (seedTrack is Track &&
            seedTrack.albumName != null &&
            seedTrack.albumName!.trim().isNotEmpty)
        ? seedTrack.albumName!.trim()
        : null;
    return RecommendationSession(
      sessionId: sessionId,
      seedTrack: seedTrack,
      seedArtist: seedTrack.artist.trim(),
      seedAlbum: album,
      seedGenre: seedGenre,
      seedLanguage: seedLanguage,
      triggerReason: triggerReason,
      createdAt: createdAt ?? DateTime.now(),
      generationRound: 0,
    );
  }

  RecommendationSession copyWith({
    int? generationRound,
    Set<String>? recommendedKeys,
    Set<String>? playedKeys,
    Set<String>? skippedKeys,
    Set<String>? manualEntryKeys,
    String? seedLanguage,
  }) {
    return RecommendationSession(
      sessionId: sessionId,
      seedTrack: seedTrack,
      seedArtist: seedArtist,
      seedAlbum: seedAlbum,
      seedGenre: seedGenre,
      seedLanguage: seedLanguage ?? this.seedLanguage,
      triggerReason: triggerReason,
      createdAt: createdAt,
      generationRound: generationRound ?? this.generationRound,
      recommendedKeys: recommendedKeys ?? this.recommendedKeys,
      playedKeys: playedKeys ?? this.playedKeys,
      skippedKeys: skippedKeys ?? this.skippedKeys,
      manualEntryKeys: manualEntryKeys ?? this.manualEntryKeys,
    );
  }
}

/// Aggregated user taste and listening-feedback signals for recommendation ranking.
class RecommendationFeedbackSignals {
  final Set<String> likedTrackKeys;
  final Set<String> likedArtistKeys;
  final Set<String> savedAlbumKeys;
  final Set<String> followedArtistKeys;
  final List<ListeningEvent> history;
  final Map<String, double> genrePreferences;

  /// Early-skip counts recorded inside the active session (non-interruptions only).
  final Map<String, int> sessionSkipCountsByTrack;
  final Map<String, int> sessionSkipCountsByArtist;

  /// Tracks manually chosen or added to queue during the session.
  final Set<String> manualIntentKeys;

  /// Minimum early skips before a negative signal is applied (single accidental
  /// skip must never penalize a track or artist).
  static const int minRepeatedSkipThreshold = 2;

  const RecommendationFeedbackSignals({
    this.likedTrackKeys = const {},
    this.likedArtistKeys = const {},
    this.savedAlbumKeys = const {},
    this.followedArtistKeys = const {},
    this.history = const [],
    this.genrePreferences = const {},
    this.sessionSkipCountsByTrack = const {},
    this.sessionSkipCountsByArtist = const {},
    this.manualIntentKeys = const {},
  });

  /// Track keys skipped >= [minRepeatedSkipThreshold] times across history and session.
  Set<String> get repeatedEarlySkippedTrackKeys {
    final counts = <String, int>{...sessionSkipCountsByTrack};
    for (final ev in history) {
      if (ev.eventType == ListeningEventType.skip) {
        final key = RadioService.extractBaseRadioTitleKey(ev.title);
        if (key.isNotEmpty) {
          counts[key] = (counts[key] ?? 0) + 1;
        }
      }
    }
    return counts.entries
        .where((e) => e.value >= minRepeatedSkipThreshold)
        .map((e) => e.key)
        .toSet();
  }

  /// Artist keys skipped >= [minRepeatedSkipThreshold] times across history and session.
  Set<String> get repeatedEarlySkippedArtistKeys {
    final counts = <String, int>{...sessionSkipCountsByArtist};
    for (final ev in history) {
      if (ev.eventType == ListeningEventType.skip) {
        final artist = SearchDeduplicator.normalizeArtist(ev.artist);
        if (artist.isNotEmpty) {
          counts[artist] = (counts[artist] ?? 0) + 1;
        }
      }
    }
    return counts.entries
        .where((e) => e.value >= minRepeatedSkipThreshold)
        .map((e) => e.key)
        .toSet();
  }

  /// Completed play counts by normalized base title key.
  Map<String, int> get completedPlayCountsByTrack {
    final counts = <String, int>{};
    for (final ev in history) {
      if (ev.eventType == ListeningEventType.completedPlay) {
        final key = RadioService.extractBaseRadioTitleKey(ev.title);
        if (key.isNotEmpty) {
          counts[key] = (counts[key] ?? 0) + 1;
        }
      }
    }
    return counts;
  }

  /// Completed/partial meaningful play counts by normalized artist key.
  Map<String, int> get meaningfulArtistPlayCounts {
    final counts = <String, int>{};
    for (final ev in history) {
      if (ev.eventType == ListeningEventType.completedPlay ||
          ev.eventType == ListeningEventType.partialPlay) {
        final artist = SearchDeduplicator.normalizeArtist(ev.artist);
        if (artist.isNotEmpty) {
          counts[artist] = (counts[artist] ?? 0) + 1;
        }
      }
    }
    return counts;
  }

  /// Returns recording/base-title keys played within [window] of [referenceTime].
  Set<String> recentlyPlayedTrackKeys({
    required DateTime referenceTime,
    required Duration window,
  }) {
    final keys = <String>{};
    for (final ev in history) {
      if (referenceTime.difference(ev.timestamp) <= window &&
          referenceTime.difference(ev.timestamp) >= Duration.zero) {
        final base = RadioService.extractBaseRadioTitleKey(ev.title);
        if (base.isNotEmpty) keys.add(base);
        final id = ev.trackId.trim().replaceFirst('youtube_', '');
        if (id.isNotEmpty) keys.add(id);
      }
    }
    return keys;
  }
}

/// Structured diagnostics for a single recommendation generation round.
/// Intentionally excludes personal identifiers, API keys, and lyrics.
class RecommendationGenerationDiagnostics {
  final String sessionId;
  final RecommendationTriggerReason triggerReason;
  final String seedTitle;
  final String seedArtist;
  final int generationRound;
  final int rawCandidateCount;
  final int musicAcceptedCount;
  final int nonMusicRejectedCount;
  final int recordingDuplicatesRejected;
  final int recentRecommendationExclusions;
  final int recentPlaybackExclusions;
  final int languageMismatchExclusions;
  final int skipPenaltyCount;
  final int olderCandidatesReused;
  final bool isFreshQueue;
  final String freshnessReason;
  final int distinctArtists;
  final List<String> finalSelectedTitles;
  final Map<String, int> rejectionCounts;
  final Map<String, double> selectedScores;

  const RecommendationGenerationDiagnostics({
    required this.sessionId,
    required this.triggerReason,
    required this.seedTitle,
    required this.seedArtist,
    required this.generationRound,
    required this.rawCandidateCount,
    required this.musicAcceptedCount,
    required this.nonMusicRejectedCount,
    required this.recordingDuplicatesRejected,
    required this.recentRecommendationExclusions,
    required this.recentPlaybackExclusions,
    required this.languageMismatchExclusions,
    required this.skipPenaltyCount,
    required this.olderCandidatesReused,
    required this.isFreshQueue,
    required this.freshnessReason,
    required this.distinctArtists,
    required this.finalSelectedTitles,
    required this.rejectionCounts,
    required this.selectedScores,
  });

  String toLogSummary() {
    return '[AutoplayDiag] session=$sessionId trigger=${triggerReason.name} '
        'round=$generationRound seed="$seedTitle" raw=$rawCandidateCount '
        'accepted=$musicAcceptedCount nonMusicRej=$nonMusicRejectedCount '
        'dupsRej=$recordingDuplicatesRejected '
        'recentRecExcl=$recentRecommendationExclusions '
        'recentPlayExcl=$recentPlaybackExclusions '
        'langMismatch=$languageMismatchExclusions '
        'skipPenalties=$skipPenaltyCount reusedOlder=$olderCandidatesReused '
        'fresh=$isFreshQueue reason="$freshnessReason" '
        'distinctArtists=$distinctArtists selected=${finalSelectedTitles.length}';
  }
}
