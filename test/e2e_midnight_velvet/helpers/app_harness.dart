import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';

import 'package:Miee/app/app.dart';
import 'package:Miee/app/router/app_router.dart';
import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/audio/queue_manager.dart';
import 'package:Miee/core/storage/adapters/history_entry.dart';
import 'package:Miee/core/storage/adapters/playlist_hive_model.dart';
import 'package:Miee/core/storage/adapters/track_hive_model.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/core/sync/network_monitor.dart';
import 'package:Miee/core/sync/sync_manager.dart';
import 'package:Miee/core/widget/miee_widget_sync_service.dart';
import 'package:Miee/features/artwork/presentation/artwork_providers.dart';
import 'package:Miee/features/auth/domain/auth_user.dart';
import 'package:Miee/features/auth/presentation/auth_controller.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/connect/providers/connect_providers.dart';
import 'package:Miee/features/history/domain/listening_event.dart';
import 'package:Miee/features/history/providers/history_providers.dart';
import 'package:Miee/features/lyrics/providers/lyrics_providers.dart';
import 'package:Miee/features/media/domain/models.dart';
import 'package:Miee/features/media/providers/media_providers.dart';
import 'package:Miee/features/onboarding/providers/onboarding_providers.dart';
import 'package:Miee/features/profile/domain/profile_model.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/profile/presentation/profile_controller.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/daily_mix.dart';
import 'package:Miee/features/recommendations/providers/daily_mix_providers.dart';
import 'package:Miee/features/recommendations/providers/recommendation_providers.dart';
import 'package:Miee/features/rooms/providers/room_providers.dart';
import 'package:Miee/features/search/providers/search_providers.dart';
import 'package:Miee/features/wrapped/domain/wrapped_models.dart';
import 'package:Miee/features/wrapped/providers/wrapped_providers.dart';
import 'package:Miee/features/youtube/providers/youtube_providers.dart';
import 'package:Miee/shared/models/music_item.dart';

import 'fake_repositories.dart';
import 'fixtures.dart';
import 'test_env.dart';

/// Handle returned by [pumpMieeApp] exposing the live [ProviderContainer],
/// all deterministic fakes, and helper navigation/pumping utilities.
class MieeHarness {
  final TestEnvironment env;
  final ProviderContainer container;
  final FakeMieeAudioHandler audioHandler;
  final QueueManager queueManager;
  final FakePlayerController playerController;
  final FakeMediaRepository mediaRepository;
  final FakeSearchRepository searchRepository;
  final FakeYouTubeRepository youtubeRepository;
  final FakeArtistRepository artistRepository;
  final FakeAuthRepository authRepository;
  final FakeUserProfileRepository userProfileRepository;
  final FakeProfileRepository profileRepository;
  final FakeLyricsRepository lyricsRepository;
  final FakeListeningHistoryRepository historyRepository;
  final FakeRoomRepository roomRepository;

  const MieeHarness({
    required this.env,
    required this.container,
    required this.audioHandler,
    required this.queueManager,
    required this.playerController,
    required this.mediaRepository,
    required this.searchRepository,
    required this.youtubeRepository,
    required this.artistRepository,
    required this.authRepository,
    required this.userProfileRepository,
    required this.profileRepository,
    required this.lyricsRepository,
    required this.historyRepository,
    required this.roomRepository,
  });

  GoRouter get router => container.read(appRouterProvider);

  String get currentPath {
    final statePath = router.state.uri.path;
    if (statePath.isNotEmpty) return statePath;
    final config = router.routerDelegate.currentConfiguration;
    if (config.matches.isNotEmpty) {
      return config.matches.last.matchedLocation;
    }
    return config.uri.path;
  }

  Future<void> go(WidgetTester tester, String route) async {
    router.go(route);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
  }

  Future<void> push(WidgetTester tester, String route, {Object? extra}) async {
    unawaited(router.push(route, extra: extra));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
  }

  Future<void> pop(WidgetTester tester) async {
    if (router.canPop()) {
      router.pop();
    }
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 420));
  }
}

