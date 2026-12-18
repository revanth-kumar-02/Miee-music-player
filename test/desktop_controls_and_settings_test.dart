import 'dart:io';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';

import 'package:Miee/app/theme/midnight_velvet_tokens.dart';
import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/core/storage/adapters/playlist_hive_model.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/features/artwork/data/artwork_resolver_impl.dart';
import 'package:Miee/features/artwork/domain/artwork_query.dart';
import 'package:Miee/features/artwork/domain/resolved_artwork.dart';
import 'package:Miee/features/artwork/presentation/artwork_providers.dart';
import 'package:Miee/features/auth/domain/auth_user.dart';
import 'package:Miee/features/auth/presentation/auth_controller.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/desktop/presentation/views/desktop_artist_profile_view.dart';
import 'package:Miee/features/desktop/presentation/views/desktop_crates_view.dart';
import 'package:Miee/features/desktop/presentation/views/desktop_dashboard_view.dart';
import 'package:Miee/features/desktop/presentation/views/desktop_settings_view.dart';
import 'package:Miee/features/desktop/presentation/views/studio_now_spinning_view.dart';
import 'package:Miee/features/desktop/presentation/widgets/desktop_floating_player.dart';
import 'package:Miee/features/library/presentation/artist_detail_page.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/lyrics/domain/lyrics_model.dart';
import 'package:Miee/features/lyrics/providers/lyrics_providers.dart';
import 'package:Miee/features/media/domain/models.dart';
import 'package:Miee/features/media/providers/media_providers.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/providers/onboarding_providers.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/features/youtube/providers/youtube_providers.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/daily_mix.dart';
import 'package:Miee/features/recommendations/providers/daily_mix_providers.dart';
import 'package:Miee/features/recommendations/providers/recommendation_providers.dart';
import 'package:Miee/features/search/domain/search_state.dart';
import 'package:Miee/features/search/providers/search_providers.dart';
import 'package:Miee/features/settings/domain/settings_model.dart';
import 'package:Miee/features/settings/presentation/settings_controller.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/models/track.dart';

