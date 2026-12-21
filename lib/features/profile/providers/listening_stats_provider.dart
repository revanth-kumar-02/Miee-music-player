import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/storage/adapters/history_entry.dart';
import '../../../core/storage/adapters/track_hive_model.dart';
import '../../../core/storage/hive_boxes.dart';
import '../../../core/sync/history_merge_helper.dart';
import '../../../core/sync/offline_operation.dart';
import '../../../core/sync/supabase_config.dart';
import '../../auth/providers/auth_providers.dart';
import '../../library/providers/library_providers.dart';

/// Abstraction for reading/writing per-user cached listening statistics and
/// fetching remote history rows so `ListeningStatsNotifier` can be tested
/// deterministically without live Supabase or Hive.
abstract class ListeningStatsDataSource {
  ListeningStats? readCachedStats(String userId);
  Future<void> writeCachedStats(String userId, ListeningStats stats);
  Future<List<HistoryEntry>> fetchRemoteHistory(String userId);
  List<HistoryEntry> readPendingOfflineEvents();
}

class DefaultListeningStatsDataSource implements ListeningStatsDataSource {
  static String _cacheKey(String userId) => 'listening_stats_cache_v1_$userId';

  @override
  ListeningStats? readCachedStats(String userId) {
    try {
      if (!Hive.isBoxOpen(HiveBoxes.preferences)) return null;
      final raw =
          Hive.box<dynamic>(HiveBoxes.preferences).get(_cacheKey(userId));
      if (raw is! String || raw.isEmpty) return null;
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final songs = (map['totalSongsPlayed'] as num?)?.toInt();
      final secs = (map['totalListeningSecs'] as num?)?.toInt();
      final topArtist = map['topArtist']?.toString();
      if (songs == null || secs == null || songs < 0 || secs < 0) return null;
      return ListeningStats(
        totalSongsPlayed: songs,
        totalListeningSecs: secs,
        topArtist:
            (topArtist != null && topArtist.isNotEmpty) ? topArtist : 'None',
      );
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> writeCachedStats(String userId, ListeningStats stats) async {
    try {
      if (!Hive.isBoxOpen(HiveBoxes.preferences)) return;
      final encoded = jsonEncode({
        'totalSongsPlayed': stats.totalSongsPlayed,
        'totalListeningSecs': stats.totalListeningSecs,
        'topArtist': stats.topArtist,
        'updatedAtMs': DateTime.now().toUtc().millisecondsSinceEpoch,
      });
      await Hive.box<dynamic>(HiveBoxes.preferences)
          .put(_cacheKey(userId), encoded);
    } catch (e) {
      debugPrint('[ListeningStats] Cache write skipped: $e');
    }
  }

  @override
  Future<List<HistoryEntry>> fetchRemoteHistory(String userId) async {
    if (!SupabaseConfig.hasActiveSupabase || !SupabaseConfig.isInitialized) {
      throw StateError('Supabase is not available.');
    }
    final client = Supabase.instance.client;
    const pageSize = 1000;
    final all = <HistoryEntry>[];
    int offset = 0;

    while (true) {
      final rows = await client
          .from('history')
          .select(
              'track_id, title, artist, image_url, duration, file_path, played_at')
          .eq('user_id', userId)
          .order('played_at', ascending: false)
          .range(offset, offset + pageSize - 1);

      final list = rows as List;
      for (final raw in list) {
        final h = raw as Map;
        final trackId = (h['track_id'] ?? '').toString();
        if (trackId.isEmpty) continue;
        final playedAtStr = h['played_at']?.toString();
        final playedAt = playedAtStr != null
            ? (DateTime.tryParse(playedAtStr)?.toUtc() ??
                DateTime.now().toUtc())
            : DateTime.now().toUtc();

        all.add(
          HistoryEntry(
            track: TrackHiveModel(
              id: trackId,
              title: (h['title'] ?? 'Unknown Title').toString(),
              artist: (h['artist'] ?? 'Unknown Artist').toString(),
              imageUrl: (h['image_url'] ?? '').toString(),
              duration: (h['duration'] ?? '').toString(),
              filePath: h['file_path']?.toString(),
            ),
            playedAt: playedAt,
          ),
        );
      }

      if (list.length < pageSize) break;
      offset += pageSize;
    }

    return all;
  }

  @override
  List<HistoryEntry> readPendingOfflineEvents() {
    try {
      if (!Hive.isBoxOpen(HiveBoxes.offlineQueue)) return const [];
      final box = Hive.box<OfflineOperation>(HiveBoxes.offlineQueue);
      final events = <HistoryEntry>[];
      for (final op in box.values) {
        if (op.type != 'history_add') continue;
        final p = op.payload;
        final id = (p['id'] ?? '').toString();
        if (id.isEmpty) continue;
        final playedAtStr = p['playedAt']?.toString();
        final playedAt = playedAtStr != null
            ? (DateTime.tryParse(playedAtStr)?.toUtc() ?? op.timestamp.toUtc())
            : op.timestamp.toUtc();
        events.add(
          HistoryEntry(
            track: TrackHiveModel(
              id: id,
              title: (p['title'] ?? 'Unknown Title').toString(),
              artist: (p['artist'] ?? 'Unknown Artist').toString(),
              imageUrl: (p['imageUrl'] ?? '').toString(),
              duration: (p['duration'] ?? '').toString(),
              filePath: p['filePath']?.toString(),
            ),
            playedAt: playedAt,
          ),
        );
      }
      return events;
    } catch (_) {
      return const [];
    }
  }
}

final listeningStatsDataSourceProvider =
    Provider<ListeningStatsDataSource>((ref) {
  return DefaultListeningStatsDataSource();
});

/// Loads accurate, non-capped listening statistics with explicit loading,
/// empty, cached-offline, and error states.
///
/// Key guarantees:
/// - Never fabricates values or falls back to the capped 100-entry
///   `recentlyPlayedProvider` shelf for authenticated users.
/// - Per-user cache ensures Account B never sees Account A's statistics.
/// - Generation token discards stale responses across account switches.
class ListeningStatsNotifier extends StateNotifier<AsyncValue<ListeningStats>> {
  final ListeningStatsDataSource _dataSource;
  String? _userId;
  bool _hasRemoteBackend;
  List<HistoryEntry> _localEvents;
  bool _localEventsLoading;
  int _generation = 0;

  ListeningStatsNotifier({
    required ListeningStatsDataSource dataSource,
    required String? userId,
    required bool hasRemoteBackend,
    required List<HistoryEntry> localEvents,
    required bool localEventsLoading,
    bool autoLoad = true,
  })  : _dataSource = dataSource,
        _userId = userId,
        _hasRemoteBackend = hasRemoteBackend,
        _localEvents = localEvents,
        _localEventsLoading = localEventsLoading,
        super(const AsyncValue.loading()) {
    if (autoLoad) {
      unawaited(refresh());
    }
  }

  /// Synchronizes inputs when auth user or local history stream updates.
  void updateInputs({
    required String? userId,
    required bool hasRemoteBackend,
    required List<HistoryEntry> localEvents,
    required bool localEventsLoading,
  }) {
    final userChanged =
        _userId != userId || _hasRemoteBackend != hasRemoteBackend;
    final localChanged = _localEventsLoading != localEventsLoading ||
        _localEvents.length != localEvents.length;

    _userId = userId;
    _hasRemoteBackend = hasRemoteBackend;
    _localEvents = localEvents;
    _localEventsLoading = localEventsLoading;

    if (userChanged) {
      // Immediately clear previous account's stats so zero leakage can occur.
      state = const AsyncValue.loading();
      unawaited(refresh());
    } else if (localChanged &&
        (_userId == null || _userId!.isEmpty || !_hasRemoteBackend)) {
      unawaited(refresh());
    }
  }

  Future<void> refresh() async {
    final gen = ++_generation;
    final uid = _userId;

    // Guest / offline-only mode: derive strictly from real local history once loaded.
    if (uid == null || uid.isEmpty || !_hasRemoteBackend) {
      if (_localEventsLoading) {
        if (mounted && gen == _generation) {
          state = const AsyncValue.loading();
        }
        return;
      }
      final pendingOffline = _dataSource.readPendingOfflineEvents();
      final combinedLocal = HistoryMergeHelper.mergeEvents(
        local: _localEvents,
        remote: pendingOffline,
      );
      if (mounted && gen == _generation) {
        state = AsyncValue.data(HistoryMergeHelper.computeStats(combinedLocal));
      }
      return;
    }

    // Authenticated user: show ONLY this user's previously verified cached stats
    // while refreshing — NEVER the capped 100-entry shelf or fabricated defaults.
    final cached = _dataSource.readCachedStats(uid);
    if (mounted && gen == _generation) {
      state =
          cached != null ? AsyncValue.data(cached) : const AsyncValue.loading();
    }

    try {
      final remoteEvents = await _dataSource.fetchRemoteHistory(uid);
      if (!mounted || gen != _generation) return;

      final pendingOffline = _dataSource.readPendingOfflineEvents();
      final combinedLocal = HistoryMergeHelper.mergeEvents(
        local: _localEvents,
        remote: pendingOffline,
      );
      final merged = HistoryMergeHelper.mergeEvents(
        local: combinedLocal,
        remote: remoteEvents,
      );
      final stats = HistoryMergeHelper.computeStats(merged);
      await _dataSource.writeCachedStats(uid, stats);
      if (!mounted || gen != _generation) return;
      state = AsyncValue.data(stats);
    } catch (e, st) {
      if (!mounted || gen != _generation) return;
      debugPrint('[ListeningStats] Remote fetch failed: $e');
      if (cached != null) {
        // Offline / transient error with valid per-user cache: keep real cached values.
        state = AsyncValue.data(cached);
      } else {
        // No valid cache available: report error explicitly instead of fabricating data.
        state = AsyncValue.error(e, st);
      }
    }
  }
}

final listeningStatsProvider =
    StateNotifierProvider<ListeningStatsNotifier, AsyncValue<ListeningStats>>(
  (ref) {
    final dataSource = ref.watch(listeningStatsDataSourceProvider);
    final authUser = ref.watch(currentAuthUserProvider);
    final recentlyPlayedAsync = ref.watch(recentlyPlayedProvider);
    final hasRemote =
        SupabaseConfig.hasActiveSupabase && SupabaseConfig.isInitialized;

    return ListeningStatsNotifier(
      dataSource: dataSource,
      userId: authUser?.uid,
      hasRemoteBackend: hasRemote,
      localEvents: recentlyPlayedAsync.valueOrNull ?? const <HistoryEntry>[],
      localEventsLoading: recentlyPlayedAsync.isLoading,
    );
  },
);