/// Pumps the full [MieeApp] wrapped in an isolated [ProviderScope] with all
/// external/native dependencies replaced by deterministic fakes.
Future<MieeHarness> pumpMieeApp(
  WidgetTester tester, {
  TargetPlatform platform = TargetPlatform.windows,
  Size viewport = const Size(1280, 720),
  double textScale = 1.0,
  Brightness? platformBrightness,
  Map<String, Map<dynamic, dynamic>>? restoredHiveSnapshot,
  bool isGuest = true,
  AuthUser? authUser,
  UserProfile? userProfile,
  String initialRoute = '/home',
  bool seedLibrary = true,
  bool seedRecommendations = true,
  bool seedDailyMixes = true,
  bool seedFavorites = false,
  bool seedHistory = false,
  bool seedPlaylists = false,
  bool wrappedEligible = false,
  PlaybackState? initialPlayback,
  List<MusicItem>? initialQueue,
  int initialQueueIndex = 0,
  FakeMediaRepository? customMediaRepo,
  FakeSearchRepository? customSearchRepo,
  FakeLyricsRepository? customLyricsRepo,
  FakeAuthRepository? customAuthRepo,
  FakeRoomRepository? customRoomRepo,
  FakeArtistRepository? customArtistRepo,
  FakeYouTubeRepository? customYouTubeRepo,
  FakeListeningHistoryRepository? customHistoryRepo,
  Future<RecommendationSections> Function()? recommendationsLoader,
  Future<DailyMixSnapshot> Function()? dailyMixLoader,
  List<Override> extraOverrides = const <Override>[],
}) async {
  final env = await initTestEnv(
    tester,
    platform: platform,
    viewport: viewport,
    restoredHiveSnapshot: restoredHiveSnapshot,
  );

  if (textScale != 1.0) {
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  }
  if (platformBrightness != null) {
    tester.platformDispatcher.platformBrightnessTestValue = platformBrightness;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
  }

  // Seed Hive boxes before pumping so initial provider reads reflect fixtures.
  await tester.runAsync(() async {
    if (customSearchRepo != null &&
        customSearchRepo.initialRecentSearches.isNotEmpty) {
      final searchHistBox = Hive.box<String>(HiveBoxes.searchHistory);
      for (final term in customSearchRepo.initialRecentSearches) {
        if (!searchHistBox.values.contains(term)) {
          await searchHistBox.add(term);
        }
      }
    }
    if (seedFavorites) {
      final favBox = Hive.box<TrackHiveModel>(HiveBoxes.favorites);
      for (final track in TestFixtures.sampleOnlineTracks) {
        await favBox.put(track.id, TrackHiveModel.fromTrack(track));
      }
    }
    if (seedHistory) {
      final histBox = Hive.box<HistoryEntry>(HiveBoxes.recentlyPlayed);
      for (final entry in TestFixtures.sampleHistoryEntries) {
        await histBox.add(entry);
      }
    }
    if (seedPlaylists) {
      final plBox = Hive.box<PlaylistHiveModel>(HiveBoxes.playlists);
      for (final pl in TestFixtures.samplePlaylists) {
        await plBox.put(
          pl.id,
          PlaylistHiveModel(
            id: pl.id,
            name: pl.name,
            tracks: pl.tracks.map(TrackHiveModel.fromTrack).toList(),
            createdAt: pl.createdAt,
            lastModified: pl.lastModified,
            description: pl.description,
          ),
        );
      }
    }
  });

  final audioHandler = FakeMieeAudioHandler();
  final queueManager = QueueManager();
  final playerController = FakePlayerController(
    audioHandler,
    queueManager,
    initialState: initialPlayback,
    initialQueue: initialQueue,
    startIndex: initialQueueIndex,
  );

  final mediaRepo = customMediaRepo ??
      (seedLibrary
          ? FakeMediaRepository()
          : FakeMediaRepository(
              songs: <MediaSong>[],
              albums: <MediaAlbum>[],
              artists: <MediaArtist>[],
              folders: <MediaFolder>[],
            ));

  final searchRepo = customSearchRepo ?? FakeSearchRepository();
  final youtubeRepo = customYouTubeRepo ?? FakeYouTubeRepository();
  final artistRepo = customArtistRepo ?? FakeArtistRepository();
  final authRepo = customAuthRepo ?? FakeAuthRepository(initialUser: authUser);
  final userProfileRepo = FakeUserProfileRepository(
    initialProfile: userProfile ??
        (authUser != null ? TestFixtures.sampleCompletedProfile : null),
  );
  final profileRepo = FakeProfileRepository(
    initialProfile: authUser != null
        ? ProfileModel.defaultProfile().copyWith(
            userId: authUser.uid,
            displayName: authUser.displayName ?? 'Revanth',
            isGuest: false,
          )
        : ProfileModel.guestProfile(),
  );
  final lyricsRepo = customLyricsRepo ??
      FakeLyricsRepository(lyrics: TestFixtures.sampleSyncedLyrics);
  final historyRepo = customHistoryRepo ??
      FakeListeningHistoryRepository(
        events: seedHistory
            ? TestFixtures.sampleListeningEvents
            : const <ListeningEvent>[],
      );
  final roomRepo = customRoomRepo ?? FakeRoomRepository();

  final recsValue = seedRecommendations
      ? TestFixtures.sampleRecommendations
      : const RecommendationSections();
  final dailyMixValue = seedDailyMixes
      ? TestFixtures.sampleDailyMixSnapshot
      : DailyMixSnapshot.empty('guest');

  final overrides = <Override>[
    networkMonitorProvider.overrideWithValue(FakeNetworkMonitor()),
    syncManagerProvider.overrideWithValue(FakeSyncManager()),
    widgetSyncServiceProvider.overrideWithValue(
      MieeWidgetSyncService(
        null,
        isAndroidOverride: platform == TargetPlatform.android,
        autoListen: false,
      ),
    ),
    audioHandlerProvider.overrideWithValue(audioHandler),
    queueManagerProvider.overrideWithValue(queueManager),
    playerControllerProvider.overrideWith((ref) => playerController),
    mediaRepositoryProvider.overrideWithValue(mediaRepo),
    searchRepositoryProvider.overrideWithValue(searchRepo),
    youtubeRepositoryProvider.overrideWithValue(youtubeRepo),
    artistRepositoryProvider.overrideWithValue(artistRepo),
    authRepositoryProvider.overrideWithValue(authRepo),
    authStateChangesProvider.overrideWith((ref) async* {
      yield authRepo.currentUser;
      yield* authRepo.authStateChanges;
    }),
    currentAuthUserProvider.overrideWith((ref) {
      final asyncUser = ref.watch(authStateChangesProvider);
      return asyncUser.valueOrNull ?? authRepo.currentUser;
    }),
    guestModeProvider.overrideWith((ref) => isGuest),
    authControllerProvider.overrideWith(
      (ref) => FakeAuthController(
        ref,
        authRepo,
        initialState: AuthState(isOfflineMock: authUser != null),
      ),
    ),
    userProfileRepositoryProvider.overrideWithValue(userProfileRepo),
    profileRepositoryProvider.overrideWithValue(profileRepo),
    profileProvider.overrideWith(
      (ref) => ProfileController(
        profileRepo,
        ref,
        authUser != null
            ? ProfileModel.defaultProfile().copyWith(
                userId: authUser.uid,
                displayName: authUser.displayName ?? 'Revanth',
                isGuest: false,
              )
            : ProfileModel.guestProfile(),
      ),
    ),
    lyricsRepositoryProvider.overrideWithValue(lyricsRepo),
    listeningHistoryRepositoryProvider.overrideWithValue(historyRepo),
    artworkResolverProvider.overrideWithValue(FakeArtworkResolver()),
    roomRepositoryProvider.overrideWithValue(roomRepo),
    connectControllerProvider.overrideWith((ref) => FakeConnectNotifier()),
    recommendationSectionsProvider.overrideWith((ref) async {
      if (recommendationsLoader != null) {
        return recommendationsLoader();
      }
      return recsValue;
    }),
    dailyMixSnapshotProvider.overrideWith(
      () => FakeDailyMixNotifier(
        initial: dailyMixValue,
        loader: dailyMixLoader,
      ),
    ),
    wrappedEligibilityProvider.overrideWithValue(
      WrappedEligibility.compute(
        accountStartDate: wrappedEligible
            ? DateTime.now().subtract(const Duration(days: 400))
            : DateTime.now().subtract(const Duration(days: 30)),
        forceEligible: wrappedEligible,
      ),
    ),
    ...extraOverrides,
  ];

  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: const MieeApp(),
    ),
  );

  final element = tester.element(find.byType(MieeApp));
  final container = ProviderScope.containerOf(element);

  final harness = MieeHarness(
    env: env,
    container: container,
    audioHandler: audioHandler,
    queueManager: queueManager,
    playerController: playerController,
    mediaRepository: mediaRepo,
    searchRepository: searchRepo,
    youtubeRepository: youtubeRepo,
    artistRepository: artistRepo,
    authRepository: authRepo,
    userProfileRepository: userProfileRepo,
    profileRepository: profileRepo,
    lyricsRepository: lyricsRepo,
    historyRepository: historyRepo,
    roomRepository: roomRepo,
  );

  // Allow initial frame & async repository scans to settle.
  await tester.pump();

  if (initialRoute != '/') {
    // Advance past SplashPage's 2500ms delay so no pending timer lingers.
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pump();
    await harness.go(tester, initialRoute);
  } else {
    await tester.pump(const Duration(milliseconds: 50));
  }

  return harness;
}
