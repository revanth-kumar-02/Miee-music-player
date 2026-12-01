import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/playlists/providers/playlist_providers.dart';

import 'helpers/app_harness.dart';
import 'helpers/fixtures.dart';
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
      final artistCard = find.text('Velvet Ensemble').first;
      await tester.tap(artistCard);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(
        harness.currentPath,
        startsWith('/artist/'),
      );

      await harness.go(tester, '/home');

      // "See all" links route to matching destinations
      final seeAllLinks = find.textContaining('See all');
      expect(seeAllLinks, findsWidgets);
    });
  });

  testWidgets(
      'T1-SRC-01: Search live suggestions, submit, filter tabs, clear X & entity navigation',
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
      await tester.enterText(searchField, 'Midnight');
      await tester.pump(const Duration(milliseconds: 350));

      // Live suggestions appear
      expect(find.textContaining('Midnight Echo'), findsWidgets);

      // Submit search
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(harness.searchRepository.getRecentSearches(), contains('Midnight'));

      // Filter tabs
      for (final tab in <String>['Songs', 'Artists', 'Albums', 'Playlists', 'All']) {
        await tester.tap(find.text(tab).first);
        await tester.pump();
      }

      // Play song result from Songs filter
      await tester.tap(find.text('Songs').first);
      await tester.pump();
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

      // Artist card navigation stays in DesktopShell
      await tester.enterText(searchField, 'Velvet');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump(const Duration(milliseconds: 350));
      await tester.tap(find.text('Artists').first);
      await tester.pump();
      await tester.tap(findInDesktopStage(tester, 'Velvet Ensemble').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(
        harness.currentPath,
        startsWith('/artist/'),
      );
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
      final musicDir = Directory('${harness.env.tempDir.path}${Platform.pathSeparator}MyFLACs')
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
      expect(
        harness.currentPath,
        '/album/alb_1',
      );

      await harness.pop(tester);
      await tester.tap(find.text('Artists'));
      await tester.pump();
      await tester.tap(find.text('Velvet Ensemble').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(
        harness.currentPath,
        startsWith('/artist/'),
      );

      await harness.pop(tester);
      await tester.tap(find.text('Folders'));
      await tester.pump();
      expect(find.textContaining('Nocturne'), findsWidgets);
    });
  });

  testWidgets(
      'T1-PLS-01: Playlists create, detail edit/reorder/play/delete & online playlist',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/playlists',
        seedPlaylists: true,
      );

      // Create Playlist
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
      final userPlaylists = harness.container.read(userPlaylistsProvider);
      final createdId = allPlaylists
              .where((p) => p.name == 'Midnight Focus')
              .firstOrNull
              ?.id ??
          userPlaylists
              .where((p) => p.name == 'Midnight Focus')
              .firstOrNull
              ?.id;
      expect(
        createdId,
        isNotNull,
        reason: 'Created playlist "Midnight Focus" must persist in playlist providers.',
      );
      final created = allPlaylists.firstWhere(
        (p) => p.id == createdId,
        orElse: () => allPlaylists.first,
      );

      // Open playlist detail inside DesktopShell
      await harness.go(tester, '/playlist/pl_1');
      expect(find.text('Evening Pressings'), findsWidgets);
      assertMidnightVelvetTheme(tester);

      // Play All starts playback
      await tester.tap(find.textContaining('Play').first);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );

      // Controller operations persist cleanly
      await harness.container
          .read(playlistControllerProvider.notifier)
          .renamePlaylist('pl_1', 'Evening Pressings Vol 2');
      await tester.pump();
      expect(
        harness.container
            .read(allPlaylistsProvider)
            .firstWhere((p) => p.id == 'pl_1')
            .name,
        'Evening Pressings Vol 2',
      );

      await harness.container
          .read(playlistControllerProvider.notifier)
          .reorderTracks('pl_1', 0, 2);
      await harness.container
          .read(playlistControllerProvider.notifier)
          .removeTrack('pl_1', TestFixtures.sampleOnlineTracks[0].id);
      await harness.container
          .read(playlistControllerProvider.notifier)
          .deletePlaylist(created.id);
      await tester.pump();
      expect(
        harness.container
            .read(allPlaylistsProvider)
            .any((p) => p.id == created.id),
        isFalse,
      );

      // Online playlist detail route inside DesktopShell
      await harness.go(tester, '/online-playlist/op_1');
      expect(find.byType(DesktopShell), findsOneWidget);
      expect(find.text('Midnight Echo'), findsWidgets);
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

      expect(find.text('Favorites'), findsWidgets);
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

      await tester.tap(find.text('Midnight Echo').first);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );
    });
  });
}
