import 'dart:async' show unawaited;
import 'package:flutter/foundation.dart';
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../../../core/storage/adapters/playback_history_entry.dart';
import '../../../core/storage/adapters/track_hive_model.dart';
import '../../../core/storage/hive_boxes.dart';
import '../../../core/sync/supabase_config.dart';
import '../../../shared/models/music_item.dart';
import '../../../shared/models/track.dart';
import '../../media/domain/models.dart';
import '../../recommendations/domain/music_language_service.dart';
import '../domain/listening_event.dart';
import '../domain/listening_history_repository.dart';

class SupabaseListeningHistoryRepository implements ListeningHistoryRepository {
  static const _uuid = Uuid();

  Box<PlaybackHistoryEntry> get _localBox =>
      Hive.box<PlaybackHistoryEntry>(HiveBoxes.playbackHistory);

  SupabaseClient? get _client {
    if (!SupabaseConfig.hasActiveSupabase || !SupabaseConfig.isInitialized) {
      return null;
    }
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  static String? _extractAlbum(MusicItem track) {
    if (track is Track &&
        track.albumName != null &&
        track.albumName!.trim().isNotEmpty) {
      return track.albumName!.trim();
    }
    if (track is MediaSong && track.album.trim().isNotEmpty) {
      return track.album.trim();
    }
    return null;
  }

  static String buildDeterministicEventId({
    required String uid,
    required String trackId,
    required DateTime playedAtUtc,
  }) {
    return _uuid.v5(
      Namespace.url.value,
      'miee:listening:$uid:$trackId:${playedAtUtc.toUtc().toIso8601String()}',
    );
  }

  @override
  Future<void> recordListeningEvent({
    required String? uid,
    required MusicItem track,
    required int listenedSec,
    required int durationSec,
  }) async {
    // Only record genuine listening sessions of at least 3 seconds (excludes 0-2s misclicks / stream stalls)
    if (listenedSec < 3) return;

    final ratio =
        durationSec > 0 ? (listenedSec / durationSec).clamp(0.0, 1.0) : 0.0;
    final nowUtc = DateTime.now().toUtc();
    final albumName = _extractAlbum(track);
    final eventId = (uid != null && uid.isNotEmpty)
        ? buildDeterministicEventId(
            uid: uid,
            trackId: track.id,
            playedAtUtc: nowUtc,
          )
        : _uuid.v4();

    final durableTrack = Track(
      id: track.id,
      title: track.title,
      artist: track.artist,
      imageUrl: track.imageUrl,
      duration: track.duration,
      filePath: track.filePath,
      albumName: albumName,
    );

    final entry = PlaybackHistoryEntry(
      track: TrackHiveModel.fromTrack(durableTrack),
      startTime: nowUtc,
      completionPercent: ratio,
      userId: uid,
      listenedSec: listenedSec,
      albumName: albumName,
      eventId: eventId,
      syncedToCloud: false,
    );

    dynamic hiveKey;
    try {
      hiveKey = await _localBox.add(entry);
    } catch (e) {
      debugPrint('[ListeningHistory] Local record error: $e');
      return;
    }

    if (uid != null && uid.isNotEmpty) {
      unawaited(_uploadSingleEvent(hiveKey, entry, uid, durationSec));
    }
  }

  Future<void> _uploadSingleEvent(
    dynamic hiveKey,
    PlaybackHistoryEntry entry,
    String uid,
    int durationSec,
  ) async {
    final client = _client;
    if (client == null) return;

    try {
      await _upsertRemoteEvent(client, entry, uid, durationSec: durationSec);
      if (hiveKey != null && _localBox.containsKey(hiveKey)) {
        await _localBox.put(hiveKey, entry.copyWith(syncedToCloud: true));
      }
    } catch (e) {
      debugPrint(
          '[ListeningHistory] Cloud upload deferred (retained offline): $e');
    }
  }

  Future<void> _upsertRemoteEvent(
    SupabaseClient client,
    PlaybackHistoryEntry entry,
    String uid, {
    int? durationSec,
  }) async {
    final parsedDur = durationSec ?? _parseDurationSec(entry.track.duration);
    final effectiveListened = entry.listenedSec ??
        (parsedDur > 0 ? (parsedDur * entry.completionPercent).round() : 0);
    final eventId = entry.eventId ??
        buildDeterministicEventId(
          uid: uid,
          trackId: entry.track.id,
          playedAtUtc: entry.startTime.toUtc(),
        );
    final language = MusicLanguageService.detectLanguage(
      entry.track.title,
      artist: entry.track.artist,
    );

    await client.from('listening_events').upsert(
      {
        'id': eventId,
        'user_id': uid,
        'track_id': entry.track.id,
        'title': entry.track.title,
        'artist': entry.track.artist,
        'album_name': entry.albumName,
        'image_url': entry.track.imageUrl,
        'duration': entry.track.duration,
        'file_path': entry.track.filePath,
        'listened_sec': effectiveListened,
        'duration_sec': parsedDur,
        'completion_ratio': entry.completionPercent,
        'source': entry.track.id.startsWith('youtube_') ? 'youtube' : 'local',
        'language': language,
        'played_at': entry.startTime.toUtc().toIso8601String(),
      },
      onConflict: 'id',
      ignoreDuplicates: true,
    );
  }

  /// Synchronizes any unsynced local listening events for [uid] to Supabase.
  Future<int> syncPendingEvents(String uid) async {
    final client = _client;
    if (client == null || uid.isEmpty) return 0;

    int syncedCount = 0;
    for (final key in _localBox.keys.toList()) {
      final entry = _localBox.get(key);
      if (entry == null || entry.userId != uid || entry.syncedToCloud) continue;
      try {
        await _upsertRemoteEvent(client, entry, uid);
        await _localBox.put(key, entry.copyWith(syncedToCloud: true));
        syncedCount++;
      } catch (e) {
        debugPrint('[ListeningHistory] Retry sync deferred for key $key: $e');
      }
    }
    return syncedCount;
  }

  /// Restores cloud listening events for [uid] within calendar [year] UTC
  /// into local Hive (for fresh installs / device switches), deduplicated by eventId.
  Future<int> hydrateYearFromCloud(String uid, int year) async {
    final client = _client;
    if (client == null || uid.isEmpty) return 0;

    final startUtc = DateTime.utc(year, 1, 1);
    final endUtc = DateTime.utc(year + 1, 1, 1);

    try {
      await syncPendingEvents(uid);

      final rows = await client
          .from('listening_events')
          .select()
          .eq('user_id', uid)
          .gte('played_at', startUtc.toIso8601String())
          .lt('played_at', endUtc.toIso8601String())
          .order('played_at', ascending: true);

      final existingIds = <String>{};
      for (final e in _localBox.values) {
        if (e.userId == uid && e.eventId != null) {
          existingIds.add(e.eventId!);
        }
      }

      int inserted = 0;
      for (final raw in (rows as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        final id = row['id']?.toString();
        if (id == null || existingIds.contains(id)) continue;

        final playedAt =
            DateTime.tryParse(row['played_at']?.toString() ?? '')?.toUtc();
        if (playedAt == null) continue;

        final track = TrackHiveModel(
          id: (row['track_id'] ?? '').toString(),
          title: (row['title'] ?? 'Unknown Title').toString(),
          artist: (row['artist'] ?? 'Unknown Artist').toString(),
          imageUrl: (row['image_url'] ?? '').toString(),
          duration: (row['duration'] ?? '0:00').toString(),
          filePath: row['file_path']?.toString(),
        );

        await _localBox.add(
          PlaybackHistoryEntry(
            track: track,
            startTime: playedAt,
            completionPercent:
                (row['completion_ratio'] as num?)?.toDouble() ?? 0.0,
            userId: uid,
            listenedSec: (row['listened_sec'] as num?)?.toInt(),
            albumName: row['album_name']?.toString(),
            eventId: id,
            syncedToCloud: true,
          ),
        );
        existingIds.add(id);
        inserted++;
      }
      return inserted;
    } catch (e) {
      debugPrint('[ListeningHistory] Cloud hydration error for $year: $e');
      return 0;
    }
  }

  static int _parseDurationSec(String duration) {
    if (duration.isEmpty) return 0;
    final parts = duration.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = int.tryParse(parts[1]) ?? 0;
      return m * 60 + s;
    } else if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final s = int.tryParse(parts[2]) ?? 0;
      return h * 3600 + m * 60 + s;
    }
    return 0;
  }

