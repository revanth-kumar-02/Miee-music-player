import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:hive/hive.dart';

import 'package:Miee/app/theme/midnight_velvet_tokens.dart';
import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/storage/adapters/playlist_hive_model.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/features/artwork/data/artwork_resolver_impl.dart';
import 'package:Miee/features/artwork/domain/artwork_query.dart';
import 'package:Miee/features/artwork/domain/resolved_artwork.dart';
import 'package:Miee/features/artwork/presentation/artwork_providers.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/desktop/presentation/views/desktop_search_view.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/media/domain/models.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/daily_mix.dart';
import 'package:Miee/features/recommendations/providers/daily_mix_providers.dart';
import 'package:Miee/features/recommendations/providers/recommendation_providers.dart';
import 'package:Miee/features/search/domain/search_state.dart';
import 'package:Miee/features/search/providers/search_providers.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/models/track.dart';

class _FakeSearchNotifier extends StateNotifier<SearchState>
    implements SearchNotifier {
  final List<String> searchedQueries = [];
  final List<String> updatedQueries = [];
  final List<String> removedHistory = [];
  bool clearedHistory = false;

  _FakeSearchNotifier([SearchState? initial])
      : super(initial ?? const SearchState());

  @override
  void updateQuery(String query) {
    updatedQueries.add(query);
    state = state.copyWith(query: query);
  }

  @override
  void searchNow(String query) {
    searchedQueries.add(query);
    state = state.copyWith(query: query);
  }

  @override
  void setFilter(String filter) {
    state = state.copyWith(activeFilter: filter);
  }

  @override
  Future<void> removeHistory(String query) async {
    removedHistory.add(query);
    state = state.copyWith(
      recentSearches: state.recentSearches.where((q) => q != query).toList(),
    );
  }

  @override
  Future<void> clearHistory() async {
    clearedHistory = true;
    state = state.copyWith(recentSearches: const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlayerController extends StateNotifier<PlaybackState>
    implements PlayerController {
  MusicItem? selectedTrack;
  List<MusicItem>? selectedQueue;
  MusicItem? queuedTrack;

  _FakePlayerController()
      : super(const PlaybackState(status: PlaybackStatus.idle));

  @override
  Future<void> selectTrack(
    MusicItem track,
    List<MusicItem> queue, {
    String? playingFrom,
  }) async {
    selectedTrack = track;
    selectedQueue = queue;
  }

  @override
  Future<void> addTrackToQueue(MusicItem track) async {
    queuedTrack = track;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFavoritesNotifier extends StateNotifier<List<Track>>
    implements FavoritesNotifier {
  _FakeFavoritesNotifier() : super(const []);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlaylistsNotifier extends StateNotifier<List<PlaylistHiveModel>>
    implements PlaylistsNotifier {
  _FakePlaylistsNotifier() : super(const []);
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('miee_desktop_search_test_');
    Hive.init(tempDir.path);
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  List<Override> buildTestOverrides({
    required _FakeSearchNotifier searchNotifier,
    required _FakePlayerController playerController,
  }) {
    return [
      currentUserProfileProvider.overrideWithValue(null),
      artworkResolverProvider.overrideWithValue(_FakeArtworkResolver()),
      dailyMixSnapshotProvider.overrideWith(() => _FakeDailyMixNotifier()),
      recommendationSectionsProvider.overrideWith(
        (ref) async => const RecommendationSections(),
      ),
      favoritesProvider.overrideWith((_) => _FakeFavoritesNotifier()),
      userPlaylistsProvider.overrideWith((_) => _FakePlaylistsNotifier()),
      searchNotifierProvider.overrideWith((_) => searchNotifier),
      playerControllerProvider.overrideWith((_) => playerController),
    ];
  }

  group('Desktop Search View Tests', () {
    testWidgets(
      '1. Sidebar Search & Ctrl+K open DesktopSearchView with focusable dark input bar',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(1280, 720));
        final searchNotifier = _FakeSearchNotifier(
          const SearchState(recentSearches: ['Kannukulla', 'Munbe Vaa']),
        );
        final playerController = _FakePlayerController();

        await tester.pumpWidget(
          ProviderScope(
            overrides: buildTestOverrides(
              searchNotifier: searchNotifier,
              playerController: playerController,
            ),
            child: const MaterialApp(
              home: Scaffold(body: DesktopShell()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Trigger Ctrl+K shortcut to navigate to Search Studio
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();

        expect(find.byType(DesktopSearchView), findsOneWidget);
        expect(find.byType(TextField), findsOneWidget);

        // Midnight Velvet dark canvas color should wrap search stage
        final container = tester.widget<Container>(
          find.descendant(
            of: find.byType(DesktopSearchView),
            matching: find.byWidgetPredicate(
              (w) => w is Container && w.color == MidnightVelvetTokens.desktopCanvas,
            ),
          ).first,
        );
        expect(container.color, MidnightVelvetTokens.desktopCanvas);

        // Recent search chip tap should trigger immediate search
        await tester.tap(find.text('Kannukulla'));
        await tester.pumpAndSettle();
        expect(searchNotifier.searchedQueries, contains('Kannukulla'));
      },
    );

    testWidgets(
      '2. Submitting search, switching filter chips, and tapping result song works without overflow',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(960, 720));
        const localSong = MediaSong(
          id: 'desktop_song_1',
          title: 'Munbe Vaa',
          artist: 'A. R. Rahman',
          album: 'Sillunu Oru Kaadhal',
          duration: '5:56',
          durationMs: 356000,
          filePath: 'C:/Music/MunbeVaa.flac',
          artworkPath: '',
        );

        final searchNotifier = _FakeSearchNotifier(
          const SearchState(
            query: 'Munbe Vaa',
            localSongs: [localSong],
          ),
        );
        final playerController = _FakePlayerController();

        await tester.pumpWidget(
          ProviderScope(
            overrides: buildTestOverrides(
              searchNotifier: searchNotifier,
              playerController: playerController,
            ),
            child: const MaterialApp(
              home: Scaffold(body: DesktopSearchView()),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Munbe Vaa'), findsWidgets);
        expect(find.text('LOCAL'), findsOneWidget);

        await tester.tap(find.text('Songs').first);
        await tester.pumpAndSettle();
        expect(searchNotifier.state.activeFilter, 'Songs');

        await tester.tap(find.text('Munbe Vaa').last);
        await tester.pumpAndSettle();
        expect(playerController.selectedTrack?.title, 'Munbe Vaa');
      },
    );

    testWidgets(
      '3. Space key in DesktopShell does not intercept typing spaces in Search TextField',
      (tester) async {
        tester.view.physicalSize = const Size(1400, 900);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final searchNotifier = _FakeSearchNotifier();
        final playerController = _FakePlayerController();

        await tester.pumpWidget(
          ProviderScope(
            overrides: buildTestOverrides(
              searchNotifier: searchNotifier,
              playerController: playerController,
            ),
            child: const MaterialApp(
              home: DesktopShell(currentPath: '/home'),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Open Search Studio
        await tester.tap(find.byTooltip('Search Studio'));
        await tester.pumpAndSettle();

        // Tap search input and type query with space
        await tester.tap(find.byType(TextField));
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'scenekku scene');
        await tester.pump();
        final result = await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pump();

        expect(result, isFalse);
        expect(
          tester.widget<TextField>(find.byType(TextField)).controller?.text,
          'scenekku scene',
        );
      },
    );
  });
}
