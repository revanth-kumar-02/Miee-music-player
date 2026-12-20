import '../storage/adapters/history_entry.dart';
import '../storage/adapters/track_hive_model.dart';

/// Aggregated listening statistics derived from unique playback events.
class ListeningStats {
  final int totalSongsPlayed;
  final int totalListeningSecs;
  final String topArtist;

  const ListeningStats({
    required this.totalSongsPlayed,
    required this.totalListeningSecs,
    required this.topArtist,
  });

  String get totalListeningMinutesFormatted =>
      (totalListeningSecs / 60.0).toStringAsFixed(1);

  static const ListeningStats empty = ListeningStats(
    totalSongsPlayed: 0,
    totalListeningSecs: 0,
    topArtist: 'None',
  );
}

/// Pure, deterministic helper for merging, deduplicating, and aggregating
/// playback history entries across local Hive storage, offline queues, and
/// remote Supabase rows without data loss or duplicate inflation.
class HistoryMergeHelper {
  HistoryMergeHelper._();

  /// Normalizes track IDs so `youtube_abc` and `abc` share one canonical identity.
  static String normalizeTrackId(String rawId) {
    final trimmed = rawId.trim();
    if (trimmed.startsWith('youtube_')) {
      return trimmed.substring('youtube_'.length);
    }
    return trimmed;
  }

  /// Stable event key for an individual playback session.
  /// Rounds UTC timestamps to whole seconds so local microsecond precision and
  /// Postgres `timestamptz` round-tripping never turn one play into two rows.
  static String eventKey(String rawTrackId, DateTime playedAt) {
    final normId = normalizeTrackId(rawTrackId);
    final utcSeconds = playedAt.toUtc().millisecondsSinceEpoch ~/ 1000;
    return '${normId}_$utcSeconds';
  }

