import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:Miee/core/storage/adapters/history_entry.dart';
import 'package:Miee/core/storage/adapters/playback_history_entry.dart';
import 'package:Miee/core/storage/adapters/track_hive_model.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/core/sync/history_merge_helper.dart';
import 'package:Miee/features/history/data/supabase_listening_history_repository.dart';
import 'package:Miee/shared/models/track.dart';

HistoryEntry _entry({
  required String id,
  required String title,
  required String artist,
  required String duration,
  required DateTime playedAt,
  String imageUrl = '',
}) {
  return HistoryEntry(
    track: TrackHiveModel(
      id: id,
      title: title,
      artist: artist,
      imageUrl: imageUrl,
      duration: duration,
    ),
    playedAt: playedAt,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Listening Statistics & History Sync Regression Tests', () {
    test('Test 1 — Normal sync: older/incomplete remote snapshot never loses local stats', () {
      final base = DateTime.utc(2026, 12, 20, 10, 0, 0);
      // 100 local songs summing to 531.2 min (~31,872 seconds)
      final local = <HistoryEntry>[
        for (int i = 0; i < 99; i++)
          _entry(
            id: 'track_$i',
            title: 'Song $i',
            artist: 'Artist A',
            duration: '5:00', // 300s * 99 = 29,700s
            playedAt: base.add(Duration(minutes: i)),
          ),
        _entry(
          id: 'track_99',
          title: 'Long OST Mix',
          artist: 'Sai Abhyankkar',
          duration: '36:12', // 2,172s -> total = 31,872s = 531.2 min
          playedAt: base.subtract(const Duration(minutes: 1)),
        ),
      ];

      // Older/incomplete remote snapshot (missing durations & fewer rows)
      final remote = <HistoryEntry>[
        _entry(
          id: 'track_0',
          title: 'Song 0',
          artist: 'Artist A',
          duration: '', // missing duration on remote must not clobber local
          playedAt: base,
        ),
        _entry(
          id: 'track_1',
          title: 'Song 1',
          artist: 'Artist A',
          duration: '3:00', // synthetic fallback must not overwrite local 5:00
          playedAt: base.add(const Duration(minutes: 1)),
        ),
      ];

      final mergedEvents = HistoryMergeHelper.mergeEvents(
        local: local,
        remote: remote,
      );
      final stats = HistoryMergeHelper.computeStats(mergedEvents);

      expect(stats.totalSongsPlayed, 100);
      expect(stats.totalListeningMinutesFormatted, '531.2');
    });

    test('Test 2 — Remote has newer data: independent local and remote sessions merge exactly once', () {
      final t1 = DateTime.utc(2026, 12, 20, 12, 0, 0);
      final t2 = DateTime.utc(2026, 12, 20, 12, 10, 0);
      final t3 = DateTime.utc(2026, 12, 20, 12, 20, 0);

      final local = [
        _entry(id: 'youtube_a', title: 'A', artist: 'X', duration: '4:00', playedAt: t1),
        _entry(id: 'youtube_b', title: 'B', artist: 'Y', duration: '3:30', playedAt: t2),
      ];
      final remote = [
        _entry(id: 'b', title: 'B', artist: 'Y', duration: '3:30', playedAt: t2), // same session, different prefix
        _entry(id: 'c', title: 'C', artist: 'Z', duration: '5:00', playedAt: t3), // newer on remote
      ];

      final merged = HistoryMergeHelper.mergeEvents(local: local, remote: remote);
      final stats = HistoryMergeHelper.computeStats(merged);

      expect(stats.totalSongsPlayed, 3);
      expect(stats.totalListeningSecs, 240 + 210 + 300);
    });

    test('Test 3 — Repeated synchronization is strictly idempotent', () {
      final t = DateTime.utc(2026, 12, 20, 14, 0, 0);
      final local = [
        _entry(id: 't1', title: 'One', artist: 'A', duration: '4:00', playedAt: t),
        _entry(id: 't2', title: 'Two', artist: 'B', duration: '6:00', playedAt: t.add(const Duration(minutes: 5))),
      ];
      final remote = [
        _entry(id: 't1', title: 'One', artist: 'A', duration: '4:00', playedAt: t),
        _entry(id: 't3', title: 'Three', artist: 'A', duration: '2:30', playedAt: t.add(const Duration(minutes: 10))),
      ];

      final run1 = HistoryMergeHelper.mergeEvents(local: local, remote: remote);
      final run2 = HistoryMergeHelper.mergeEvents(local: run1, remote: remote);
      final run3 = HistoryMergeHelper.mergeEvents(local: run2, remote: remote);

      final s1 = HistoryMergeHelper.computeStats(run1);
      final s2 = HistoryMergeHelper.computeStats(run2);
      final s3 = HistoryMergeHelper.computeStats(run3);

      expect(s1.totalSongsPlayed, 3);
      expect(s2.totalSongsPlayed, s1.totalSongsPlayed);
      expect(s3.totalSongsPlayed, s1.totalSongsPlayed);
      expect(s2.totalListeningSecs, s1.totalListeningSecs);
      expect(s3.totalListeningSecs, s1.totalListeningSecs);
      expect(s3.topArtist, 'A');
    });

    test('Test 4 — Offline playback events merge cleanly upon reconnection', () {
      final base = DateTime.utc(2026, 12, 20, 15, 0, 0);
      final remoteBeforeOffline = [
        _entry(id: 's1', title: 'Cloud Song', artist: 'A', duration: '3:00', playedAt: base),
      ];
      final offlinePlays = [
        _entry(id: 's2', title: 'Offline 1', artist: 'B', duration: '4:15', playedAt: base.add(const Duration(minutes: 4))),
        _entry(id: 's3', title: 'Offline 2', artist: 'B', duration: '3:45', playedAt: base.add(const Duration(minutes: 9))),
      ];

      final mergedAfterReconnect = HistoryMergeHelper.mergeEvents(
        local: offlinePlays,
        remote: remoteBeforeOffline,
      );
      final stats = HistoryMergeHelper.computeStats(mergedAfterReconnect);

      expect(stats.totalSongsPlayed, 3);
      expect(stats.totalListeningSecs, 180 + 255 + 225);
    });

    test('Test 5 — Guest migration preserves local guest plays when merging with account history', () {
      final base = DateTime.utc(2026, 12, 20, 16, 0, 0);
      final guestPlays = [
        _entry(id: 'guest_1', title: 'Guest Song', artist: 'Indie', duration: '4:30', playedAt: base),
      ];
      final accountRemote = [
        _entry(id: 'acct_1', title: 'Account Song', artist: 'Pop', duration: '3:30', playedAt: base.subtract(const Duration(hours: 2))),
      ];

      // Previously _performDownloadAllRemoteData wiped local historyBox; now it merges.
      final shelf = HistoryMergeHelper.buildRecentlyPlayedShelf(
        local: guestPlays,
        remote: accountRemote,
        maxEntries: 100,
      );
      final ids = shelf.map((e) => e.track.id).toSet();

      expect(ids, containsAll(['guest_1', 'acct_1']));
      expect(shelf.length, 2);
    });

    test('Test 6 — Interrupted playback records genuine listenedSec when >= 3s and ignores < 3s misclicks', () async {
      final tempDir = await Directory.systemTemp.createTemp('miee_listen_test_');
      try {
        Hive.init(tempDir.path);
        if (!Hive.isAdapterRegistered(0)) {
          Hive.registerAdapter(TrackHiveModelAdapter());
        }
        if (!Hive.isAdapterRegistered(4)) {
          Hive.registerAdapter(PlaybackHistoryEntryAdapter());
        }
        final box = await Hive.openBox<PlaybackHistoryEntry>(HiveBoxes.playbackHistory);
        final repo = SupabaseListeningHistoryRepository();
        const track = Track(
          id: 'youtube_interrupted_1',
          title: 'Interrupted Track',
          artist: 'Composer',
          imageUrl: '',
          duration: '4:00',
          filePath: '',
        );

        // 2-second misclick -> ignored
        await repo.recordListeningEvent(
          uid: 'user-1',
          track: track,
          listenedSec: 2,
          durationSec: 240,
        );
        expect(box.length, 0);

        // 75-second partial/interrupted session -> recorded with exact listenedSec
        await repo.recordListeningEvent(
          uid: 'user-1',
          track: track,
          listenedSec: 75,
          durationSec: 240,
        );
        expect(box.length, 1);
        final saved = box.values.first;
        expect(saved.listenedSec, 75);
        expect(saved.userId, 'user-1');
        expect(saved.syncedToCloud, isFalse);

        await Hive.close();
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('Test 7 — Multiple devices merge without duplicates despite ms/timezone drift', () {
      final utcTime = DateTime.utc(2026, 12, 20, 18, 40, 12, 240);
      final driftedLocalTime = DateTime.utc(2026, 12, 20, 18, 40, 12, 910).toLocal();

      final deviceA = [
        _entry(id: 'youtube_xyz', title: 'Track XYZ', artist: 'Artist', duration: '4:20', playedAt: utcTime),
        _entry(id: 'devA_only', title: 'Device A', artist: 'Artist', duration: '3:10', playedAt: utcTime.add(const Duration(minutes: 5))),
      ];
      final deviceB = [
        // Same play from device A round-tripped through timestamptz with ms drift
        _entry(id: 'xyz', title: 'Track XYZ', artist: 'Artist', duration: '', playedAt: driftedLocalTime),
        _entry(id: 'devB_only', title: 'Device B', artist: 'Artist', duration: '2:50', playedAt: utcTime.add(const Duration(minutes: 10))),
      ];

      final merged = HistoryMergeHelper.mergeEvents(local: deviceA, remote: deviceB);
      final stats = HistoryMergeHelper.computeStats(merged);

      expect(stats.totalSongsPlayed, 3);
      // Duration preserved from deviceA (260s) + 190s + 170s = 620s
      expect(stats.totalListeningSecs, 620);
    });

    test('Test 8 — Repeated plays of the same song are preserved as distinct events (>100 uncapped)', () {
      final base = DateTime.utc(2026, 12, 1, 0, 0, 0);
      // 120 distinct play sessions of the same 2-minute song
      final sessions = List.generate(
        120,
        (i) => _entry(
          id: 'repeat_track',
          title: 'Replay Anthem',
          artist: 'Fav Artist',
          duration: '2:00',
          playedAt: base.add(Duration(minutes: i * 3)),
        ),
      );

      final stats = HistoryMergeHelper.computeStats(sessions);
      expect(stats.totalSongsPlayed, 120); // NOT capped at 100
      expect(stats.totalListeningSecs, 120 * 120); // 240.0 min
      expect(stats.topArtist, 'Fav Artist');

      // Meanwhile the Recently Played *shelf* remains deduplicated & compact (1 unique track)
      final shelf = HistoryMergeHelper.buildRecentlyPlayedShelf(
        local: sessions,
        remote: const [],
        maxEntries: 100,
      );
      expect(shelf.length, 1);
    });
  });
}
