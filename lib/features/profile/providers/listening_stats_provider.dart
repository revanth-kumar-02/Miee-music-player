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

/// Computes accurate, non-capped listening statistics from all unique playback
/// events in `public.history` merged with local `recentlyPlayed` and any
/// queued offline `history_add` operations.
///
/// Requires zero database schema changes and never drops valid local plays.
final listeningStatsProvider = FutureProvider<ListeningStats>((ref) async {
  final authUser = ref.watch(currentAuthUserProvider);
  final localHistory = ref.watch(recentlyPlayedProvider).valueOrNull ??
      const <HistoryEntry>[];

  // Include any unsynced offline history_add operations so offline plays
  // appear immediately and survive until cloud sync completes.
  final pendingOfflineEvents = _readPendingOfflineHistoryEvents();
  final combinedLocal = HistoryMergeHelper.mergeEvents(
    local: localHistory,
    remote: pendingOfflineEvents,
  );

  final uid = authUser?.uid;
  if (uid == null ||
      uid.isEmpty ||
      !SupabaseConfig.hasActiveSupabase ||
      !SupabaseConfig.isInitialized) {
    return HistoryMergeHelper.computeStats(combinedLocal);
  }

  try {
    final client = Supabase.instance.client;
    final remoteEvents = await _fetchAllHistoryEvents(client, uid);
    final merged = HistoryMergeHelper.mergeEvents(
      local: combinedLocal,
      remote: remoteEvents,
    );
    return HistoryMergeHelper.computeStats(merged);
  } catch (e) {
    debugPrint('[ListeningStats] Falling back to local events: $e');
    return HistoryMergeHelper.computeStats(combinedLocal);
  }
});

Future<List<HistoryEntry>> _fetchAllHistoryEvents(
  SupabaseClient client,
  String userId,
) async {
  const pageSize = 1000;
  final all = <HistoryEntry>[];
  int offset = 0;

  while (true) {
    final rows = await client
        .from('history')
        .select('track_id, title, artist, image_url, duration, file_path, played_at')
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
          ? (DateTime.tryParse(playedAtStr)?.toUtc() ?? DateTime.now().toUtc())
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

List<HistoryEntry> _readPendingOfflineHistoryEvents() {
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