  /// Parses `"m:ss"` or `"h:mm:ss"` duration strings safely into seconds.
  /// Returns `0` for null, empty, or malformed values.
  static int parseDurationSeconds(String? duration) {
    if (duration == null) return 0;
    final trimmed = duration.trim();
    if (trimmed.isEmpty) return 0;
    final parts = trimmed.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = int.tryParse(parts[1]) ?? 0;
      return (m >= 0 && s >= 0) ? (m * 60 + s) : 0;
    }
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final s = int.tryParse(parts[2]) ?? 0;
      return (h >= 0 && m >= 0 && s >= 0) ? (h * 3600 + m * 60 + s) : 0;
    }
    return 0;
  }

  /// Picks the more trustworthy duration string when reconciling local and remote
  /// copies of the same track/event. Never lets an empty or synthetic `'3:00'`
  /// fallback overwrite a genuine non-empty duration.
  static String pickBetterDuration(String? primary, String? secondary) {
    final p = (primary ?? '').trim();
    final s = (secondary ?? '').trim();
    final pValid = parseDurationSeconds(p) > 0;
    final sValid = parseDurationSeconds(s) > 0;

    if (pValid && sValid) {
      if (p == '3:00' && s != '3:00') return s;
      return p;
    }
    if (pValid) return p;
    if (sValid) return s;
    return p.isNotEmpty ? p : s;
  }

  /// Merges [local] and [remote] playback events preserving every unique session
  /// (keyed by canonical `trackId` + UTC second), ordered newest-first.
  /// Never truncates the event log.
  static List<HistoryEntry> mergeEvents({
    required List<HistoryEntry> local,
    required List<HistoryEntry> remote,
  }) {
    final byEvent = <String, HistoryEntry>{};
    final knownDurationByTrack = <String, String>{};

    void recordKnownDuration(HistoryEntry e) {
      final normId = normalizeTrackId(e.track.id);
      if (normId.isEmpty) return;
      final existing = knownDurationByTrack[normId];
      final picked = pickBetterDuration(existing, e.track.duration);
      if (parseDurationSeconds(picked) > 0) {
        knownDurationByTrack[normId] = picked;
      }
    }

    for (final e in [...local, ...remote]) {
      recordKnownDuration(e);
    }

    void upsert(HistoryEntry incoming) {
      final utcTime = incoming.playedAt.toUtc();
      final key = eventKey(incoming.track.id, utcTime);
      final existing = byEvent[key];
      final normId = normalizeTrackId(incoming.track.id);
      final bestKnownDuration = knownDurationByTrack[normId];

      if (existing == null) {
        final dur = pickBetterDuration(incoming.track.duration, bestKnownDuration);
        byEvent[key] = HistoryEntry(
          track: _copyTrack(incoming.track, duration: dur),
          playedAt: utcTime,
        );
        return;
      }

      final dur = pickBetterDuration(
        pickBetterDuration(existing.track.duration, incoming.track.duration),
        bestKnownDuration,
      );
      final image = existing.track.imageUrl.trim().isNotEmpty
          ? existing.track.imageUrl
          : incoming.track.imageUrl;
      final filePath =
          (existing.track.filePath != null && existing.track.filePath!.isNotEmpty)
              ? existing.track.filePath
              : incoming.track.filePath;

      byEvent[key] = HistoryEntry(
        track: _copyTrack(
          existing.track,
          imageUrl: image,
          duration: dur,
          filePath: filePath,
        ),
        playedAt: existing.playedAt.isAfter(utcTime) ? existing.playedAt : utcTime,
      );
    }

    for (final l in local) {
      upsert(l);
    }
    for (final r in remote) {
      upsert(r);
    }

    final merged = byEvent.values.toList()
      ..sort((a, b) => b.playedAt.compareTo(a.playedAt));
    return merged;
  }

  /// Builds the deduplicated "Recently Played" shelf (one row per canonical track,
  /// newest play kept, capped at [maxEntries]).
  static List<HistoryEntry> buildRecentlyPlayedShelf({
    required List<HistoryEntry> local,
    required List<HistoryEntry> remote,
    int maxEntries = 100,
  }) {
    final allEvents = mergeEvents(local: local, remote: remote);
    final seenTracks = <String>{};
    final shelf = <HistoryEntry>[];

    for (final entry in allEvents) {
      final normId = normalizeTrackId(entry.track.id);
      if (normId.isEmpty || !seenTracks.add(normId)) continue;
      shelf.add(entry);
      if (shelf.length >= maxEntries) break;
    }
    return shelf;
  }

  /// Aggregates [ListeningStats] across unique playback events without capping
  /// at 100 rows. Backfills missing track durations from any known play of the
  /// same canonical track rather than inventing `'3:00'`.
  static ListeningStats computeStats(List<HistoryEntry> events) {
    if (events.isEmpty) return ListeningStats.empty;

    final uniqueEvents = mergeEvents(local: events, remote: const []);
    final artistCounts = <String, int>{};
    int totalSecs = 0;

    for (final entry in uniqueEvents) {
      totalSecs += parseDurationSeconds(entry.track.duration);
      final artist = entry.track.artist.trim();
      if (artist.isNotEmpty) {
        artistCounts[artist] = (artistCounts[artist] ?? 0) + 1;
      }
    }

    String topArtist = 'None';
    int maxCount = 0;
    artistCounts.forEach((artist, count) {
      if (count > maxCount) {
        maxCount = count;
        topArtist = artist;
      }
    });

    return ListeningStats(
      totalSongsPlayed: uniqueEvents.length,
      totalListeningSecs: totalSecs,
      topArtist: topArtist,
    );
  }

  static TrackHiveModel _copyTrack(
    TrackHiveModel src, {
    String? imageUrl,
    String? duration,
    String? filePath,
  }) {
    return TrackHiveModel(
      id: src.id,
      title: src.title,
      artist: src.artist,
      imageUrl: imageUrl ?? src.imageUrl,
      duration: duration ?? src.duration,
      filePath: filePath ?? src.filePath,
    );
  }
}
