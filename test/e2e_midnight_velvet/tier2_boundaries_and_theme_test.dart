import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/features/connect/presentation/connect_sheet.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/lyrics/domain/lyrics_model.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/daily_mix.dart';
import 'package:Miee/features/sleep_timer/presentation/sleep_timer_sheet.dart';
import 'package:Miee/shared/models/music_item.dart';

import 'helpers/app_harness.dart';
import 'helpers/fake_repositories.dart';
import 'helpers/fixtures.dart';
import 'helpers/opaque_assertions.dart';
import 'helpers/test_env.dart';

void main() {
  testWidgets('T2-EMP-01: Honest Home empty state without fabricated mixes/spotlight',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        seedLibrary: false,
        seedRecommendations: false,
        seedDailyMixes: false,
        seedHistory: false,
      );

      expect(find.textContaining('Kannukulla'), findsNothing);
      expect(find.text('Daily Mix 1'), findsNothing);
      expect(find.text('Daily Mix 6'), findsNothing);
      expect(
        find.textContaining('Add').evaluate().isNotEmpty ||
            find.textContaining('Search').evaluate().isNotEmpty,
        isTrue,
      );
    });
  });

  testWidgets('T2-EMP-02: Search empty initial, recent chips & zero-results states',
      (WidgetTester tester) async {
    // (a) Initial empty with 0 recent searches
    await expectZeroLayoutErrors(tester, () async {
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/search',
        customSearchRepo: FakeSearchRepository(recentSearches: const <String>[]),
      );
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(DesktopShell), findsOneWidget);
    });

    // (b) Recent searches + (c) Zero results
    await expectZeroLayoutErrors(tester, () async {
      final searchRepo = FakeSearchRepository(
        recentSearches: <String>['Velvet', 'Nocturne'],
      );
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/search',
        customSearchRepo: searchRepo,
      );

      expect(find.text('Velvet'), findsWidgets);
      expect(find.text('Nocturne'), findsWidgets);

      final searchField = find.byType(TextField).first;
      await tester.tap(searchField);
      await tester.enterText(searchField, 'zzzxxyy99');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(find.textContaining('No results for'), findsOneWidget);
    });
  });

  testWidgets(
      'T2-EMP-03: Distinct Library empty states (0 tracks vs 0 filter matches + Clear filter)',
      (WidgetTester tester) async {
    // (a) 0 tracks
    await expectZeroLayoutErrors(tester, () async {
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/local-songs',
        seedLibrary: false,
      );
      expect(find.textContaining('Add'), findsWidgets);
    });

    // (b) 4 tracks + non-matching filter
    await expectZeroLayoutErrors(tester, () async {
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/local-songs',
        seedLibrary: true,
      );

      final filterField = find.byType(TextField).first;
      await tester.enterText(filterField, 'nonexistent_xyz');
      await tester.pump();

      expect(find.text('NO LOCAL TRACKS FOUND'), findsNothing);
      final clearFilterBtn = find.text('Clear filter');
      expect(clearFilterBtn, findsOneWidget);

      await tester.tap(clearFilterBtn);
      await tester.pump();
      expect(find.text('Midnight Velvet Prelude'), findsOneWidget);
    });
  });

  testWidgets('T2-EMP-04: Queue empty & Detail 404/not-found Midnight Velvet states',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        customLyricsRepo: FakeLyricsRepository(lyrics: LyricsData.empty),
      );

      final bar = findDesktopPlayerBar(tester);
      await tester.tap(
        find.descendant(of: bar, matching: find.byIcon(Icons.queue_music_rounded)),
      );
      await tester.pump();
      expect(find.textContaining('Queue is empty'), findsOneWidget);

      await harness.go(tester, '/album/missing_id');
      assertMidnightVelvetTheme(tester);
      expect(find.textContaining('not found'), findsWidgets);

      await harness.go(tester, '/playlist/missing_id');
      assertMidnightVelvetTheme(tester);
    });
  });

  testWidgets('T2-LOD-01: Loading states remain dark-themed and settle cleanly',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final recsCompleter = Completer<RecommendationSections>();
      final mixCompleter = Completer<DailyMixSnapshot>();

      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        recommendationsLoader: () => recsCompleter.future,
        dailyMixLoader: () => mixCompleter.future,
      );

      assertMidnightVelvetTheme(tester);

      recsCompleter.complete(TestFixtures.sampleRecommendations);
      mixCompleter.complete(TestFixtures.sampleDailyMixSnapshot);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Midnight Velvet Mix 1'), findsWidgets);
    });
  });

  testWidgets(
      'T2-ERR-01: Error & Retry flows + invalid folder + SnackBar above PlayerBar + login error',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final searchRepo = FakeSearchRepository(
        shouldThrowError: true,
        throwOnceThenRecover: true,
      );
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/search',
        customSearchRepo: searchRepo,
        initialQueue: <MusicItem>[TestFixtures.sampleOnlineTracks.first],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: TestFixtures.sampleOnlineTracks.first,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      // (a) Search error + Retry recovery
      final searchField = find.byType(TextField).first;
      await tester.tap(searchField);
      await tester.enterText(searchField, 'Midnight');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final retryBtn = find.text('Retry');
      expect(retryBtn, findsOneWidget);
      await tester.tap(retryBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(find.text('Midnight Echo'), findsWidgets);

      // (b) Invalid folder keeps Add Music Folder dialog open
      await harness.go(tester, '/local-songs');
      await tester.tap(find.text('Add Music Folder'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final dialogField = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      );
      await tester.enterText(dialogField, r'Z:\invalid_folder_xyz');
      await tester.tap(find.text('Add Folder').last);
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Cancel').last);
      await tester.pump();

      // (c) Playback error SnackBar sits above DesktopPlayerBar
      harness.playerController.emitError('Stream unavailable');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final snackFinder = find.byType(SnackBar);
      if (snackFinder.evaluate().isNotEmpty) {
        final barRect = tester.getRect(findDesktopPlayerBar(tester));
        final snackRect = tester.getRect(snackFinder.first);
        expect(snackRect.bottom, lessThanOrEqualTo(barRect.top + 0.5));
      }
    });

    // (d) Invalid login credentials error
    await expectZeroLayoutErrors(tester, () async {
      final authRepo = FakeAuthRepository()
        ..signInError = 'Invalid login credentials';
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        isGuest: false,
        authUser: null,
        initialRoute: '/login',
        customAuthRepo: authRepo,
      );

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), 'bad@miee.app');
      await tester.enterText(fields.at(1), 'wrongpass');
      await tester.tap(find.textContaining('Log in').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.textContaining('Invalid'), findsWidgets);
    });
  });

  testWidgets(
      'T2-KEY-01: Space/Arrow shortcuts work on stage & never intercept inside TextFields',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final track = TestFixtures.sampleOnlineTracks.first;
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        initialQueue: <MusicItem>[track],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: track,
          position: const Duration(seconds: 30),
          duration: const Duration(minutes: 3),
        ),
      );

      // (a) Stage focus: Space pauses, ArrowRight +5s, ArrowLeft -5s
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.paused,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).position.inSeconds,
        35,
      );

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).position.inSeconds,
        30,
      );

      // Resume playback & focus Search TextField
      await harness.playerController.play();
      await harness.go(tester, '/search');
      final searchField = find.byType(TextField).first;
      await tester.tap(searchField);
      await tester.pump();

      await tester.enterText(searchField, 'hello world');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();

      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );
      expect(
        harness.container.read(playerControllerProvider).position.inSeconds,
        30,
      );

      // (c) Create Playlist dialog TextField also isolates Space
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
      await tester.tap(dialogField);
      await tester.enterText(dialogField, 'My Mix');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );
    });
  });

  testWidgets(
      'T2-THM-01: Midnight Velvet theme, 0 BackdropFilter, 0 gradients & 1:1 artwork across all routes',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final track = TestFixtures.sampleOnlineTracks.first;
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        seedLibrary: true,
        seedRecommendations: true,
        seedDailyMixes: true,
        seedFavorites: true,
        seedHistory: true,
        seedPlaylists: true,
        initialQueue: <MusicItem>[track],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: track,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      const routes = <String>[
        '/home',
        '/search',
        '/local-songs',
        '/playlists',
        '/liked-songs',
        '/history',
        '/now-playing',
        '/settings',
        '/rooms',
        '/albums',
        '/artists',
        '/profile',
        '/favourite-artists',
        '/about-miee',
        '/legal',
        '/album/alb_1',
        '/artist/art_1',
        '/playlist/pl_1',
      ];

      for (final route in routes) {
        await harness.go(tester, route);
        assertMidnightVelvetTheme(tester);
        assertOneToOneArtworkFrames(tester, find.byType(DesktopShell));
      }
    });
  });

  testWidgets('T2-SCL-01: Zero layout overflow at 1.25x Windows text scale',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final track = TestFixtures.sampleOnlineTracks.first;
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1024, 700),
        textScale: 1.25,
        initialRoute: '/home',
        seedLibrary: true,
        seedRecommendations: true,
        seedDailyMixes: true,
        seedFavorites: true,
        seedHistory: true,
        seedPlaylists: true,
        initialQueue: <MusicItem>[track],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: track,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      for (final route in <String>[
        '/home',
        '/search',
        '/local-songs',
        '/playlists',
        '/liked-songs',
        '/history',
        '/now-playing',
        '/settings',
      ]) {
        await harness.go(tester, route);
      }

      setViewport(tester, const Size(1280, 720));
      await harness.go(tester, '/home');
    });
  });

  testWidgets(
      'T2-MOD-01: All dialogs & modal sheets fit inside minimum 800x600 viewport',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      const minSize = Size(800, 600);
      final track = TestFixtures.sampleOnlineTracks.first;
      final harness = await pumpMieeApp(
        tester,
        viewport: minSize,
        isGuest: false,
        authUser: TestFixtures.sampleAuthUser,
        userProfile: TestFixtures.sampleCompletedProfile,
        initialRoute: '/playlists',
        initialQueue: <MusicItem>[track],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: track,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      // 1. Create Playlist dialog (scroll stage if needed on 800x600)
      final createTooltip = find.byTooltip('Create Playlist');
      final createText = find.textContaining('Create');
      if (createTooltip.evaluate().isNotEmpty || createText.evaluate().isNotEmpty) {
        final createBtn = createTooltip.evaluate().isNotEmpty
            ? createTooltip.first
            : createText.first;
        await tester.ensureVisible(createBtn);
        await tester.pump();
        await tester.tap(createBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));
        assertModalFitsViewport(tester, find.byType(Dialog).first, minSize);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pump();
      }

      // 2. Add Music Folder dialog
      await harness.go(tester, '/local-songs');
      await tester.tap(find.text('Add Music Folder'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      assertModalFitsViewport(tester, find.byType(Dialog).first, minSize);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      // 3. Sleep Timer sheet
      final bar = findDesktopPlayerBar(tester);
      final sleepBtn = find.descendant(
        of: bar,
        matching: find.byTooltip('Sleep Timer'),
      );
      expect(sleepBtn, findsOneWidget);
      await tester.tap(sleepBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      assertModalFitsViewport(tester, find.byType(SleepTimerSheet), minSize);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 4. Connect sheet
      final connectBtn = find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (w) =>
              w is IconButton &&
              (w.tooltip?.toLowerCase().contains('connect') == true ||
                  w.tooltip?.toLowerCase().contains('output') == true),
        ),
      );
      expect(connectBtn, findsOneWidget);
      await tester.tap(connectBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      assertModalFitsViewport(tester, find.byType(ConnectSheet), minSize);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 5. Disconnect Session dialog
      final signOutIcon = find.byIcon(Icons.logout_rounded);
      final disconnectTooltip = find.byTooltip('Disconnect Session');
      final signOutTarget = signOutIcon.evaluate().isNotEmpty
          ? signOutIcon.first
          : disconnectTooltip.first;
      await tester.tap(signOutTarget);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      assertModalFitsViewport(tester, find.byType(AlertDialog), minSize);
    });
  });
}
