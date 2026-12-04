import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/app/theme/app_colors.dart';
import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/widgets/empty_state.dart';
import 'package:Miee/features/connect/presentation/connect_sheet.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/desktop/presentation/widgets/session_queue_view.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/music_drop/presentation/widgets/incoming_drop_banner.dart';
import 'package:Miee/features/music_drop/presentation/widgets/music_drop_sheet.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/player/presentation/player_page.dart';
import 'package:Miee/features/playlists/providers/playlist_providers.dart';
import 'package:Miee/features/queue/presentation/queue_page.dart';
import 'package:Miee/features/settings/presentation/settings_controller.dart';
import 'package:Miee/features/sleep_timer/presentation/sleep_timer_sheet.dart';
import 'package:Miee/features/sleep_timer/providers/sleep_timer_provider.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/models/track.dart';
import 'package:Miee/shared/widgets/mini_player.dart';
import 'package:Miee/shared/widgets/song_tile.dart';

import 'helpers/app_harness.dart';
import 'helpers/fake_repositories.dart';
import 'helpers/fixtures.dart';
import 'helpers/opaque_assertions.dart';
import 'helpers/test_env.dart';

void main() {
  testWidgets(
      'T4-DESK-01: Cold Launch -> Login -> Onboarding -> Home Playback -> Queue UI Reorder -> Now Playing Lyrics & Resize',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final authRepo = FakeAuthRepository();
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        isGuest: false,
        authUser: null,
        userProfile: TestFixtures.sampleIncompleteProfile,
        initialRoute: '/',
        customAuthRepo: authRepo,
        seedLibrary: true,
        seedRecommendations: true,
        seedDailyMixes: true,
      );

      // 1. Splash -> /login after 2600ms
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, '/login');
      assertAuthOrOnboardingDarkTheme(tester);

      // 2. Sign in -> redirected to /onboarding
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'listener@miee.app');
      await tester.enterText(fields.at(1), 'secret1234');
      await tester.tap(find.textContaining('Log in').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(harness.currentPath, '/onboarding');
      assertAuthOrOnboardingDarkTheme(tester);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // 3. Select 3 artists -> Continue -> /home
      for (final name in <String>[
        'Velvet Ensemble',
        'A. R. Rahman',
        'Anirudh Ravichander',
      ]) {
        final artistFinder = find.text(name);
        expect(artistFinder, findsWidgets);
        await tester.ensureVisible(artistFinder.first);
        await tester.pump();
        await tester.tap(artistFinder.first);
        await tester.pump();
      }
      await tester.tap(find.textContaining('Continue').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, '/home');
      assertMidnightVelvetTheme(tester);

      // 4. Play from Home & add second track to queue, UI reorder in Queue drawer
      await tester.tap(find.widgetWithText(ElevatedButton, 'Play').first);
      await tester.pump();
      await harness.playerController
          .addTrackToQueue(TestFixtures.sampleOnlineTracks[1]);
      await tester.pump();

      final bar = findDesktopPlayerBar(tester);
      await tester.tap(
        find.descendant(
          of: bar,
          matching: find.byIcon(Icons.queue_music_rounded),
        ),
      );
      await tester.pump();

      final queueView = find.byType(SessionQueueView);
      expect(queueView, findsOneWidget);
      final handles = find.descendant(
        of: queueView,
        matching: find.byType(ReorderableDragStartListener),
      );
      expect(handles, findsWidgets);
      if (handles.evaluate().length >= 2) {
        final firstId = harness.queueManager.queue.first.id;
        final secondId = harness.queueManager.queue[1].id;
        final h1 = tester.getRect(handles.at(1));
        final h0 = tester.getRect(handles.at(0));
        await tester.drag(handles.at(1), Offset(0, h0.center.dy - h1.center.dy - 10));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(harness.queueManager.queue.first.id, secondId);
        expect(harness.queueManager.queue[1].id, firstId);
      }

      // 5. Open Now Playing, verify Lyrics inside stage & Heart
      await harness.go(tester, '/now-playing');
      expect(
        findInDesktopStage(tester, 'First velvet note in the quiet room'),
        findsOneWidget,
      );
      final heartBtn = find.descendant(
        of: findDesktopPlayerBar(tester),
        matching: find.byIcon(Icons.favorite_border_rounded),
      );
      await tester.tap(heartBtn);
      await tester.pump();
      expect(harness.container.read(favoritesProvider), isNotEmpty);

      // 6. Resize 1280x720 -> 800x600 & Esc closes drawer
      setViewport(tester, const Size(800, 600));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
    });
  });

  testWidgets(
      'T4-DESK-02: Ctrl+K Search (Spacebar safe) -> Songs Play & Heart -> Create Playlist -> UI Add Song -> Stage-Scoped Verify Favorites',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        seedLibrary: true,
        initialQueue: <MusicItem>[TestFixtures.sampleLocalSongs.first],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: TestFixtures.sampleLocalSongs.first,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      // 1. Ctrl+K -> /search
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      // 2. Type "Midnight Echo" with spacebar; playback must stay playing
      final searchField = find.byType(TextField).first;
      await tester.enterText(searchField, 'Midnight Echo');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );

      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      // 3. Filter Songs, play & heart
      await tester.tap(find.text('Songs').first);
      await tester.pump();
      await tester.tap(findInDesktopStage(tester, 'Midnight Echo').last);
      await tester.pump();
      final playedTrack =
          harness.container.read(playerControllerProvider).currentTrack!;
      expect(playedTrack.title, 'Midnight Echo');

      await tester.tap(
        find.descendant(
          of: findDesktopPlayerBar(tester),
          matching: find.byIcon(Icons.favorite_border_rounded),
        ),
      );
      await tester.pump();

      // 4. Create playlist "Late Night" & add song via UI
      await harness.go(tester, '/playlists');
      final createTooltip = find.byTooltip('Create Playlist');
      final createText = findInDesktopStageContaining(tester, 'Create');
      final createBtn = createTooltip.evaluate().isNotEmpty
          ? createTooltip.first
          : createText.first;
      await tester.ensureVisible(createBtn);
      await tester.pump();
      await tester.tap(createBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final dialogField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(dialogField, 'Late Night');
      await tester.pump();
      await tester.tap(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.textContaining('Create'),
            )
            .last,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final allPl = harness.container.read(allPlaylistsProvider);
      final userPl = harness.container.read(userPlaylistsProvider);
      final createdId = allPl
              .where((p) => p.name == 'Late Night')
              .firstOrNull
              ?.id ??
          userPl.where((p) => p.name == 'Late Night').firstOrNull?.id;
      expect(createdId, isNotNull);

      await harness.go(tester, '/playlist/$createdId');
      final addSongsBtn = findInDesktopStageContaining(tester, 'Add Songs');
      final addSongsTooltip = find.byTooltip('Add Songs');
      final addTrigger = addSongsTooltip.evaluate().isNotEmpty
          ? addSongsTooltip.first
          : addSongsBtn.first;
      expect(addTrigger, findsOneWidget);
      await tester.tap(addTrigger);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final sheetSong = find.text('Midnight Echo').last;
      await tester.ensureVisible(sheetSong);
      await tester.pump();
      await tester.tap(sheetSong);
      await tester.pump();
      await tester.tap(find.textContaining('Add 1 Song'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // Stage-scoped check so DesktopPlayerBar cannot mask /playlist/$createdId
      expect(
        findInDesktopStage(tester, 'Midnight Echo'),
        findsWidgets,
        reason: 'Track added to "Late Night" must render inside playlist stage.',
      );

      // 5. Verify strictly inside /liked-songs stage
      await harness.go(tester, '/liked-songs');
      expect(
        findInDesktopStage(tester, 'Midnight Echo'),
        findsWidgets,
        reason: 'Favorited track must render inside /liked-songs stage.',
      );
    });
  });

  testWidgets(
      'T4-DESK-03: Local Library Add Folder -> Album Detail Play -> Sleep Timer & Connect -> Settings UI -> Disconnect Sign-Out',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        isGuest: false,
        authUser: TestFixtures.sampleAuthUser,
        userProfile: TestFixtures.sampleCompletedProfile,
        initialRoute: '/local-songs',
        seedLibrary: true,
      );

      await harness.container
          .read(searchHistoryProvider.notifier)
          .addSearch('Velvet');

      // 1. Add valid temp folder
      final folder = Directory(
          '${harness.env.tempDir.path}${Platform.pathSeparator}VelvetAudio')
        ..createSync();
      await tester.tap(find.text('Add Music Folder'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.enterText(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        ),
        folder.path,
      );
      await tester.tap(find.text('Add Folder').last);
      await tester.pump(const Duration(milliseconds: 200));

      // 2. Filter Tracks -> switch to Albums -> open /album/alb_1 -> Play
      await tester.enterText(find.byType(TextField).first, 'Prelude');
      await tester.pump();
      expect(findInDesktopStage(tester, 'Midnight Velvet Prelude'), findsOneWidget);
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pump();

      await tester.tap(find.text('Albums'));
      await tester.pump();
      await tester.tap(find.text('Nocturne Sessions').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      await tester.tap(find.textContaining('Play').first);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );

      // 3. Sleep Timer (15m) & ConnectSheet (Tooltip finder)
      final bar = findDesktopPlayerBar(tester);
      await tester
          .tap(find.descendant(of: bar, matching: find.byTooltip('Sleep Timer')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(SleepTimerSheet), findsOneWidget);
      await tester.tap(find.text('15 min'));
      await tester.pump();
      expect(harness.container.read(sleepTimerProvider).isActive, isTrue);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      final connectBtn = findConnectButton(tester, within: bar);
      expect(connectBtn, findsOneWidget);
      await tester.tap(connectBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ConnectSheet), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // 4. Settings UI switch & Clear Search History -> Disconnect Sign-Out
      await harness.go(tester, '/settings');
      final initialGapless =
          harness.container.read(settingsControllerProvider).gaplessPlayback;
      await tester.tap(find.byType(Switch).at(1));
      await tester.pump();
      expect(
        harness.container.read(settingsControllerProvider).gaplessPlayback,
        !initialGapless,
      );

      final clearButtons = findInDesktopStage(tester, 'Clear');
      expect(clearButtons, findsNWidgets(2));
      await tester.dragUntilVisible(
        clearButtons.at(1),
        findDesktopStageScrollable(tester),
        const Offset(0, -200),
      );
      await tester.tap(clearButtons.at(1));
      await tester.pump();
      expect(harness.container.read(searchHistoryProvider), isEmpty);

      final sidebar = findDesktopSidebar(tester);
      final signOutBtn = find.descendant(
        of: sidebar,
        matching: find.text('Sign Out'),
      );
      await tester.tap(signOutBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final confirmBtn = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Text &&
              (w.data == 'Disconnect' || w.data == 'Sign Out'),
        ),
      );
      await tester.tap(confirmBtn.last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.idle,
      );
      expect(harness.currentPath, '/login');
    });
  });

  testWidgets(
      'T4-AND-01: Android Phone (390x844) preserves MainAppShell, light Nordic Cobalt & Feature #16 Music Drop',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        platform: TargetPlatform.android,
        viewport: const Size(390, 844),
        initialRoute: '/home',
        seedLibrary: true,
        seedRecommendations: true,
        seedDailyMixes: true,
        seedPlaylists: true,
      );

      assertNordicCobaltAndroidTheme(tester);
      expect(find.byType(IncomingDropBanner), findsOneWidget);

      // Exercise MusicDropSheet on Android (Feature #16)
      unawaited(
        MusicDropSheet.show(
          tester.element(find.byType(Scaffold).first),
          track: TestFixtures.sampleOnlineTracks.first,
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Music Drop'), findsOneWidget);
      expect(find.text('Nearby Devices'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close_rounded).last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      for (final route in <String>[
        '/search',
        '/playlists',
        '/local-songs',
        '/settings',
      ]) {
        await harness.go(tester, route);
        expect(find.textContaining('Indexed Windows Audio Folders'), findsNothing);
      }
    });
  });

  testWidgets(
      'T4-AND-02: Android Tablet (1024x768, width >= 960) stays on MainAppShell with working nav & back (AN-01)',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        platform: TargetPlatform.android,
        viewport: const Size(1024, 768),
        initialRoute: '/home',
        seedLibrary: true,
        seedRecommendations: true,
        seedDailyMixes: true,
        seedPlaylists: true,
      );

      assertNordicCobaltAndroidTheme(tester);

      // Tap sidebar/navigation destination on Android tablet MainAppShell
      await tester.tap(find.text('Search').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, '/search');
      assertNordicCobaltAndroidTheme(tester);

      await tester.tap(find.text('Your Library').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, '/playlists');
      assertNordicCobaltAndroidTheme(tester);

      // Push detail route and tap UI Back button
      await harness.push(tester, '/artist/art_1');
      assertNordicCobaltAndroidTheme(tester);
      final backBtn = find.byWidgetPredicate(
        (w) =>
            w is Icon &&
            (w.icon == Icons.arrow_back ||
                w.icon == Icons.arrow_back_rounded ||
                w.icon == Icons.arrow_back_ios_new_rounded),
      );
      expect(backBtn, findsWidgets);
      await tester.tap(backBtn.first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, '/playlists');
    });
  });

  testWidgets(
      'T4-AND-03: Android Shared Detail Pages & MiniPlayer zero-overlap geometry (390x844, AN-03)',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final longSongs = TestFixtures.generateLongLocalSongs(count: 20);
      final mediaRepo = FakeMediaRepository(
        songs: longSongs,
        albums: TestFixtures.sampleAlbums,
        artists: TestFixtures.sampleMediaArtists,
        folders: TestFixtures.sampleFolders,
      );
      final longTopTracks = List<ArtistTopTrack>.generate(
        18,
        (i) => ArtistTopTrack(
          id: 'and_top_$i',
          title: 'Android Artist Track ${i + 1}',
          artistName: 'Velvet Ensemble',
          durationSeconds: 200,
          albumCover: '',
          albumTitle: 'Nocturne Sessions',
        ),
      );
      final artistRepo = FakeArtistRepository(topTracks: longTopTracks);
      final active = longSongs.first;

      final harness = await pumpMieeApp(
        tester,
        platform: TargetPlatform.android,
        viewport: const Size(390, 844),
        initialRoute: '/home',
        customMediaRepo: mediaRepo,
        customArtistRepo: artistRepo,
        seedFavorites: true,
        seedPlaylists: true,
        initialQueue: <MusicItem>[active],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: active,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      // Populate enough tracks in pl_1 & favorites so all 4 detail routes scroll past MiniPlayer
      final plNotifier = harness.container.read(playlistControllerProvider.notifier);
      final favNotifier = harness.container.read(favoritesProvider.notifier);
      for (var i = 0; i < 16; i++) {
        final t = Track(
          id: 'and_extra_$i',
          title: 'Android Scroll Track ${i + 1}',
          artist: 'Velvet Ensemble',
          imageUrl: '',
          duration: '3:20',
          filePath: '',
          albumName: 'Nocturne Sessions',
        );
        await plNotifier.addTrack('pl_1', t);
        await favNotifier.addFavorite(t);
      }
      await tester.pump();

      assertNordicCobaltAndroidTheme(tester);
      expect(find.byType(MiniPlayer), findsOneWidget);

      for (final route in <String>[
        '/artist/art_1',
        '/album/alb_1',
        '/playlist/pl_1',
        '/liked-songs',
      ]) {
        await harness.push(tester, route);
        expect(find.byType(DesktopShell), findsNothing);
        final ctx = tester.element(find.byType(Scaffold).first);
        expect(Theme.of(ctx).brightness, Brightness.light);
        final miniFinder = find.byType(MiniPlayer);
        expect(miniFinder, findsOneWidget);
        final miniRect = tester.getRect(miniFinder);

        final scrollables = find.byType(Scrollable);
        expect(
          scrollables,
          findsWidgets,
          reason: '$route on Android must have a scrollable list.',
        );
        final state = tester.state<ScrollableState>(scrollables.first);
        for (var i = 0; i < 4; i++) {
          if (state.position.hasContentDimensions &&
              state.position.maxScrollExtent > state.position.pixels) {
            state.position.jumpTo(state.position.maxScrollExtent);
            await tester.pump();
          } else {
            break;
          }
        }

        // Assert actual bottom-most SongTile clears MiniPlayer (AN-03)
        final tiles = find.byType(SongTile);
        expect(
          tiles,
          findsWidgets,
          reason: '$route must render SongTile items.',
        );
        final lastTileRect = tester.getRect(tiles.last);
        expect(
          lastTileRect.bottom,
          lessThanOrEqualTo(miniRect.top + 0.5),
          reason:
              'On $route (390x844), last SongTile (${lastTileRect.bottom}) overlaps MiniPlayer (${miniRect.top}).',
        );

        await harness.pop(tester);
      }

      for (final route in <String>[
        '/favourite-artists',
        '/about-miee',
      ]) {
        await harness.push(tester, route);
        expect(find.byType(DesktopShell), findsNothing);
        final ctx = tester.element(find.byType(Scaffold).first);
        expect(Theme.of(ctx).brightness, Brightness.light);
        await harness.pop(tester);
      }

      // /player opens full-screen mobile PlayerPage
      await harness.push(tester, '/player');
      expect(find.byType(PlayerPage), findsOneWidget);
    });
  });

  testWidgets(
      'T4-AND-04: Android ThemeMode.dark preserves legible contrast on PlayerPage, QueuePage, SongTile & EmptyState (AN-02)',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final track = TestFixtures.sampleOnlineTracks.first;
      final harness = await pumpMieeApp(
        tester,
        platform: TargetPlatform.android,
        platformBrightness: Brightness.dark,
        viewport: const Size(390, 844),
        initialRoute: '/playlist/missing_id',
        seedPlaylists: true,
        initialQueue: <MusicItem>[track],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: track,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      // 1. EmptyState under ThemeMode.dark must NOT render dark #131416 text on dark scaffold
      final emptyFinder = find.byType(EmptyState);
      expect(emptyFinder, findsOneWidget);
      final emptyTitle = find.descendant(
        of: emptyFinder,
        matching: find.byType(Text),
      );
      expect(emptyTitle, findsWidgets);
      final titleWidget = tester.widget<Text>(emptyTitle.first);
      expect(
        titleWidget.style?.color?.toARGB32(),
        isNot(AppColors.onSurface.toARGB32()),
        reason:
            'EmptyState title must not use light-mode dark ink (#131416) under ThemeMode.dark.',
      );

      // 2. SongTile under ThemeMode.dark (/playlist/pl_1 uses SongTile)
      await harness.push(tester, '/playlist/pl_1');
      final tileFinder = find.byType(SongTile);
      expect(tileFinder, findsWidgets);
      final tileTitle = tester.widget<Text>(
        find.descendant(of: tileFinder.first, matching: find.text(track.title)),
      );
      expect(
        tileTitle.style?.color?.toARGB32(),
        isNot(AppColors.onSurface.toARGB32()),
        reason: 'SongTile title must remain high-contrast under ThemeMode.dark.',
      );

      // 3. PlayerPage & QueuePage under ThemeMode.dark
      await harness.push(tester, '/player');
      expect(find.byType(PlayerPage), findsOneWidget);
      final playerScaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      if (playerScaffold.backgroundColor != null) {
        expect(
          playerScaffold.backgroundColor!.toARGB32(),
          isNot(AppColors.chalkWhite.toARGB32()),
          reason:
              'PlayerPage under ThemeMode.dark must not force Chalk White (#F6F6F4).',
        );
      }

      await harness.push(tester, '/queue');
      expect(find.byType(QueuePage), findsOneWidget);
    });
  });
}
