import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/media/domain/models.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/playlists/providers/playlist_providers.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/models/track.dart';
import 'package:Miee/shared/widgets/bottom_navigation.dart';

import 'helpers/app_harness.dart';
import 'helpers/fake_repositories.dart';
import 'helpers/fixtures.dart';
import 'helpers/opaque_assertions.dart';
import 'helpers/test_env.dart';

void main() {
  testWidgets(
      'T3-XPL-01: Cross-view playback, favorite & playlist state stay synchronized (stage-scoped)',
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
      await tester.tap(findInDesktopStage(tester, 'Midnight Echo').first);
      await tester.pump();

      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );
      final trackAId =
          harness.container.read(playerControllerProvider).currentTrack?.id;
      expect(trackAId, isNotNull);

      // Verify Bottom Bar shows track A
      final bar = findDesktopPlayerBar(tester);
      expect(
        find.descendant(of: bar, matching: find.text('Midnight Echo')),
        findsOneWidget,
      );

      // 2. Heart track A on Bottom Bar -> verify strictly inside /liked-songs STAGE
      final heartBtn = find.descendant(
        of: bar,
        matching: find.byIcon(Icons.favorite_border_rounded),
      );
      expect(heartBtn, findsOneWidget);
      await tester.tap(heartBtn);
      await tester.pump();

      await harness.go(tester, '/liked-songs');
      expect(
        findInDesktopStage(tester, 'Midnight Echo'),
        findsWidgets,
        reason: 'Favorited track must appear in /liked-songs stage (not masked by player bar).',
      );

      // 3. Navigate to /local-songs and play local track B
      await harness.go(tester, '/local-songs');
      await tester.tap(findInDesktopStage(tester, 'Midnight Velvet Prelude').first);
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

      // Verify Now Playing stage (excluding player bar) renders track B
      await harness.go(tester, '/now-playing');
      expect(
        findInDesktopStage(tester, 'Midnight Velvet Prelude'),
        findsWidgets,
        reason: 'Active track must render inside /now-playing stage.',
      );

      // 4. Add track B to playlist pl_1 via UI ('Add Songs' on /playlist/pl_1) -> verify in stage
      await harness.go(tester, '/playlist/pl_1');
      final addSongsBtn = findInDesktopStageContaining(tester, 'Add Songs');
      final addSongsTooltip = find.byTooltip('Add Songs');
      final addTrigger = addSongsTooltip.evaluate().isNotEmpty
          ? addSongsTooltip.first
          : addSongsBtn.first;
      expect(
        addTrigger,
        findsOneWidget,
        reason: 'Playlist detail must provide UI Add Songs control.',
      );
      await tester.tap(addTrigger);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.textContaining('Device Music').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final sheetTrack = find.text('Midnight Velvet Prelude').last;
      await tester.ensureVisible(sheetTrack);
      await tester.pump();
      await tester.tap(sheetTrack);
      await tester.pump();
      await tester.tap(find.textContaining('Add 1 Song'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        findInDesktopStage(tester, 'Midnight Velvet Prelude'),
        findsWidgets,
        reason: 'Added track must render inside /playlist/pl_1 stage.',
      );
    });
  });

  testWidgets(
      'T3-RSZ-01: Live resize matrix (1680x1050..800x600) with Queue open/closed, rail & player bar RS-02',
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
          position: const Duration(seconds: 42),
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

        // RS-02: Player bar title, scrubber, and controls stay aligned with non-zero widths
        assertPlayerBarResponsiveness(tester);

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
          assertPlayerBarResponsiveness(tester);
        }

        // Close Queue drawer before next resize step
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
      }
    });
  });

  testWidgets(
      'T3-KEY-01: Global Ctrl+K routes to /search and focuses search input from every route (including /search)',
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
          harness.currentPath,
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

      // Also test Ctrl+K while already on /search with focus on a non-input widget
      await tester.tap(find.text('Songs').first);
      await tester.pump();
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyK);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final searchFocusCtx = FocusManager.instance.primaryFocus?.context;
      expect(
        searchFocusCtx?.widget is EditableText ||
            searchFocusCtx?.findAncestorWidgetOfExactType<EditableText>() != null,
        isTrue,
        reason: 'Ctrl+K while already on /search with unfocused input must re-focus EditableText.',
      );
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
      expect(harness.currentPath, '/album/alb_1');
      await harness.pop(tester);
      expect(harness.currentPath, '/local-songs');

      await harness.go(tester, '/playlists');
      await harness.push(tester, '/playlist/pl_1');
      assertMidnightVelvetTheme(tester);
      await harness.pop(tester);
      expect(harness.currentPath, '/playlists');

      await harness.go(tester, '/settings');
      await harness.push(tester, '/favourite-artists');
      assertMidnightVelvetTheme(tester);
      await harness.pop(tester);
      expect(harness.currentPath, '/settings');
    });
  });

  testWidgets(
      'T3-OVL-01: Scroll-end zero bottom-bar overlap & zero 120px dead bottom void across all 12 RS-03 screens',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final longSongs = TestFixtures.generateLongLocalSongs(count: 24);
      final longAlbums = List<MediaAlbum>.generate(
        12,
        (i) => MediaAlbum(
          id: i == 0 ? 'alb_1' : 'alb_extra_$i',
          title: i == 0 ? 'Nocturne Sessions' : 'Master Album ${i + 1}',
          artist: 'Velvet Ensemble',
          trackCount: 4,
          artworkPath: '',
        ),
      );
      final longArtists = List<MediaArtist>.generate(
        12,
        (i) => MediaArtist(
          id: i == 0 ? 'art_1' : 'art_extra_$i',
          name: i == 0 ? 'Velvet Ensemble' : 'Artist Ensemble ${i + 1}',
          trackCount: 4,
          albumCount: 1,
        ),
      );
      final longFolders = List<MediaFolder>.generate(
        12,
        (i) => MediaFolder(
          name: 'Music Folder ${i + 1}',
          path: 'C:\\Music\\Folder_${i + 1}',
          trackCount: 4,
        ),
      );
      final mediaRepo = FakeMediaRepository(
        songs: longSongs,
        albums: longAlbums,
        artists: longArtists,
        folders: longFolders,
      );
      final longTopTracks = List<ArtistTopTrack>.generate(
        16,
        (i) => ArtistTopTrack(
          id: 'top_$i',
          title: 'Artist Track ${i + 1}',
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
        viewport: const Size(800, 600),
        initialRoute: '/local-songs',
        customMediaRepo: mediaRepo,
        customArtistRepo: artistRepo,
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

      // Add extra favorites & playlists so /liked-songs and /playlist/pl_1 also scroll at 1280x720
      for (var i = 0; i < 16; i++) {
        await harness.container.read(favoritesProvider.notifier).addFavorite(
              Track(
                id: 'fav_long_$i',
                title: 'Favorite Track ${i + 1}',
                artist: 'Velvet Ensemble',
                imageUrl: '',
                duration: '3:20',
                filePath: '',
              ),
            );
      }
      final plNotifier = harness.container.read(playlistControllerProvider.notifier);
      for (final s in longSongs.take(14)) {
        await plNotifier.addTrack(
          'pl_1',
          Track(
            id: s.id,
            title: s.title,
            artist: s.artist,
            imageUrl: s.artworkPath,
            duration: s.duration,
            filePath: s.filePath,
            albumName: s.album,
          ),
        );
      }
      await tester.pump();

      for (final size in <Size>[const Size(800, 600), const Size(1280, 720)]) {
        setViewport(tester, size);
        final bar = findDesktopPlayerBar(tester);

        // 1. /home
        await harness.go(tester, '/home');
        final homeScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, homeScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: homeScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStageContaining(tester, 'Mix').last,
        );

        // 2. /search
        await harness.go(tester, '/search');
        final searchScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, searchScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: searchScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStage(tester, 'Silent Vinyl').last,
        );

        // 3. /local-songs (Tracks, Albums, Artists, Folders)
        await harness.go(tester, '/local-songs');
        final tracksScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, tracksScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: tracksScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStage(tester, 'Archive Track 24'),
        );

        await tester.tap(find.text('Albums'));
        await tester.pump();
        final albumsTabScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, albumsTabScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: albumsTabScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStage(tester, 'Master Album 12').last,
        );

        await tester.tap(find.text('Artists'));
        await tester.pump();
        final artistsTabScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, artistsTabScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: artistsTabScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStage(tester, 'Artist Ensemble 12').last,
        );

        await tester.tap(find.text('Folders'));
        await tester.pump();
        final foldersTabScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, foldersTabScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: foldersTabScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStageContaining(tester, 'Music Folder 12').last,
        );

        // 4. /playlists
        await harness.go(tester, '/playlists');
        final playlistsScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, playlistsScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: playlistsScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStage(tester, 'Studio Focus').last,
        );

        // 5. /liked-songs
        await harness.go(tester, '/liked-songs');
        final favScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, favScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: favScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStage(tester, 'Favorite Track 16').last,
        );

        // 6. /history
        await harness.go(tester, '/history');
        final histScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, histScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: histScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStage(tester, 'Silent Vinyl').last,
        );

        // 7. /albums (Master Albums)
        await harness.go(tester, '/albums');
        final masterAlbumsScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, masterAlbumsScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: masterAlbumsScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStage(tester, 'Master Album 12').last,
        );

        // 8. /artist/art_1
        await harness.go(tester, '/artist/art_1');
        final artistDetailScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, artistDetailScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: artistDetailScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStageContaining(tester, 'Artist Track').last,
        );

        // 9. /album/alb_1
        await harness.go(tester, '/album/alb_1');
        final albumDetailScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, albumDetailScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: albumDetailScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStageContaining(tester, 'Archive Track').last,
        );

        // 10. /playlist/pl_1
        await harness.go(tester, '/playlist/pl_1');
        final playlistDetailScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, playlistDetailScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: playlistDetailScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStage(tester, 'Archive Track 14').last,
        );

        // 11. /settings
        await harness.go(tester, '/settings');
        final settingsScroll = findDesktopStageScrollable(tester);
        assertNoExcessiveBottomVoid(tester, settingsScroll);
        await assertZeroBottomBarOverlap(
          tester,
          scrollableFinder: settingsScroll,
          bottomBarFinder: bar,
          lastItemFinder: findInDesktopStageContaining(tester, 'About').last,
        );
      }
    });
  });
}