class _FakePlayerController extends StateNotifier<PlaybackState>
    implements PlayerController {
  _FakePlayerController([PlaybackState? initial])
      : super(initial ?? const PlaybackState(status: PlaybackStatus.idle));

  @override
  Future<void> stop() async {}

  @override
  Future<void> togglePlayPause() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingFavoritesNotifier extends StateNotifier<List<Track>>
    implements FavoritesNotifier {
  _RecordingFavoritesNotifier([List<Track>? initial])
      : super(initial ?? const []);

  final List<Track> added = [];
  final List<String> removed = [];

  @override
  Future<void> addFavorite(MusicItem item) async {
    final track = Track(
      id: item.id,
      title: item.title,
      artist: item.artist,
      duration: item.duration,
      imageUrl: item.imageUrl,
      filePath: item.filePath,
      sourceProvider: item.isYoutube ? 'youtube' : 'local',
    );
    added.add(track);
    state = [...state, track];
  }

  @override
  Future<void> removeFavorite(String trackId) async {
    removed.add(trackId);
    state = state.where((t) => !isSameTrackId(t.id, trackId)).toList();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlaylistsNotifier extends StateNotifier<List<PlaylistHiveModel>>
    implements PlaylistsNotifier {
  _FakePlaylistsNotifier() : super(const []);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSearchNotifier extends StateNotifier<SearchState>
    implements SearchNotifier {
  _FakeSearchNotifier() : super(const SearchState());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeArtworkResolver implements ArtworkResolver {
  @override
  Future<ResolvedArtwork> resolve(
    ArtworkQuery query, {
    bool forceRefresh = false,
  }) async =>
      ResolvedArtwork.neutralFallback();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDailyMixNotifier extends DailyMixNotifier {
  @override
  Future<DailyMixSnapshot> build() async => DailyMixSnapshot.empty('');
}

class _RecordingSettingsController extends StateNotifier<SettingsModel>
    implements SettingsController {
  _RecordingSettingsController()
      : super(const SettingsModel(gaplessPlayback: false));

  int gaplessUpdates = 0;

  @override
  Future<void> updateGaplessPlayback(bool value) async {
    gaplessUpdates++;
    state = state.copyWith(gaplessPlayback: value);
  }

  @override
  Future<void> updateLastScanTime(String? timestamp) async {
    state = state.copyWith(lastScanTime: timestamp);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingMediaLibraryService extends StateNotifier<MediaLibraryState>
    implements MediaLibraryService {
  _RecordingMediaLibraryService()
      : super(const MediaLibraryState(
          isLoading: false,
          hasPermission: true,
          songs: [
            MediaSong(
              id: 's1',
              title: 'Velvet Pulse',
              artist: 'Miee Studio',
              album: 'Midnight Sessions',
              duration: '03:30',
              durationMs: 210000,
              filePath: 'C:/Music/velvet_pulse.flac',
              artworkPath: '',
            ),
          ],
          albums: [],
          artists: [],
          genres: [],
          playlists: [],
          folders: [],
        ));

  int scanCount = 0;

  @override
  Future<void> scanDevice({bool forceRefresh = false}) async {
    scanCount++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RecordingAuthController extends StateNotifier<AuthState>
    implements AuthController {
  _RecordingAuthController() : super(const AuthState());

  int signOutCalls = 0;

  @override
  Future<void> signOut() async {
    signOutCalls++;
    state = const AuthState();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeYouTubeRepository implements YouTubeRepository {
  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false, dynamic cancelToken,
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async =>
      const [];

  @override
  Future<List<YouTubeVideo>> getArtistTracks(
    String artistName, {
    int page = 1,
    int limit = 15,
    List<String> preferredLanguages = const [],
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async =>
      const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeArtistRepository implements ArtistRepository {
  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async => const [];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('miee_controls_settings_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
    await Hive.openBox<String>(HiveBoxes.searchHistory);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Step 3 — Dead Controls & Desktop Settings Regression Tests', () {
    testWidgets('1. StudioNowSpinningView STUDIO CATALOG pill invokes onOpenCatalog',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      var opened = false;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerControllerProvider.overrideWith(
              (ref) => _FakePlayerController(),
            ),
            lyricsProvider.overrideWith(
              (ref, track) async => LyricsData.empty,
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: StudioNowSpinningView(
                onOpenCatalog: () => opened = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('STUDIO CATALOG'));
      await tester.pumpAndSettle();
      expect(opened, isTrue);
    });

    testWidgets(
        '2. DesktopShell Disconnect Session opens confirmation dialog and triggers signOut on confirm',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      final authCtrl = _RecordingAuthController();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerControllerProvider.overrideWith(
              (ref) => _FakePlayerController(),
            ),
            favoritesProvider.overrideWith((ref) => _RecordingFavoritesNotifier()),
            userPlaylistsProvider.overrideWith((ref) => _FakePlaylistsNotifier()),
            searchNotifierProvider.overrideWith((ref) => _FakeSearchNotifier()),
            artworkResolverProvider.overrideWithValue(_FakeArtworkResolver()),
            dailyMixSnapshotProvider.overrideWith(() => _FakeDailyMixNotifier()),
            recommendationSectionsProvider
                .overrideWith((ref) async => const RecommendationSections()),
            recentlyPlayedProvider.overrideWith((ref) => Stream.value(const [])),
            currentUserProfileProvider.overrideWithValue(null),
            currentAuthUserProvider.overrideWithValue(null),
            songsProvider.overrideWithValue(const []),
            playlistsProvider.overrideWithValue(const []),
            albumsProvider.overrideWithValue(const []),
            artistsProvider.overrideWithValue(const []),
            foldersProvider.overrideWithValue(const []),
            mediaLibraryServiceProvider
                .overrideWith((ref) => _RecordingMediaLibraryService()),
            authControllerProvider.overrideWith((ref) => authCtrl),
            guestModeProvider.overrideWith((ref) => false),
          ],
          child: const MaterialApp(
            home: DesktopShell(currentPath: '/home'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.logout_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Disconnect Session'), findsOneWidget);

      await tester.tap(find.text('Disconnect'));
      await tester.pumpAndSettle();

      expect(authCtrl.signOutCalls, equals(1));
    });

    testWidgets(
        '3. DesktopSettingsView uses Midnight Velvet dark surface and wires settings, scan, and catalog',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      final settingsCtrl = _RecordingSettingsController();
      final mediaSvc = _RecordingMediaLibraryService();
      var catalogOpened = false;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsControllerProvider.overrideWith((ref) => settingsCtrl),
            mediaLibraryServiceProvider.overrideWith((ref) => mediaSvc),
            currentAuthUserProvider.overrideWithValue(
              const AuthUser(uid: 'u1', email: 'studio@miee.app'),
            ),
            currentUserProfileProvider.overrideWithValue(null),
            guestModeProvider.overrideWith((ref) => false),
            playerControllerProvider.overrideWith(
              (ref) => _FakePlayerController(),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: DesktopSettingsView(
                onOpenCatalog: () => catalogOpened = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('STUDIO SETTINGS'), findsOneWidget);
      expect(find.text('studio@miee.app'), findsOneWidget);
      expect(find.text('Gapless Playback'), findsOneWidget);

      // Verify Midnight Velvet dark canvas color on root container
      final container = tester.widget<Container>(find.byType(Container).first);
      expect(container.color, equals(MidnightVelvetTokens.canvasBase));

      // Toggle Gapless Playback switch
      final gaplessSwitch = find.descendant(
        of: find.ancestor(
          of: find.text('Gapless Playback'),
          matching: find.byType(Row),
        ),
        matching: find.byType(Switch),
      );
      await tester.tap(gaplessSwitch.first);
      await tester.pumpAndSettle();
      expect(settingsCtrl.gaplessUpdates, equals(1));
      expect(settingsCtrl.state.gaplessPlayback, isTrue);

      // Trigger local library rescan (no Android permission dialog)
      await tester.tap(find.text('Rescan Now'));
      await tester.pumpAndSettle();
      expect(mediaSvc.scanCount, equals(1));

      // Trigger Open Studio Catalog
      final openCatalogBtn = find.descendant(
        of: find.ancestor(
          of: find.text('Open Studio Catalog'),
          matching: find.byType(Row),
        ),
        matching: find.text('Open'),
      );
      await tester.ensureVisible(openCatalogBtn.first);
      await tester.tap(openCatalogBtn.first);
      await tester.pumpAndSettle();
      expect(catalogOpened, isTrue);
    });

    testWidgets(
        '4. DesktopDashboardView Save Track toggles favorites and filter chips update visible sections',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1400, 900));
      final favNotifier = _RecordingFavoritesNotifier();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerControllerProvider.overrideWith(
              (ref) => _FakePlayerController(),
            ),
            favoritesProvider.overrideWith((ref) => favNotifier),
            userPlaylistsProvider.overrideWith((ref) => _FakePlaylistsNotifier()),
            artworkResolverProvider.overrideWithValue(_FakeArtworkResolver()),
            dailyMixSnapshotProvider.overrideWith(() => _FakeDailyMixNotifier()),
            recommendationSectionsProvider
                .overrideWith((ref) async => const RecommendationSections()),
            recentlyPlayedProvider.overrideWith((ref) => Stream.value(const [])),
            currentUserProfileProvider.overrideWithValue(null),
            currentAuthUserProvider.overrideWithValue(null),
            songsProvider.overrideWithValue(const []),
            playlistsProvider.overrideWithValue(const []),
            albumsProvider.overrideWithValue(const []),
            artistsProvider.overrideWithValue(const []),
            foldersProvider.overrideWithValue(const []),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: DesktopDashboardView(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Save Track'), findsOneWidget);
      await tester.tap(find.text('Save Track'));
      await tester.pumpAndSettle();
      expect(favNotifier.added.length, equals(1));
      expect(find.text('Saved'), findsOneWidget);

      await tester.tap(find.text('Saved'));
      await tester.pumpAndSettle();
      expect(favNotifier.removed.length, equals(1));

      // Verify filter chips toggle sections
      expect(find.text('Continue Listening'), findsOneWidget);
      expect(find.text('Daily Mixes'), findsOneWidget);

      await tester.tap(find.text('Playlists'));
      await tester.pumpAndSettle();
      expect(find.text('Daily Mixes'), findsOneWidget);
      expect(find.text('Popular Artists'), findsNothing);
    });

    testWidgets(
        '5. DesktopCratesView CURATED CRATES tiles invoke catalog & search callbacks',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      var catalogOpened = false;
      String? lastSearchQuery;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dailyMixSnapshotProvider.overrideWith(() => _FakeDailyMixNotifier()),
            playlistsProvider.overrideWithValue(const []),
          ],
          child: MaterialApp(
            home: DesktopCratesView(
              onOpenCatalog: () => catalogOpened = true,
              onSearchQuery: (q) => lastSearchQuery = q,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Studio Pure Direct'));
      await tester.tap(find.text('Studio Pure Direct'));
      await tester.pumpAndSettle();
      expect(catalogOpened, isTrue);

      await tester.ensureVisible(find.text('Late Night Velvet'));
      await tester.tap(find.text('Late Night Velvet'));
      await tester.pumpAndSettle();
      expect(lastSearchQuery, equals('late night chill ambient'));
    });

    testWidgets(
        '6. DesktopFloatingPlayer and StudioNowSpinningView show honest idle/loading state without fake duration or DSP slop',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));

      // Idle FloatingPlayer must show honest placeholder & --:-- instead of Mieeemile/4:38
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            artworkResolverProvider.overrideWithValue(_FakeArtworkResolver()),
            playerControllerProvider.overrideWith(
              (ref) => _FakePlayerController(
                const PlaybackState(status: PlaybackStatus.idle),
              ),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: Center(child: DesktopFloatingPlayer())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('No Track Loaded'), findsOneWidget);
      expect(find.text('Mieeemile'), findsNothing);
      expect(find.text('4:38'), findsNothing);
      expect(find.text('--:--'), findsNWidgets(2));

      // Loading FloatingPlayer with stale duration must reset progress/duration and show spinner
      const loadingTrack = Track(
        id: 'track_loading',
        title: 'Loading Track',
        artist: 'Studio Artist',
        duration: '04:00',
        imageUrl: '',
      );
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            artworkResolverProvider.overrideWithValue(_FakeArtworkResolver()),
            playerControllerProvider.overrideWith(
              (ref) => _FakePlayerController(
                const PlaybackState(
                  status: PlaybackStatus.loading,
                  currentTrack: loadingTrack,
                  position: Duration(minutes: 2),
                  duration: Duration(minutes: 5),
                ),
              ),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: Center(child: DesktopFloatingPlayer())),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('5:00'), findsNothing);
      expect(find.text('--:--'), findsOneWidget);

      // StudioNowSpinningView in loading state shows spinner and honest engine telemetry
      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            artworkResolverProvider.overrideWithValue(_FakeArtworkResolver()),
            playerControllerProvider.overrideWith(
              (ref) => _FakePlayerController(
                const PlaybackState(
                  status: PlaybackStatus.loading,
                  currentTrack: loadingTrack,
                  position: Duration(seconds: 90),
                  duration: Duration(seconds: 240),
                ),
              ),
            ),
            lyricsProvider.overrideWith((ref, t) async => LyricsData.empty),
          ],
          child: const MaterialApp(home: StudioNowSpinningView()),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('4:00'), findsNothing);

      await tester.tap(find.text('STUDIO TUNER'));
      await tester.pump();

      expect(find.text('AUDIO ENGINE STATUS'), findsOneWidget);
      expect(find.text('32-bit Float Internal Processing Bus'), findsNothing);
      expect(find.text('Local File Decoder'), findsOneWidget);
    });

    testWidgets(
        '7. Tapping an artist in DesktopShell Popular Artists opens DesktopArtistProfileView and Back returns',
        (tester) async {
      tester.view.physicalSize = const Size(1400, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerControllerProvider.overrideWith(
              (ref) => _FakePlayerController(),
            ),
            favoritesProvider.overrideWith((ref) => _RecordingFavoritesNotifier()),
            userPlaylistsProvider.overrideWith((ref) => _FakePlaylistsNotifier()),
            searchNotifierProvider.overrideWith((ref) => _FakeSearchNotifier()),
            artworkResolverProvider.overrideWithValue(_FakeArtworkResolver()),
            dailyMixSnapshotProvider.overrideWith(() => _FakeDailyMixNotifier()),
            recommendationSectionsProvider
                .overrideWith((ref) async => const RecommendationSections()),
            recentlyPlayedProvider.overrideWith((ref) => Stream.value(const [])),
            currentUserProfileProvider.overrideWithValue(null),
            currentAuthUserProvider.overrideWithValue(null),
            songsProvider.overrideWithValue(const []),
            playlistsProvider.overrideWithValue(const []),
            albumsProvider.overrideWithValue(const []),
            artistsProvider.overrideWithValue(const []),
            foldersProvider.overrideWithValue(const []),
            mediaLibraryServiceProvider
                .overrideWith((ref) => _RecordingMediaLibraryService()),
            authControllerProvider.overrideWith((ref) => _RecordingAuthController()),
            guestModeProvider.overrideWith((ref) => false),
            youtubeRepositoryProvider.overrideWithValue(_FakeYouTubeRepository()),
            artistRepositoryProvider.overrideWithValue(_FakeArtistRepository()),
          ],
          child: const MaterialApp(
            home: DesktopShell(currentPath: '/home'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.drag(
        find.byType(DesktopDashboardView),
        const Offset(0, -450),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('A. R. Rahman'));
      await tester.pumpAndSettle();

      expect(find.byType(ArtistDetailPage), findsOneWidget);
      expect(find.byType(DesktopArtistProfileView), findsOneWidget);
      expect(find.text('POPULAR TRACKS'), findsOneWidget);

      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(DesktopArtistProfileView), findsNothing);
      expect(find.byType(DesktopDashboardView), findsOneWidget);
    });
  });
}
