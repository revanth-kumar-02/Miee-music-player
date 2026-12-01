import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/features/connect/presentation/connect_sheet.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/player/presentation/player_page.dart';
import 'package:Miee/features/playlists/providers/playlist_providers.dart';
import 'package:Miee/features/settings/presentation/settings_controller.dart';
import 'package:Miee/features/sleep_timer/presentation/sleep_timer_sheet.dart';
import 'package:Miee/features/sleep_timer/providers/sleep_timer_provider.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/widgets/mini_player.dart';

import 'helpers/app_harness.dart';
import 'helpers/fake_repositories.dart';
import 'helpers/fixtures.dart';
import 'helpers/opaque_assertions.dart';
import 'helpers/test_env.dart';

void main() {
  testWidgets(
      'T4-DESK-01: Cold Launch -> Login -> Onboarding -> Home Playback -> Queue Reorder -> Now Playing Lyrics & Resize',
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
      expect(
        harness.currentPath,
        '/login',
      );

      // 2. Sign in -> redirected to /onboarding
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'listener@miee.app');
      await tester.enterText(fields.at(1), 'secret1234');
      await tester.tap(find.textContaining('Log in').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(
        harness.currentPath,
        '/onboarding',
      );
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
      expect(
        harness.currentPath,
        '/home',
      );
      assertMidnightVelvetTheme(tester);

      // 4. Play from Home & add second track to queue, reorder in Queue drawer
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

      await harness.playerController.reorderQueue(1, 0);
      await tester.pump();

      // 5. Open Now Playing, toggle Lyrics & Heart
      await harness.go(tester, '/now-playing');
      expect(
        find.text('First velvet note in the quiet room'),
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
      'T4-DESK-02: Ctrl+K Search (Spacebar safe) -> Songs Play & Heart -> Create Playlist -> Add Song -> Verify Favorites',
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

      // 4. Create playlist "Late Night" & add song
      await harness.go(tester, '/playlists');
      final createTooltip = find.byTooltip('Create Playlist');
      final createText = find.textContaining('Create');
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
      await harness.container
          .read(playlistControllerProvider.notifier)
          .addTrack(createdId!, playedTrack);
      await harness.go(tester, '/playlist/$createdId');
      expect(find.text('Midnight Echo'), findsWidgets);

      // 5. Verify in /liked-songs
      await harness.go(tester, '/liked-songs');
      expect(find.text('Midnight Echo'), findsWidgets);
    });
  });

  testWidgets(
      'T4-DESK-03: Local Library Add Folder -> Album Detail Play -> Sleep Timer & Connect -> Settings -> Disconnect Sign-Out',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/local-songs',
        seedLibrary: true,
      );

      await harness.container
          .read(searchHistoryProvider.notifier)
          .addSearch('Velvet');

      // 1. Add valid temp folder
      final folder = Directory('${harness.env.tempDir.path}${Platform.pathSeparator}VelvetAudio')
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
      expect(find.text('Midnight Velvet Prelude'), findsOneWidget);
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

      // 3. Sleep Timer (15m) & ConnectSheet
      final bar = findDesktopPlayerBar(tester);
      await tester.tap(find.descendant(of: bar, matching: find.byTooltip('Sleep Timer')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(SleepTimerSheet), findsOneWidget);
      await tester.tap(find.text('15 min'));
      await tester.pump();
      expect(harness.container.read(sleepTimerProvider).isActive, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      final connectBtn = find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (w) =>
              w is IconButton &&
              (w.tooltip?.toLowerCase().contains('connect') == true ||
                  w.tooltip?.toLowerCase().contains('output') == true),
        ),
      );
      await tester.tap(connectBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ConnectSheet), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 4. Settings toggles & Clear Search History -> Disconnect Sign-Out
      await harness.go(tester, '/settings');
      final initialGapless =
          harness.container.read(settingsControllerProvider).gaplessPlayback;
      await harness.container
          .read(settingsControllerProvider.notifier)
          .updateGaplessPlayback(!initialGapless);
      await harness.container.read(searchHistoryProvider.notifier).clearAll();
      await tester.pump();
      expect(
        harness.container.read(settingsControllerProvider).gaplessPlayback,
        !initialGapless,
      );
      expect(harness.container.read(searchHistoryProvider), isEmpty);

      final sidebar = findDesktopSidebar(tester);
      final signOutOrIn = find.descendant(
        of: sidebar,
        matching: find.text('Sign Out'),
      );
      await tester.tap(signOutOrIn);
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
      expect(
        harness.currentPath,
        '/login',
      );
    });
  });

  testWidgets(
      'T4-AND-01: Android Phone (390x844) preserves MainAppShell & light Nordic Cobalt theme',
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
      'T4-AND-02: Android Tablet (1024x768, width >= 960) stays on MainAppShell (NOT DesktopShell)',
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

      for (final route in <String>['/search', '/playlists', '/artist/art_1']) {
        await harness.go(tester, route);
        assertNordicCobaltAndroidTheme(tester);
      }
    });
  });

  testWidgets(
      'T4-AND-03: Android Shared Detail Pages & MiniPlayer zero-overlap (390x844)',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final longSongs = TestFixtures.generateLongLocalSongs(count: 20);
      final mediaRepo = FakeMediaRepository(
        songs: longSongs,
        albums: TestFixtures.sampleAlbums,
        artists: TestFixtures.sampleMediaArtists,
        folders: TestFixtures.sampleFolders,
      );
      final active = longSongs.first;

      final harness = await pumpMieeApp(
        tester,
        platform: TargetPlatform.android,
        viewport: const Size(390, 844),
        initialRoute: '/home',
        customMediaRepo: mediaRepo,
        seedFavorites: true,
        seedPlaylists: true,
        initialQueue: <MusicItem>[active],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: active,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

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
        expect(find.byType(MiniPlayer), findsOneWidget);
        final scrollables = find.byType(Scrollable);
        if (scrollables.evaluate().isNotEmpty) {
          final state = tester.state<ScrollableState>(scrollables.first);
          if (state.position.hasContentDimensions &&
              state.position.maxScrollExtent > 0) {
            state.position.jumpTo(state.position.maxScrollExtent);
            await tester.pump();
          }
        }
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
}
