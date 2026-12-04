import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/features/connect/presentation/connect_sheet.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/desktop/presentation/widgets/session_queue_view.dart';
import 'package:Miee/features/history/domain/listening_event.dart';
import 'package:Miee/features/lyrics/domain/lyrics_model.dart';
import 'package:Miee/features/playlists/presentation/widgets/add_to_playlist_sheet.dart';
import 'package:Miee/features/recommendations/data/recommendation_service.dart';
import 'package:Miee/features/recommendations/domain/daily_mix.dart';
import 'package:Miee/features/rooms/providers/room_providers.dart';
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

      // Assert actionable CTA inside desktop STAGE only (sidebar Search cannot pass this)
      final hasStageCta = findInDesktopStageContaining(tester, 'Add').evaluate().isNotEmpty ||
          findInDesktopStageContaining(tester, 'Search').evaluate().isNotEmpty ||
          findInDesktopStageContaining(tester, 'Browse').evaluate().isNotEmpty ||
          findInDesktopStageContaining(tester, 'Explore').evaluate().isNotEmpty;
      expect(
        hasStageCta,
        isTrue,
        reason: 'Empty Home stage must render an actionable CTA (not rely on sidebar Search).',
      );
    });
  });

  testWidgets('T2-EMP-02a: Search initial empty state with 0 recent searches renders empty copy',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/search',
        seedRecommendations: false,
        customSearchRepo: FakeSearchRepository(recentSearches: const <String>[]),
      );
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(DesktopShell), findsOneWidget);
      expect(
        findInDesktopStageContaining(tester, 'Search Local'),
        findsOneWidget,
      );
      expect(
        findInDesktopStageContaining(tester, 'Type a song'),
        findsOneWidget,
      );
    });
  });

  testWidgets('T2-EMP-02b: Search recent chips & zero-results states',
      (WidgetTester tester) async {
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

      expect(findInDesktopStage(tester, 'Velvet'), findsWidgets);
      expect(findInDesktopStage(tester, 'Nocturne'), findsWidgets);

      final searchField = find.byType(TextField).first;
      await tester.tap(searchField);
      await tester.enterText(searchField, 'zzzxxyy99');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      expect(
        findInDesktopStageContaining(tester, 'No results for'),
        findsOneWidget,
      );
    });
  });

  testWidgets('T2-EMP-03a: Library 0-track empty state shows Add Folder CTA',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/local-songs',
        seedLibrary: false,
      );
      expect(findInDesktopStageContaining(tester, 'Add'), findsWidgets);
    });
  });

  testWidgets(
      'T2-EMP-03b: Library filtered-empty state shows distinct Clear filter CTA',
      (WidgetTester tester) async {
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
      expect(findInDesktopStage(tester, 'Midnight Velvet Prelude'), findsOneWidget);
    });
  });

  testWidgets(
      'T2-EMP-04: Queue/Recent empty & Detail 404/not-found + Retry Midnight Velvet states (ST-04, ST-05)',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        seedPlaylists: true,
        seedHistory: false,
        customLyricsRepo: FakeLyricsRepository(lyrics: LyricsData.empty),
      );

      final bar = findDesktopPlayerBar(tester);
      await tester.tap(
        find.descendant(of: bar, matching: find.byIcon(Icons.queue_music_rounded)),
      );
      await tester.pump();
      final queueView = find.byType(SessionQueueView);
      expect(
        find.descendant(of: queueView, matching: find.textContaining('Queue is empty')),
        findsOneWidget,
      );

      // Recent tab empty state (ST-04)
      await tester.tap(find.descendant(of: queueView, matching: find.text('Recent')));
      await tester.pump();
      expect(
        find.descendant(of: queueView, matching: find.text('No recent tracks')),
        findsOneWidget,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      // Detail 404/not-found Midnight Velvet states + working Back (ST-05)
      for (final missingRoute in <String>[
        '/album/missing_id',
        '/playlist/missing_id',
        '/artist/missing_id',
        '/online-playlist/missing_id',
      ]) {
        await harness.push(tester, missingRoute);
        assertMidnightVelvetTheme(tester);
        expect(
          findInDesktopStageContaining(tester, 'not found').evaluate().isNotEmpty ||
              findInDesktopStageContaining(tester, 'No ').evaluate().isNotEmpty ||
              findInDesktopStageContaining(tester, 'unavailable').evaluate().isNotEmpty,
          isTrue,
          reason: '$missingRoute must show clear not-found/empty Midnight Velvet state.',
        );
        final backIcon = find.byWidgetPredicate(
          (w) =>
              w is Icon &&
              (w.icon == Icons.arrow_back ||
                  w.icon == Icons.arrow_back_rounded ||
                  w.icon == Icons.arrow_back_ios_new_rounded),
        );
        expect(
          backIcon,
          findsWidgets,
          reason: '$missingRoute must provide a Back action.',
        );
        await tester.tap(backIcon.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 420));
      }
    });
  });

  testWidgets('T2-EMP-05: Detail page error & Retry recovery (ST-05)',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final artistRepo = FakeArtistRepository(
        errorMessage: 'Network error fetching artist',
        throwOnceThenRecover: true,
      );
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        customArtistRepo: artistRepo,
      );

      await harness.push(tester, '/artist/art_1');
      assertMidnightVelvetTheme(tester);
      final retryBtn = find.textContaining('Retry');
      expect(
        retryBtn,
        findsOneWidget,
        reason: 'Artist detail error state must expose a Retry button.',
      );
      await tester.tap(retryBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(findInDesktopStage(tester, 'Velvet Ensemble'), findsWidgets);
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

  testWidgets('T2-LOD-02: Queue Recent tab loading & error states (ST-04)',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final historyRepo = FakeListeningHistoryRepository(
        events: const <ListeningEvent>[],
        errorMessage: 'History load error',
      );
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        customHistoryRepo: historyRepo,
      );

      final bar = findDesktopPlayerBar(tester);
      await tester.tap(
        find.descendant(of: bar, matching: find.byIcon(Icons.queue_music_rounded)),
      );
      await tester.pump();
      final queueView = find.byType(SessionQueueView);
      await tester.tap(find.descendant(of: queueView, matching: find.text('Recent')));
      await tester.pump();
      expect(
        find.descendant(of: queueView, matching: find.text('No recent tracks')),
        findsOneWidget,
      );
      assertMidnightVelvetTheme(tester);
    });
  });

  testWidgets(
      'T2-ERR-01: Search error & Retry recovery',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final searchRepo = FakeSearchRepository(
        shouldThrowError: true,
        throwOnceThenRecover: true,
      );
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/search',
        customSearchRepo: searchRepo,
      );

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
      expect(findInDesktopStage(tester, 'Midnight Echo'), findsWidgets);
    });
  });

  testWidgets(
      'T2-ERR-03: Invalid folder dialog & Playback error SnackBar above PlayerBar (ST-06)',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/local-songs',
        initialQueue: <MusicItem>[TestFixtures.sampleOnlineTracks.first],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: TestFixtures.sampleOnlineTracks.first,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      // (a) Invalid folder keeps Add Music Folder dialog open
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

      // (b) Playback error SnackBar MUST render above DesktopPlayerBar with Dismiss/Retry (no silent if-skip)
      harness.playerController.emitError('Stream unavailable');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      final snackFinder = find.byType(SnackBar);
      expect(
        snackFinder,
        findsOneWidget,
        reason: 'Playback error must surface a visible SnackBar on desktop (ST-06).',
      );
      expect(
        find.descendant(
          of: snackFinder,
          matching: find.textContaining('Stream unavailable'),
        ),
        findsOneWidget,
      );
      final barRect = tester.getRect(findDesktopPlayerBar(tester));
      final snackRect = tester.getRect(snackFinder.first);
      expect(snackRect.bottom, lessThanOrEqualTo(barRect.top + 0.5));

      final snackAction = find.descendant(
        of: snackFinder,
        matching: find.byType(SnackBarAction),
      );
      expect(
        snackAction,
        findsOneWidget,
        reason: 'Playback error SnackBar must provide a working Dismiss/Retry action (ST-06).',
      );
      await tester.tap(snackAction);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    });
  });

  testWidgets('T2-ERR-02: Invalid login credentials error feedback (ST-06)',
      (WidgetTester tester) async {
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

      // (b) Resume playback & focus Search TextField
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
        isGuest: false,
        authUser: TestFixtures.sampleAuthUser,
        userProfile: TestFixtures.sampleCompletedProfile,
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
        '/rooms/create',
        '/rooms/join',
        '/albums',
        '/artists',
        '/genres',
        '/genre/pop',
        '/profile',
        '/favourite-artists',
        '/about-miee',
        '/legal',
        '/album/alb_1',
        '/artist/art_1',
        '/playlist/pl_1',
        '/online-playlist/op_1',
      ];

      for (final route in routes) {
        await harness.go(tester, route);
        assertMidnightVelvetTheme(tester);
        assertOneToOneArtworkFrames(tester, find.byType(DesktopShell));
      }

      // Also verify /rooms/active with an active room
      await harness.container
          .read(roomControllerProvider.notifier)
          .createRoom(name: 'Theme Check Room');
      await harness.go(tester, '/rooms/active');
      assertMidnightVelvetTheme(tester);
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
      'T2-MOD-01: All dialogs, sheets & drawers fit inside minimum 800x600 viewport (RS-05)',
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
        seedPlaylists: true,
        initialQueue: <MusicItem>[track],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: track,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      // 1. Create Playlist dialog MUST be reachable from /playlists at 800x600 (no silent if-skip)
      final createTooltip = find.byTooltip('Create Playlist');
      final createText = findInDesktopStageContaining(tester, 'Create');
      expect(
        createTooltip.evaluate().isNotEmpty || createText.evaluate().isNotEmpty,
        isTrue,
        reason: 'Create Playlist trigger must be accessible on /playlists at 800x600.',
      );
      final createBtn = createTooltip.evaluate().isNotEmpty
          ? createTooltip.first
          : createText.first;
      await tester.ensureVisible(createBtn);
      await tester.pump();
      await tester.tap(createBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      assertModalFitsViewport(tester, find.byType(Dialog).first, minSize);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 2. Add to Playlist sheet at 800x600
      final ctx = tester.element(find.byType(DesktopShell));
      showAddToPlaylistSheet(ctx, track);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      assertModalFitsViewport(tester, find.byType(BottomSheet).first, minSize);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // 3. Add Music Folder dialog
      await harness.go(tester, '/local-songs');
      await tester.tap(find.text('Add Music Folder'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      assertModalFitsViewport(tester, find.byType(Dialog).first, minSize);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      // 4. Sleep Timer sheet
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
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // 5. Connect sheet (match via Tooltip)
      final connectBtn = findConnectButton(tester, within: bar);
      expect(connectBtn, findsOneWidget);
      await tester.tap(connectBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      assertModalFitsViewport(tester, find.byType(ConnectSheet), minSize);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // 6. Queue / Lyrics drawer on /now-playing at 800x600
      await harness.go(tester, '/now-playing');
      await tester.tap(
        find.descendant(of: bar, matching: find.byIcon(Icons.queue_music_rounded)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      assertModalFitsViewport(tester, find.byType(SessionQueueView), minSize);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      // 7. Disconnect Session dialog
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
