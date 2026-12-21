import 'dart:async';

import 'package:Miee/core/storage/adapters/history_entry.dart';
import 'package:Miee/core/storage/adapters/track_hive_model.dart';
import 'package:Miee/core/sync/history_merge_helper.dart';
import 'package:Miee/features/profile/providers/listening_stats_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeStatsDataSource implements ListeningStatsDataSource {
  final Map<String, ListeningStats> cache = {};
  final Map<String, Completer<List<HistoryEntry>>> pendingByUser = {};
  final Map<String, List<HistoryEntry>> remoteByUser = {};
  final Map<String, Object> errorByUser = {};
  List<HistoryEntry> offlineEvents = const [];

  @override
  ListeningStats? readCachedStats(String userId) => cache[userId];

  @override
  Future<void> writeCachedStats(String userId, ListeningStats stats) async {
    cache[userId] = stats;
  }

  @override
  Future<List<HistoryEntry>> fetchRemoteHistory(String userId) {
    final err = errorByUser[userId];
    if (err != null) return Future.error(err);
    final pending = pendingByUser[userId];
    if (pending != null) return pending.future;
    return Future.value(remoteByUser[userId] ?? const []);
  }

  @override
  List<HistoryEntry> readPendingOfflineEvents() => offlineEvents;
}

HistoryEntry _entry(
  String id, {
  String artist = 'Anirudh Ravichander',
  String duration = '4:00',
  required DateTime playedAt,
}) {
  return HistoryEntry(
    track: TrackHiveModel(
      id: id,
      title: 'Track $id',
      artist: artist,
      imageUrl: '',
      duration: duration,
    ),
    playedAt: playedAt.toUtc(),
  );
}