  @override
  Future<List<ListeningEvent>> getRecentHistory({
    required String? uid,
    int limit = 30,
  }) async {
    var localEntries = _localBox.values.toList();

    // Strict account isolation: never mix authenticated & guest or cross-account events
    if (uid != null && uid.isNotEmpty) {
      localEntries = localEntries.where((e) => e.userId == uid).toList();
    } else {
      localEntries = localEntries.where((e) => e.userId == null).toList();
    }

    localEntries.sort((a, b) => b.startTime.compareTo(a.startTime));

    return localEntries.take(limit).map((entry) {
      final parsedDurationSec = _parseDurationSec(entry.track.duration);
      final effectiveDur = parsedDurationSec > 0 ? parsedDurationSec : 180;
      final listenedSec = entry.listenedSec ??
          (effectiveDur * entry.completionPercent).round();
      final language = MusicLanguageService.detectLanguage(
        entry.track.title,
        artist: entry.track.artist,
      );

      return ListeningEvent(
        id: entry.eventId ?? entry.key?.toString() ?? UniqueKey().toString(),
        trackId: entry.track.id,
        title: entry.track.title,
        artist: entry.track.artist,
        imageUrl: entry.track.toTrack().imageUrl,
        source: entry.track.id.startsWith('youtube_') ? 'youtube' : 'local',
        timestamp: entry.startTime,
        durationSec: effectiveDur,
        listenedSec: listenedSec,
        completionRatio: entry.completionPercent,
        language: language,
        userId: entry.userId ?? uid,
      );
    }).toList();
  }

  @override
  Future<void> clearHistory(String? uid) async {
    if (uid != null && uid.isNotEmpty) {
      final keysToDelete = <dynamic>[];
      for (final key in _localBox.keys) {
        final entry = _localBox.get(key);
        if (entry != null && entry.userId == uid) {
          keysToDelete.add(key);
        }
      }
      await _localBox.deleteAll(keysToDelete);
    } else {
      final keysToDelete = <dynamic>[];
      for (final key in _localBox.keys) {
        final entry = _localBox.get(key);
        if (entry != null && entry.userId == null) {
          keysToDelete.add(key);
        }
      }
      await _localBox.deleteAll(keysToDelete);
    }
  }
}
