import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/playlists/providers/playlist_providers.dart';

import 'helpers/app_harness.dart';
import 'helpers/opaque_assertions.dart';
import 'helpers/test_env.dart';

void main() {
  testWidgets(
      'T1-HOM-01: Listen Now has real data, zero hardcoded spotlight/artists/bell, valid See all routes',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        seedLibrary: true,
        seedRecommendations: true,
        seedDailyMixes: true,
        seedHistory: true,
      );

      // Zero hardcoded fake spotlight / bell / DAC
      expect(find.textContaining('Kannukulla'), findsNothing);
      expect(find.byIcon(Icons.notifications_none_rounded), findsNothing);
      expect(find.byIcon(Icons.notifications_outlined), findsNothing);

      // Filter strip
      for (final chip in <String>['Recent', 'Favorites', 'Local', 'Mixes', 'All']) {
        final chipFinder = find.text(chip);
        expect(chipFinder, findsWidgets);
        await tester.tap(chipFinder.first);
        await tester.pump();
      }

      // Resume Hero Play button
      final playHero = find.widgetWithText(ElevatedButton, 'Play');
      expect(playHero, findsWidgets);
      await tester.tap(playHero.first);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );

      // Artist portrait opens /artist/:id
      final artistCard = findInDesktopStage(tester, 'Velvet Ensemble').first;
      await tester.tap(artistCard);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, startsWith('/artist/'));

      await harness.go(tester, '/home');

      // "See all" links must exist and route to matching destinations (FN-03)
      final seeAllLinks = find.byWidgetPredicate(
        (w) =>
            w is Text &&
            (w.data?.toLowerCase().contains('see all') ?? false),
      );
      expect(seeAllLinks, findsWidgets);

      // Find the "See all" action paired with Recommended Albums -> must route to /albums (NOT /history)
      final albumsHeader = find.text('Recommended Albums');
      expect(albumsHeader, findsOneWidget);
      final albumsHeaderTop = tester.getRect(albumsHeader).top;
      final albumsSeeAll = seeAllLinks.evaluate().firstWhere(
        (e) {
          final box = e.renderObject as RenderBox;
          final dy = box.localToGlobal(Offset.zero).dy;
          return (dy - albumsHeaderTop).abs() < 24.0;
        },
        orElse: () => seeAllLinks.evaluate().first,
      );
      await tester.ensureVisible(
        find.byElementPredicate((e) => identical(e, albumsSeeAll)),
      );
      await tester.pump();
      await tester.tap(
        find.byElementPredicate((e) => identical(e, albumsSeeAll)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(
        harness.currentPath,
        '/albums',
        reason: 'Recommended Albums "See all" must route to /albums, not /history.',
      );

      await harness.go(tester, '/home');

      // Daily Mixes "See all" -> must route to /playlists
      final mixesHeader = find.text('Daily Mixes');
      expect(mixesHeader, findsOneWidget);
      final mixesHeaderTop = tester.getRect(mixesHeader).top;
      final mixesSeeAll = seeAllLinks.evaluate().firstWhere(
        (e) {
          final box = e.renderObject as RenderBox;
          final dy = box.localToGlobal(Offset.zero).dy;
          return (dy - mixesHeaderTop).abs() < 24.0;
        },
        orElse: () => seeAllLinks.evaluate().last,
      );
      await tester.ensureVisible(
        find.byElementPredicate((e) => identical(e, mixesSeeAll)),
      );
      await tester.pump();
      await tester.tap(
        find.byElementPredicate((e) => identical(e, mixesSeeAll)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(
        harness.currentPath,
        '/playlists',
        reason: 'Daily Mixes "See all" must route to /playlists.',
      );
    });
  });

  testWidgets(
      'T1-SRC-01: Search live suggestion tap, submit, filter tabs, row Queue/Heart, clear X & entity card nav',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/search',
        seedLibrary: true,
      );

      final searchField = find.byType(TextField).first;
      await tester.tap(searchField);
      await tester.enterText(searchField, 'Garnet');
      // Pump past 120ms suggestion debounce but before 250ms full search completes
      await tester.pump(const Duration(milliseconds: 160));

      // Live suggestions appear & tapping a live suggestion starts playback
      expect(find.text('LIVE SUGGESTIONS'), findsOneWidget);
      final liveSuggestion = findInDesktopStage(tester, 'Garnet Horizon').first;
      await tester.tap(liveSuggestion);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );

      // Submit search
      await tester.tap(searchField);
      await tester.enterText(searchField, 'Midnight');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(harness.searchRepository.getRecentSearches(), contains('Midnight'));

      // Filter tabs
      for (final tab in <String>['Songs', 'Artists', 'Albums', 'Playlists', 'All']) {
        await tester.tap(find.text(tab).first);
        await tester.pump();
      }

      // Under Songs: test Add to Queue, Add to Favorites & Play row
      await tester.tap(find.text('Songs').first);
      await tester.pump();
      final queueBefore = harness.queueManager.queue.length;
      final addToQueueBtn = findInDesktopStage(tester, 'Midnight Echo').evaluate().isNotEmpty
          ? find.byTooltip('Add to Queue').first
          : find.byIcon(Icons.playlist_add_rounded).first;
      expect(addToQueueBtn, findsOneWidget);
      await tester.tap(addToQueueBtn);
      await tester.pump();
      expect(harness.queueManager.queue.length, greaterThan(queueBefore));

      final favBefore = harness.container.read(favoritesProvider).length;
      final heartBtn = find.byTooltip('Add to Favorites').first;
      await tester.tap(heartBtn);
      await tester.pump();
      expect(harness.container.read(favoritesProvider).length, greaterThan(favBefore));

      await tester.tap(findInDesktopStage(tester, 'Midnight Echo').last);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );

      // Clear X button resets query
      final clearBtn = find.byIcon(Icons.close_rounded);
      expect(clearBtn, findsWidgets);
      await tester.tap(clearBtn.first);
      await tester.pump();

      // Search "Velvet" -> Artists card nav -> Albums card nav -> Online Playlist card nav
      await tester.enterText(searchField, 'Velvet');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump(const Duration(milliseconds: 350));

      await tester.tap(find.text('Artists').first);
      await tester.pump();
      await tester.tap(findInDesktopStage(tester, 'Velvet Ensemble').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, startsWith('/artist/'));
      expect(find.byType(DesktopShell), findsOneWidget);

      await harness.pop(tester);
      await tester.tap(find.text('Albums').first);
      await tester.pump();
      final albumCard = findInDesktopStage(tester, 'Nocturne Sessions').first;
      await tester.tap(albumCard);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, startsWith('/album/'));
      expect(find.byType(DesktopShell), findsOneWidget);

      await harness.pop(tester);
      await tester.tap(find.text('Playlists').first);
      await tester.pump();
      final onlinePlaylistCard =
          findInDesktopStage(tester, 'Late Night Velvet Selection').first;
      await tester.tap(onlinePlaylistCard);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, startsWith('/online-playlist/'));
      expect(find.byType(DesktopShell), findsOneWidget);
    });
  });

  testWidgets(
      'T1-LIB-01: Local Library format tags, tabs, inline filter, Rescan & Add Music Folder',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/local-songs',
        seedLibrary: true,
      );

      // Honest extension tags
      expect(find.text('FLAC'), findsWidgets);
      expect(find.text('MP3'), findsWidgets);
      expect(find.text('M4A'), findsWidgets);
      expect(find.text('WAV'), findsWidgets);

      // Inline filter narrows rows
      final filterField = find.byType(TextField).first;
      await tester.enterText(filterField, 'Obsidian');
      await tester.pump();
      expect(find.text('Obsidian Echo'), findsOneWidget);
      expect(find.text('Amber Turntable'), findsNothing);
      await tester.enterText(filterField, '');
      await tester.pump();

      // Rescan triggers scanDevice(forceRefresh: true)
      final beforeScan = harness.mediaRepository.scanCount;
      await tester.tap(find.text('Rescan'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(harness.mediaRepository.scanCount, greaterThan(beforeScan));

      // Add Music Folder with real temp subfolder
      final musicDir =
          Directory('${harness.env.tempDir.path}${Platform.pathSeparator}MyFLACs')
            ..createSync();
      await tester.tap(find.text('Add Music Folder'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final dialogField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(dialogField, musicDir.path);
      await tester.tap(find.text('Add Folder').last);
      await tester.pump(const Duration(milliseconds: 200));

      expect(
        harness.mediaRepository.preferences.includedFolders,
        isNotEmpty,
      );

      // Switch tabs: Albums -> open album detail; Artists -> open artist detail; Folders
      await tester.tap(find.text('Albums'));
      await tester.pump();
      await tester.tap(find.text('Nocturne Sessions').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, '/album/alb_1');

      await harness.pop(tester);
      await tester.tap(find.text('Artists'));
      await tester.pump();
      await tester.tap(find.text('Velvet Ensemble').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, startsWith('/artist/'));

      await harness.pop(tester);
      await tester.tap(find.text('Folders'));
      await tester.pump();
      expect(find.textContaining('Nocturne'), findsWidgets);
    });
  });

  testWidgets(
      'T1-PLS-01: Playlists UI create, restart persistence, detail edit/reorder/remove/delete & online playlist',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/playlists',
        seedPlaylists: true,
      );

      // 1. UI Create Playlist
      final createTooltip = find.byTooltip('Create Playlist');
      final createText = findInDesktopStageContaining(tester, 'Create');
      expect(
        createTooltip.evaluate().isNotEmpty || createText.evaluate().isNotEmpty,
        isTrue,
        reason: 'Create Playlist trigger must exist on /playlists.',
      );
      final createBtn = createTooltip.evaluate().isNotEmpty
          ? createTooltip.first
          : createText.first;
      await tester.ensureVisible(createBtn);
      await tester.pump();
      await tester.tap(createBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final nameField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(nameField, 'Midnight Focus');
      await tester.pump();
      final dialogCreateBtn = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining('Create'),
      );
      await tester.tap(dialogCreateBtn.last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final allPlaylists = harness.container.read(allPlaylistsProvider);
      final createdId = allPlaylists
          .where((p) => p.name == 'Midnight Focus')
          .firstOrNull
          ?.id;
      expect(
        createdId,
        isNotNull,
        reason: 'Created playlist "Midnight Focus" must persist in playlist providers.',
      );

      // 2. Restart persistence verification (FN-09)
      final snapshot = snapshotHiveBoxes();
      await closeMieeAppForRestart(tester);
      final restarted = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/playlists',
        restoredHiveSnapshot: snapshot,
        seedPlaylists: false,
      );
      expect(
        restarted.container
            .read(allPlaylistsProvider)
            .any((p) => p.name == 'Midnight Focus'),
        isTrue,
        reason: 'Playlist created via UI must persist across app restart.',
      );

      // 3. Open playlist detail inside DesktopShell & verify Midnight Velvet theme
      await restarted.go(tester, '/playlist/pl_1');
      expect(findInDesktopStage(tester, 'Evening Pressings'), findsWidgets);
      assertMidnightVelvetTheme(tester);

      // Play All starts playback
      await tester.tap(find.textContaining('Play').first);
      await tester.pump();
      expect(
        restarted.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );

      // 4. UI-driven rename via options menu -> Edit Playlist
      final moreMenuBtn = find.byIcon(Icons.more_vert).first;
      expect(moreMenuBtn, findsOneWidget);
      await tester.tap(moreMenuBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.textContaining('Edit').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final renameField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(renameField, 'Evening Pressings Vol 2');
      await tester.pump();
      await tester.tap(find.text('Save').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        restarted.container
            .read(allPlaylistsProvider)
            .firstWhere((p) => p.id == 'pl_1')
            .name,
        'Evening Pressings Vol 2',
      );

      // 5. UI-driven Reorder mode -> drag handle -> Done
      await tester.tap(moreMenuBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.textContaining('Reorder').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final handles = find.byType(ReorderableDragStartListener);
      expect(handles, findsNWidgets(2));
      await tester.drag(handles.last, const Offset(0, -80));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // 6. UI-driven Delete on created playlist
      await restarted.go(tester, '/playlist/$createdId');
      await tester.tap(find.byIcon(Icons.more_vert).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.textContaining('Delete').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.textContaining('Delete').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        restarted.container
            .read(allPlaylistsProvider)
            .any((p) => p.id == createdId),
        isFalse,
      );

      // 7. Online playlist detail route inside DesktopShell
      await restarted.go(tester, '/online-playlist/op_1');
      expect(find.byType(DesktopShell), findsOneWidget);
      assertMidnightVelvetTheme(tester);
      expect(findInDesktopStage(tester, 'Midnight Echo'), findsWidgets);
    });
  });

  testWidgets(
      'T1-FAV-01: Favorites sentence-case header, contrast, filter, Play All & unheart',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/liked-songs',
        seedFavorites: true,
      );

      expect(findInDesktopStage(tester, 'Favorites'), findsWidgets);
      expect(find.text('HEAVY ROTATION'), findsNothing);

      // Check Play All button does not use Colors.black text on crimson
      final playAllText = find.text('Play All');
      expect(playAllText, findsWidgets);
      final textWidget = tester.widget<Text>(playAllText.first);
      expect(textWidget.style?.color, isNot(Colors.black));

      await tester.tap(playAllText.first);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );

      // Unheart removes track from favoritesProvider
      final beforeCount = harness.container.read(favoritesProvider).length;
      final heartBtn = find.byIcon(Icons.favorite_rounded).first;
      await tester.tap(heartBtn);
      await tester.pump();
      expect(
        harness.container.read(favoritesProvider).length,
        lessThan(beforeCount),
      );
    });
  });

  testWidgets(
      'T1-HIS-01: Listening History sentence-case header & honest album/source column',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/history',
        seedHistory: true,
      );

      expect(find.text('Listening History'), findsWidgets);
      expect(find.text('SESSION HISTORY'), findsNothing);
      expect(find.text('Master Stream'), findsNothing);
      expect(find.text('Garnet Tapes'), findsOneWidget);

      await tester.tap(findInDesktopStage(tester, 'Midnight Echo').first);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );
    });
  });
}