void main() {
  final base = DateTime.utc(2026, 12, 21, 8, 0, 0);

  group('ListeningStatsNotifier state handling', () {
    test('stays in AsyncLoading without falling back to capped local shelf',
        () async {
      final ds = _FakeStatsDataSource();
      ds.pendingByUser['user_a'] = Completer<List<HistoryEntry>>();

      final notifier = ListeningStatsNotifier(
        dataSource: ds,
        userId: 'user_a',
        hasRemoteBackend: true,
        localEvents: [
          _entry('t1', duration: '3:00', playedAt: base),
          _entry('t2',
              duration: '5:00', playedAt: base.add(const Duration(minutes: 1))),
        ],
        localEventsLoading: false,
      );

      expect(notifier.state.isLoading, isTrue);
      expect(notifier.state.hasValue, isFalse);

      // Complete remote fetch with real history (3 plays = 12:00).
      ds.pendingByUser['user_a']!.complete([
        _entry('t3',
            duration: '4:00', playedAt: base.add(const Duration(minutes: 5))),
      ]);
      await Future<void>.delayed(Duration.zero);

      expect(notifier.state.hasValue, isTrue);
      final stats = notifier.state.value!;
      expect(stats.totalSongsPlayed, 3);
      expect(stats.totalListeningSecs, 720);
      expect(stats.totalListeningMinutesFormatted, '12.0');
      notifier.dispose();
    });

    test('empty remote and local history renders legitimate zeros', () async {
      final ds = _FakeStatsDataSource();
      ds.remoteByUser['user_a'] = const [];

      final notifier = ListeningStatsNotifier(
        dataSource: ds,
        userId: 'user_a',
        hasRemoteBackend: true,
        localEvents: const [],
        localEventsLoading: false,
      );
      await Future<void>.delayed(Duration.zero);

      final stats = notifier.state.value!;
      expect(stats.totalSongsPlayed, 0);
      expect(stats.totalListeningSecs, 0);
      expect(stats.totalListeningMinutesFormatted, '0.0');
      expect(stats.topArtist, 'None');
      notifier.dispose();
    });

    test(
        'remote error with no cache emits AsyncError instead of fake or partial values',
        () async {
      final ds = _FakeStatsDataSource();
      ds.errorByUser['user_a'] = Exception('Network offline');

      final notifier = ListeningStatsNotifier(
        dataSource: ds,
        userId: 'user_a',
        hasRemoteBackend: true,
        localEvents: [_entry('local_only', duration: '5:00', playedAt: base)],
        localEventsLoading: false,
      );
      await Future<void>.delayed(Duration.zero);

      expect(notifier.state.hasError, isTrue);
      expect(notifier.state.hasValue, isFalse);
      notifier.dispose();
    });

    test(
        'offline error with valid per-user cache keeps cached statistics visible',
        () async {
      final ds = _FakeStatsDataSource();
      const cached = ListeningStats(
        totalSongsPlayed: 2033,
        totalListeningSecs: 453984,
        topArtist: 'Sai Abhyankkar',
      );
      ds.cache['user_a'] = cached;
      ds.errorByUser['user_a'] = Exception('Offline');

      final notifier = ListeningStatsNotifier(
        dataSource: ds,
        userId: 'user_a',
        hasRemoteBackend: true,
        localEvents: const [],
        localEventsLoading: false,
      );
      await Future<void>.delayed(Duration.zero);

      expect(notifier.state.hasValue, isTrue);
      expect(notifier.state.value!.totalSongsPlayed, 2033);
      expect(notifier.state.value!.topArtist, 'Sai Abhyankkar');
      notifier.dispose();
    });

    test(
        'account switch isolates cache and discards stale in-flight response from previous user',
        () async {
      final ds = _FakeStatsDataSource();
      final userACompleter = Completer<List<HistoryEntry>>();
      ds.pendingByUser['user_a'] = userACompleter;
      ds.cache['user_a'] = const ListeningStats(
        totalSongsPlayed: 500,
        totalListeningSecs: 100000,
        topArtist: 'Artist A',
      );
      ds.remoteByUser['user_b'] = [
        _entry('b1', artist: 'Artist B', duration: '2:30', playedAt: base),
      ];

      final notifier = ListeningStatsNotifier(
        dataSource: ds,
        userId: 'user_a',
        hasRemoteBackend: true,
        localEvents: const [],
        localEventsLoading: false,
      );

      expect(notifier.state.value?.totalSongsPlayed, 500);

      // Switch to user_b (no cache yet) -> immediately clears user_a's stats!
      notifier.updateInputs(
        userId: 'user_b',
        hasRemoteBackend: true,
        localEvents: const [],
        localEventsLoading: false,
      );
      // Stale user_a response resolves late and MUST be ignored.
      userACompleter.complete([
        _entry('a_stale',
            artist: 'Stale Artist', duration: '9:00', playedAt: base),
      ]);
      await Future<void>.delayed(Duration.zero);

      final statsB = notifier.state.value!;
      expect(statsB.totalSongsPlayed, 1);
      expect(statsB.totalListeningSecs, 150);
      expect(statsB.topArtist, 'Artist B');
      notifier.dispose();
    });

    test(
        'guest mode waits while local history is loading then computes real stats',
        () async {
      final ds = _FakeStatsDataSource();
      final notifier = ListeningStatsNotifier(
        dataSource: ds,
        userId: null,
        hasRemoteBackend: false,
        localEvents: const [],
        localEventsLoading: true,
      );

      expect(notifier.state.isLoading, isTrue);

      notifier.updateInputs(
        userId: null,
        hasRemoteBackend: false,
        localEvents: [
          _entry('g1',
              artist: 'Guest Artist', duration: '3:30', playedAt: base),
        ],
        localEventsLoading: false,
      );
      await Future<void>.delayed(Duration.zero);

      expect(notifier.state.hasValue, isTrue);
      expect(notifier.state.value!.totalSongsPlayed, 1);
      expect(notifier.state.value!.totalListeningSecs, 210);
      expect(notifier.state.value!.topArtist, 'Guest Artist');
      notifier.dispose();
    });
  });
}
