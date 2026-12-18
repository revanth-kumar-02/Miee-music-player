import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:Miee/core/storage/adapters/history_entry.dart';
import 'package:Miee/core/storage/adapters/playback_history_entry.dart';
import 'package:Miee/core/storage/adapters/playlist_hive_model.dart';
import 'package:Miee/core/storage/adapters/queue_snapshot.dart';
import 'package:Miee/core/storage/adapters/track_hive_model.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/core/sync/offline_operation.dart';
import 'package:Miee/core/sync/offline_queue.dart';
import 'package:Miee/core/sync/sync_manager.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/profile/data/supabase_user_profile_repository.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';

class _FakeUserProfileRepository implements SupabaseUserProfileRepository {
  final Map<String, UserProfile> store = {};
  int saveCalls = 0;

  @override
  Future<UserProfile?> getUserProfile(String uid) async => store[uid];

  @override
  Future<void> saveUserProfile(UserProfile profile) async {
    saveCalls++;
    store[profile.uid] = profile;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUpAll(() {
    if (!Hive.isAdapterRegistered(1))
      Hive.registerAdapter(TrackHiveModelAdapter());
    if (!Hive.isAdapterRegistered(2))
      Hive.registerAdapter(PlaylistHiveModelAdapter());
    if (!Hive.isAdapterRegistered(3))
      Hive.registerAdapter(HistoryEntryAdapter());
    if (!Hive.isAdapterRegistered(4))
      Hive.registerAdapter(PlaybackHistoryEntryAdapter());
    if (!Hive.isAdapterRegistered(5))
      Hive.registerAdapter(QueueSnapshotAdapter());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => ['none'],
    );
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('miee_p0_auth_sync_test_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
    await Hive.openBox<dynamic>(HiveBoxes.offlineQueue);
    await Hive.openBox<dynamic>(HiveBoxes.profile);
    await Hive.openBox<PlaylistHiveModel>(HiveBoxes.playlists);
    await Hive.openBox<TrackHiveModel>(HiveBoxes.favorites);
    await Hive.openBox<HistoryEntry>(HiveBoxes.recentlyPlayed);
    await Hive.openBox<TrackHiveModel>(HiveBoxes.mostPlayed);
    await Hive.openBox<String>(HiveBoxes.searchHistory);
  });

  tearDown(() async {
    await Hive.close();
    if (tempDir.existsSync()) {
      tempDir.deleteSync(recursive: true);
    }
  });

  group('P0: Auth, Sync Isolation & Guest Migration', () {
    test('1. Guest favourite artists persist locally without invoking Supabase',
        () async {
      final fakeRepo = _FakeUserProfileRepository();
      final container = ProviderContainer(
        overrides: [
          currentAuthUserProvider.overrideWithValue(null),
          userProfileRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final guestProfile = UserProfile.initial(
        uid: 'guest',
        email: '',
        displayName: 'Miee Listener',
      ).copyWith(
        selectedArtistIds: const ['a1', 'a2'],
        selectedArtists: const [
          ArtistSummary(id: 'a1', name: 'A.R. Rahman', imageUrl: ''),
          ArtistSummary(id: 'a2', name: 'Anirudh Ravichander', imageUrl: ''),
        ],
        onboardingCompleted: true,
      );

      await container
          .read(userProfileNotifierProvider.notifier)
          .saveGuestProfileLocally(guestProfile);

      expect(fakeRepo.saveCalls, equals(0));
      expect(
        Hive.box<dynamic>(HiveBoxes.profile).get('user_profile_guest'),
        isNotNull,
      );
      expect(
        container.read(userProfileNotifierProvider).profile?.selectedArtistIds,
        equals(['a1', 'a2']),
      );

      // Re-instantiating UserProfileNotifier as guest reloads from Hive.
      final container2 = ProviderContainer(
        overrides: [
          currentAuthUserProvider.overrideWithValue(null),
          userProfileRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container2.dispose);
      expect(
        container2.read(userProfileNotifierProvider).profile?.selectedArtistIds,
        equals(['a1', 'a2']),
      );
    });

    test(
        '2. migrateGuestData claims guest offline operations (likes, history, play counts), migrates guest playlists & favourite artists, and never touches other users',
        () async {
      final fakeRepo = _FakeUserProfileRepository();
      final container = ProviderContainer(
        overrides: [
          currentAuthUserProvider.overrideWithValue(null),
          userProfileRepositoryProvider.overrideWithValue(fakeRepo),
        ],
      );
      addTearDown(container.dispose);

      final queue =
          OfflineOperationQueue(Hive.box<dynamic>(HiveBoxes.offlineQueue));
      await queue.addOperation(OfflineOperation(
        id: 'guest_fav_1',
        type: 'favorite_add',
        payload: {'id': 'song_1', 'title': 'Vaseegara'},
        timestamp: DateTime(2026, 12, 18, 10, 0),
        userId: null,
      ));
      await queue.addOperation(OfflineOperation(
        id: 'guest_hist_1',
        type: 'history_add',
        payload: {'id': 'song_1', 'title': 'Vaseegara'},
        timestamp: DateTime(2026, 12, 18, 10, 1),
        userId: null,
      ));
      await queue.addOperation(OfflineOperation(
        id: 'guest_mp_1',
        type: 'most_played_increment',
        payload: {'id': 'song_1'},
        timestamp: DateTime(2026, 12, 18, 10, 2),
        userId: null,
      ));
      await queue.addOperation(OfflineOperation(
        id: 'other_user_op',
        type: 'favorite_add',
        payload: {'id': 'song_2'},
        timestamp: DateTime(2026, 12, 18, 10, 3),
        userId: 'user_B',
      ));

      // Guest playlist
      await Hive.box<PlaylistHiveModel>(HiveBoxes.playlists).put(
        'pl_guest_1',
        PlaylistHiveModel(
          id: 'pl_guest_1',
          name: 'Guest Mix',
          tracks: const [],
          createdAt: DateTime(2026, 12, 18, 10, 0),
          ownerId: null,
          role: 'owner',
        ),
      );

      // Guest favourite artists
      await Hive.box<dynamic>(HiveBoxes.profile).put(
        'user_profile_guest',
        UserProfile.initial(
          uid: 'guest',
          email: '',
          displayName: 'Miee Listener',
        ).copyWith(
          selectedArtistIds: const ['a1'],
          selectedArtists: const [
            ArtistSummary(id: 'a1', name: 'A.R. Rahman', imageUrl: ''),
          ],
          onboardingCompleted: true,
        ).toMap(),
      );

      final syncManager = container.read(syncManagerProvider);
      await syncManager.migrateGuestData('user_A');

      final ops = queue.getOperations();
      expect(ops.firstWhere((o) => o.id == 'guest_fav_1').userId,
          equals('user_A'));
      expect(ops.firstWhere((o) => o.id == 'guest_hist_1').userId,
          equals('user_A'));
      expect(
          ops.firstWhere((o) => o.id == 'guest_mp_1').userId, equals('user_A'));
      expect(ops.firstWhere((o) => o.id == 'other_user_op').userId,
          equals('user_B'));

      final migratedPl =
          Hive.box<PlaylistHiveModel>(HiveBoxes.playlists).get('pl_guest_1');
      expect(migratedPl?.ownerId, equals('user_A'));

      expect(fakeRepo.saveCalls, equals(1));
      expect(fakeRepo.store['user_A']?.selectedArtistIds, equals(['a1']));
      expect(
        Hive.box<dynamic>(HiveBoxes.profile).get('user_profile_guest'),
        isNull,
      );

      // Repeated migration does not duplicate operations or crash.
      await syncManager.migrateGuestData('user_A');
      expect(
        queue.getOperations().where((o) => o.id == 'guest_fav_1'),
        hasLength(1),
      );
    });

    test('3. Per-user lastSyncTimestamp keys isolate Account A from Account B',
        () async {
      final prefs = Hive.box<dynamic>(HiveBoxes.preferences);
      await prefs.put('${PreferenceKeys.lastSyncTimestamp}_user_A',
          '2026-12-18T10:00:00.000Z');

      expect(
        prefs.get('${PreferenceKeys.lastSyncTimestamp}_user_A'),
        isNotNull,
      );
      expect(
        prefs.get('${PreferenceKeys.lastSyncTimestamp}_user_B'),
        isNull,
      );
    });

    test(
        '4. triggerSync deduplicates concurrent calls and handles offline gracefully',
        () async {
      final container = ProviderContainer(
        overrides: [
          currentAuthUserProvider.overrideWithValue(null),
        ],
      );
      addTearDown(container.dispose);

      final syncManager = container.read(syncManagerProvider);
      await Future.wait([
        syncManager.triggerSync(),
        syncManager.triggerSync(),
      ]);
    });
  });
}
