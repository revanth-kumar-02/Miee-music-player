import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/playlists/providers/playlist_providers.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/widgets/bottom_navigation.dart';

import 'helpers/app_harness.dart';
import 'helpers/fake_repositories.dart';
import 'helpers/fixtures.dart';
import 'helpers/opaque_assertions.dart';
import 'helpers/test_env.dart';

void main() {
  testWidgets(
      'T3-XPL-01: Cross-view playback, favorite & playlist state stay synchronized',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/search',
        seedLibrary: true,
        seedPlaylists: true,
      );

      // 1. Play track A from Search Songs
      final searchField = find.byType(TextField).first;
      await tester.tap(searchField);
      await tester.enterText(searchField, 'Midnight');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.text('Songs').first);
      await tester.pump();
      await tester.tap(find.text('Midnight Echo').first);
      await tester.pump();

      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );
      final trackAId =
          harness.container.read(playerControllerProvider).currentTrack?.id;
      expect(trackAId, isNotNull);

      // Verify Bottom Bar & Now Playing show track A
      final bar = findDesktopPlayerBar(tester);
      expect(
        find.descendant(of: bar, matching: find.text('Midnight Echo')),
        findsOneWidget,
      );

      // 2. Heart track A on Bottom Bar -> verify in /liked-songs
      final heartBtn = find.descendant(
        of: bar,
        matching: find.byIcon(Icons.favorite_border_rounded),
      );
      expect(heartBtn, findsOneWidget);
      await tester.tap(heartBtn);
      await tester.pump();

      await harness.go(tester, '/liked-songs');
      expect(find.text('Midnight Echo'), findsWidgets);

      // 3. Navigate to /local-songs and play local track B
      await harness.go(tester, '/local-songs');
      await tester.tap(find.text('Midnight Velvet Prelude').first);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).currentTrack?.title,
        'Midnight Velvet Prelude',
      );
      expect(
        find.descendant(
          of: findDesktopPlayerBar(tester),
          matching: find.text('Midnight Velvet Prelude'),
        ),
        findsOneWidget,
      );

      await harness.go(tester, '/now-playing');
      expect(find.text('Midnight Velvet Prelude'), findsWidgets);

      // 4. Add track B to playlist -> verify inside /playlist/pl_1
      final trackB =
          harness.container.read(playerControllerProvider).currentTrack!;
      await harness.container
          .read(playlistControllerProvider.notifier)
          .addTrack('pl_1', trackB);
      await harness.go(tester, '/playlist/pl_1');
      expect(find.text('Midnight Velvet Prelude'), findsWidgets);
    });
  });

  testWidgets(
      'T3-RSZ-01: Live resize matrix (1680x1050..800x600) with Queue open/closed & responsive rail',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final track = TestFixtures.sampleOnlineTracks.first;
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1680, 1050),
        initialRoute: '/home',
        seedLibrary: true,
        seedRecommendations: true,
        seedDailyMixes: true,
        initialQueue: <MusicItem>[track, TestFixtures.sampleOnlineTracks[1]],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: track,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      final sizes = <({Size size, double expectedRailWidth})>[
        (size: const Size(1680, 1050), expectedRailWidth: 220),
        (size: const Size(1280, 720), expectedRailWidth: 220),
        (size: const Size(1024, 700), expectedRailWidth: 68),
        (size: const Size(800, 600), expectedRailWidth: 64),
      ];

      for (final entry in sizes) {
        setViewport(tester, entry.size);
        await tester.pump();

        expect(find.byType(DesktopShell), findsOneWidget);
        expect(find.byType(BottomNavigation), findsNothing);

        final railSize = tester.getSize(findDesktopSidebar(tester));
        expect(railSize.width, closeTo(entry.expectedRailWidth, 1.0));

        // Open Queue drawer at this size
        final bar = findDesktopPlayerBar(tester);
        await tester.tap(
          find.descendant(
            of: bar,
            matching: find.byIcon(Icons.queue_music_rounded),
          ),
        );
        await tester.pump();

        for (final route in <String>['/home', '/search', '/local-songs', '/now-playing']) {
          await harness.go(tester, route);
        }

        // Close Queue drawer before next resize step
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
      }
    });
  });

  testWidgets(
      'T3-KEY-01: Global Ctrl+K routes to /search and focuses search input from every route',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        seedLibrary: true,
        seedPlaylists: true,
      );

      const routes = <String>[
        '/home',
        '/local-songs',
        '/playlists',
        '/liked-songs',
        '/history',
        '/settings',
        '/album/alb_1',
      ];

      for (final route in routes) {
        await harness.go(tester, route);

        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 420));

        expect(
          harness.router.routerDelegate.currentConfiguration.uri.path,
          '/search',
          reason: 'Ctrl+K from $route must navigate to /search.',
        );
        final focusCtx = FocusManager.instance.primaryFocus?.context;
        expect(
          focusCtx?.widget is EditableText ||
              focusCtx?.findAncestorWidgetOfExactType<EditableText>() != null,
          isTrue,
          reason: 'Ctrl+K from $route must focus the search EditableText.',
        );
      }
    });
  });

  testWidgets(
      'T3-NAV-01: Multi-level detail navigation preserves DesktopShell & Back stack',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/local-songs',
        seedLibrary: true,
        seedPlaylists: true,
      );

      await harness.push(tester, '/album/alb_1');
      assertMidnightVelvetTheme(tester);
      await harness.push(tester, '/artist/art_1');
      assertMidnightVelvetTheme(tester);

      await harness.pop(tester);
      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/album/alb_1',
      );
      await harness.pop(tester);
      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/local-songs',
      );

      await harness.go(tester, '/playlists');
      await harness.push(tester, '/playlist/pl_1');
      assertMidnightVelvetTheme(tester);
      await harness.pop(tester);
      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/playlists',
      );

      await harness.go(tester, '/settings');
      await harness.push(tester, '/favourite-artists');
      assertMidnightVelvetTheme(tester);
      await harness.pop(tester);
      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/settings',
      );
    });
  });

  testWidgets(
      'T3-OVL-01: Scroll-end zero bottom-bar overlap & Scrollbar ergonomics at 800x600 & 1280x720',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final longSongs = TestFixtures.generateLongLocalSongs(count: 24);
      final mediaRepo = FakeMediaRepository(
        songs: longSongs,
        albums: TestFixtures.sampleAlbums,
        artists: TestFixtures.sampleMediaArtists,
        folders: TestFixtures.sampleFolders,
      );
      final active = longSongs.first;

      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(800, 600),
        initialRoute: '/local-songs',
        customMediaRepo: mediaRepo,
        seedRecommendations: true,
        seedDailyMixes: true,
        seedFavorites: true,
        seedHistory: true,
        seedPlaylists: true,
        initialQueue: <MusicItem>[active],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: active,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      for (final size in <Size>[const Size(800, 600), const Size(1280, 720)]) {
        setViewport(tester, size);
        await harness.go(tester, '/local-songs');

        final bar = findDesktopPlayerBar(tester);
        final scrollable = findDesktopStageScrollable(tester);

        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: scrollable,
          bottomBarFinder: bar,
          lastItemFinder: find.text('Archive Track 24'),
        );
        expect(find.byType(Scrollbar), findsWidgets);

        await harness.go(tester, '/settings');
        final settingsScrollable = findDesktopStageScrollable(tester);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: settingsScrollable,
          bottomBarFinder: bar,
          lastItemFinder: find.textContaining('About').last,
        );

        await harness.go(tester, '/liked-songs');
        final favScrollable = findDesktopStageScrollable(tester);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: favScrollable,
          bottomBarFinder: bar,
          lastItemFinder: find.text('Silent Vinyl').last,
        );
      }
    });
  });
}
