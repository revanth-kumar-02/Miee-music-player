import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/connect/presentation/connect_sheet.dart';
import 'package:Miee/features/desktop/presentation/desktop_shell.dart';
import 'package:Miee/features/desktop/presentation/widgets/session_queue_view.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/sleep_timer/presentation/sleep_timer_sheet.dart';
import 'package:Miee/features/sleep_timer/providers/sleep_timer_provider.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/widgets/desktop_waveform_scrubber.dart';

import 'helpers/app_harness.dart';
import 'helpers/fixtures.dart';
import 'helpers/opaque_assertions.dart';
import 'helpers/test_env.dart';

void main() {
  testWidgets(
      'T1-SHL-01: DesktopShell 7 primary routes, footer, active highlight, guest Sign In & URI sync',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
      );

      final sidebar = findDesktopSidebar(tester);
      expect(sidebar, findsOneWidget);
      expect(find.byTooltip('System Info & Diagnostics'), findsNothing);
      expect(find.text('System Info & Diagnostics'), findsNothing);

      final destinations = <({
        Finder Function() finder,
        String activeLabel,
        String expectedPath,
      })>[
        (
          finder: () => find.descendant(of: sidebar, matching: find.text('Search')),
          activeLabel: 'Search',
          expectedPath: '/search',
        ),
        (
          finder: () => find.descendant(of: sidebar, matching: find.text('Library')),
          activeLabel: 'Library',
          expectedPath: '/local-songs',
        ),
        (
          finder: () =>
              find.descendant(of: sidebar, matching: find.text('Playlists & Mixes')),
          activeLabel: 'Playlists & Mixes',
          expectedPath: '/playlists',
        ),
        (
          finder: () =>
              find.descendant(of: sidebar, matching: find.text('Favorites')),
          activeLabel: 'Favorites',
          expectedPath: '/liked-songs',
        ),
        (
          finder: () => find.descendant(of: sidebar, matching: find.text('History')),
          activeLabel: 'History',
          expectedPath: '/history',
        ),
        (
          finder: () =>
              find.descendant(of: sidebar, matching: find.text('Listen Together')),
          activeLabel: 'Listen Together',
          expectedPath: '/rooms',
        ),
        (
          finder: () =>
              find.descendant(of: sidebar, matching: find.text('Listen Now')),
          activeLabel: 'Listen Now',
          expectedPath: '/home',
        ),
        (
          finder: () => find.descendant(
            of: sidebar,
            matching: find.textContaining('Profile'),
          ),
          activeLabel: 'Guest Profile',
          expectedPath: '/profile',
        ),
        (
          finder: () =>
              find.descendant(of: sidebar, matching: find.text('Settings')),
          activeLabel: 'Settings',
          expectedPath: '/settings',
        ),
      ];

      for (final dest in destinations) {
        final target = dest.finder();
        expect(
          target,
          findsOneWidget,
          reason:
              'Expected sidebar destination "${dest.activeLabel}" to be visible.',
        );
        await tester.tap(target);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 420));

        expect(harness.currentPath, dest.expectedPath);
        expect(find.byType(DesktopShell), findsOneWidget);
        assertSidebarActiveItem(tester, sidebar, dest.activeLabel);
      }

      // Guest Sign In sidebar action exits guest mode and routes to /login
      final signInBtn = find.descendant(
        of: sidebar,
        matching: find.text('Sign In'),
      );
      expect(signInBtn, findsOneWidget);
      await tester.tap(signInBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.container.read(guestModeProvider), isFalse);
      expect(harness.currentPath, '/login');
    });
  });

  testWidgets(
      'T1-SHL-02: Pinned playlists highlight, deep detail routes & UI Back navigation inside shell',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1440, 900),
        initialRoute: '/home',
        seedPlaylists: true,
      );

      final sidebar = findDesktopSidebar(tester);
      final pinned = find.descendant(
        of: sidebar,
        matching: find.text('Evening Pressings'),
      );
      expect(pinned, findsOneWidget);
      await tester.tap(pinned);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(harness.currentPath, '/playlist/pl_1');
      expect(find.byType(DesktopShell), findsOneWidget);
      assertSidebarActiveItem(tester, sidebar, 'Evening Pressings');

      final detailRoutes = <({String route, String expectedSidebarSection})>[
        (route: '/album/alb_1', expectedSidebarSection: 'Library'),
        (route: '/artist/art_1', expectedSidebarSection: 'Library'),
        (
          route: '/online-playlist/op_1',
          expectedSidebarSection: 'Playlists & Mixes',
        ),
        (route: '/favourite-artists', expectedSidebarSection: 'Settings'),
        (route: '/about-miee', expectedSidebarSection: 'Settings'),
        (route: '/legal', expectedSidebarSection: 'Settings'),
      ];

      for (final entry in detailRoutes) {
        await harness.push(tester, entry.route);
        expect(harness.currentPath, entry.route);
        expect(
          find.byType(DesktopShell),
          findsOneWidget,
          reason: 'Route ${entry.route} must render inside DesktopShell.',
        );
        assertSidebarActiveItem(tester, sidebar, entry.expectedSidebarSection);

        // Verify UI back button exists and navigates back cleanly
        final backBtn = find.byWidgetPredicate(
          (w) =>
              w is Icon &&
              (w.icon == Icons.arrow_back ||
                  w.icon == Icons.arrow_back_rounded ||
                  w.icon == Icons.arrow_back_ios_new_rounded),
        );
        expect(
          backBtn,
          findsWidgets,
          reason: 'Detail route ${entry.route} must provide a UI back button.',
        );
        await tester.tap(backBtn.first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 420));
        expect(
          harness.currentPath,
          '/playlist/pl_1',
          reason: 'UI back button on ${entry.route} must return to /playlist/pl_1.',
        );
      }
    });
  });

  testWidgets('T1-SHL-03: Disconnect Session Cancel vs Confirm sign-out flow', (
    WidgetTester tester,
  ) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        isGuest: false,
        authUser: TestFixtures.sampleAuthUser,
        userProfile: TestFixtures.sampleCompletedProfile,
        initialRoute: '/home',
        initialQueue: <MusicItem>[TestFixtures.sampleOnlineTracks.first],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: TestFixtures.sampleOnlineTracks.first,
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      final sidebar = findDesktopSidebar(tester);
      final signOutBtn = find.descendant(
        of: sidebar,
        matching: find.text('Sign Out'),
      );
      expect(signOutBtn, findsOneWidget);

      await tester.tap(signOutBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Cancel'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(harness.currentPath, '/home');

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
      expect(confirmBtn, findsWidgets);
      await tester.tap(confirmBtn.last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.idle,
      );
      expect(harness.container.read(guestModeProvider), isFalse);
      expect(harness.currentPath, '/login');
    });
  });

  testWidgets(
      'T1-PLY-01: Bottom player bar transport, repeat, shuffle, favorite, volume slider & seek',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final queueTracks = <MusicItem>[
        TestFixtures.sampleOnlineTracks[0],
        TestFixtures.sampleOnlineTracks[1],
      ];
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        initialQueue: queueTracks,
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: queueTracks.first,
          duration: const Duration(minutes: 3, seconds: 20),
          position: const Duration(seconds: 40),
        ),
      );

      final bar = findDesktopPlayerBar(tester);

      // Verify formatted timecodes
      expect(find.descendant(of: bar, matching: find.text('0:40')), findsOneWidget);
      expect(find.descendant(of: bar, matching: find.text('3:20')), findsOneWidget);

      // 1. Pause & Play
      final pauseBtn = find.descendant(
        of: bar,
        matching: find.byIcon(Icons.pause_rounded),
      );
      expect(pauseBtn, findsOneWidget);
      await tester.tap(pauseBtn);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.paused,
      );

      final playBtn = find.descendant(
        of: bar,
        matching: find.byIcon(Icons.play_arrow_rounded),
      );
      await tester.tap(playBtn);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.playing,
      );

      // 2. Next & Previous
      await tester.tap(
        find.descendant(of: bar, matching: find.byIcon(Icons.skip_next_rounded)),
      );
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).currentTrack?.id,
        queueTracks[1].id,
      );

      await tester.tap(
        find.descendant(
          of: bar,
          matching: find.byIcon(Icons.skip_previous_rounded),
        ),
      );
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).currentTrack?.id,
        queueTracks[0].id,
      );

      // 3. Shuffle toggle
      await tester.tap(
        find.descendant(of: bar, matching: find.byIcon(Icons.shuffle_rounded)),
      );
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).isShuffleEnabled,
        isTrue,
      );

      // 4. Repeat cycle: off -> all -> one -> off
      final repeatBtn = find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Icon &&
              (w.icon == Icons.repeat_rounded ||
                  w.icon == Icons.repeat_one_rounded),
        ),
      );
      expect(repeatBtn, findsOneWidget);
      await tester.tap(repeatBtn);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).repeatMode,
        RepeatMode.all,
      );
      await tester.tap(repeatBtn);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).repeatMode,
        RepeatMode.one,
      );
      await tester.tap(repeatBtn);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).repeatMode,
        RepeatMode.off,
      );

      // 5. Favorite Heart toggle
      final heartBtn = find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Icon &&
              (w.icon == Icons.favorite_border_rounded ||
                  w.icon == Icons.favorite_rounded),
        ),
      );
      expect(heartBtn, findsOneWidget);
      await tester.tap(heartBtn);
      await tester.pump();
      expect(harness.container.read(favoritesProvider), isNotEmpty);

      // 6. Mute -> Unmute -> Volume Slider interaction
      final volumeBtn = find.descendant(
        of: bar,
        matching: find.byWidgetPredicate(
          (w) =>
              w is Icon &&
              (w.icon == Icons.volume_up_rounded ||
                  w.icon == Icons.volume_down_rounded ||
                  w.icon == Icons.volume_mute_rounded ||
                  w.icon == Icons.volume_off_rounded),
        ),
      );
      expect(volumeBtn, findsOneWidget);
      await tester.tap(volumeBtn);
      await tester.pump();
      expect(harness.container.read(playerControllerProvider).volume, 0.0);

      await tester.tap(volumeBtn);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).volume,
        greaterThan(0.0),
      );

      final volumeSlider = find.descendant(
        of: bar,
        matching: find.byType(Slider),
      );
      expect(volumeSlider, findsOneWidget);
      final sliderRect = tester.getRect(volumeSlider);
      await tester.tapAt(
        Offset(sliderRect.left + sliderRect.width * 0.3, sliderRect.center.dy),
      );
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).volume,
        inInclusiveRange(0.1, 0.6),
      );

      // 7. Scrubber tap near 50% (require DiscreteWaveformScrubber directly)
      final scrubber = find.descendant(
        of: bar,
        matching: find.byType(DiscreteWaveformScrubber),
      );
      expect(scrubber, findsOneWidget);
      final rect = tester.getRect(scrubber);
      await tester.tapAt(rect.center);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).position.inSeconds,
        greaterThan(60),
      );
    });
  });

  testWidgets(
      'T1-PLY-02: Bottom bar opens Now Playing, Queue, Sleep Timer & ConnectSheet',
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
          duration: const Duration(minutes: 3, seconds: 20),
        ),
      );

      final bar = findDesktopPlayerBar(tester);

      // Sleep Timer button opens SleepTimerSheet
      final sleepBtn = find.descendant(
        of: bar,
        matching: find.byTooltip('Sleep Timer'),
      );
      expect(sleepBtn, findsOneWidget);
      await tester.tap(sleepBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(SleepTimerSheet), findsOneWidget);

      await tester.tap(find.text('15 min'));
      await tester.pump();
      expect(harness.container.read(sleepTimerProvider).isActive, isTrue);

      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Connect / Audio Output button opens ConnectSheet (not fake StudioAudioOutputModal)
      final connectBtn = findConnectButton(tester, within: bar);
      expect(connectBtn, findsOneWidget);
      await tester.tap(connectBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ConnectSheet), findsOneWidget);
      expect(find.textContaining('DAC'), findsNothing);

      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      // Queue toggle opens right Queue drawer
      final queueBtn = find.descendant(
        of: bar,
        matching: find.byIcon(Icons.queue_music_rounded),
      );
      expect(queueBtn, findsOneWidget);
      await tester.tap(queueBtn);
      await tester.pump();
      expect(find.textContaining('Up Next'), findsWidgets);

      // Tapping track title in bar navigates to /now-playing inside DesktopShell
      await tester.tap(
        find.descendant(of: bar, matching: find.text(track.displayTitle)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, '/now-playing');
      expect(find.byType(DesktopShell), findsOneWidget);
    });
  });

  testWidgets(
      'T1-NP-01: Now Playing 2-pane stage, transport, waveform seek, synced lyrics, artist nav & <1080 toggle',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final track = TestFixtures.sampleOnlineTracks.first;
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/now-playing',
        initialQueue: <MusicItem>[track, TestFixtures.sampleOnlineTracks[1]],
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: track,
          duration: const Duration(minutes: 3, seconds: 20),
          position: const Duration(seconds: 16),
        ),
      );

      // Zero Studio Lighting Tuner / RGB halos
      expect(find.textContaining('Lighting'), findsNothing);
      expect(find.textContaining('Tuner'), findsNothing);

      // Synced lyrics visible on >=1080 2-pane stage
      expect(
        find.text('First velvet note in the quiet room'),
        findsOneWidget,
      );
      expect(
        find.text('Needle settles on the spinning sleeve'),
        findsOneWidget,
      );

      // Stage transport & waveform seek inside Now Playing (excluding bottom bar)
      final barElems = findDesktopPlayerBar(tester).evaluate().toSet();
      Finder stageOnly(Finder base) {
        return find.byElementPredicate((elem) {
          if (!base.evaluate().contains(elem)) return false;
          var insideBar = false;
          elem.visitAncestorElements((ancestor) {
            if (barElems.contains(ancestor)) {
              insideBar = true;
              return false;
            }
            return true;
          });
          return !insideBar;
        });
      }

      final stageScrubber = stageOnly(find.byType(DiscreteWaveformScrubber));
      expect(stageScrubber, findsOneWidget);
      await tester.tapAt(tester.getRect(stageScrubber).center);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).position.inSeconds,
        greaterThan(60),
      );

      final stagePause = stageOnly(find.byIcon(Icons.pause_rounded));
      expect(stagePause, findsOneWidget);
      await tester.tap(stagePause.first);
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).status,
        PlaybackStatus.paused,
      );

      // Switch to Up Next tab
      await tester.tap(find.text('Up Next'));
      await tester.pump();
      expect(find.text('Garnet Horizon'), findsWidgets);

      // Artist tap navigates to artist detail
      await tester.tap(find.text(track.artist).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, startsWith('/artist/'));

      await harness.pop(tester);

      // Narrow <1080px single-pane segmented toggle
      setViewport(tester, const Size(960, 700));
      await tester.pump();
      await tester.tap(find.text('Lyrics'));
      await tester.pump();
      expect(
        find.text('First velvet note in the quiet room'),
        findsOneWidget,
      );
    });
  });

  testWidgets(
      'T1-QUE-01: Queue drawer tabs (Up Next/Recent/Lyrics), LOCAL/STREAM tags, UI reorder, remove, clear & Esc',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final queueTracks = <MusicItem>[
        TestFixtures.sampleLocalSongs.first,
        TestFixtures.sampleOnlineTracks[0],
        TestFixtures.sampleOnlineTracks[1],
      ];
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
        seedRecommendations: false,
        seedDailyMixes: false,
        seedHistory: true,
        initialQueue: queueTracks,
        initialPlayback: PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: queueTracks.first,
          duration: const Duration(minutes: 3, seconds: 20),
          position: const Duration(seconds: 16),
        ),
      );

      final bar = findDesktopPlayerBar(tester);
      await tester.tap(
        find.descendant(of: bar, matching: find.byIcon(Icons.queue_music_rounded)),
      );
      await tester.pump();

      final queueView = find.byType(SessionQueueView);
      expect(queueView, findsOneWidget);

      // Honest LOCAL / STREAM tags; zero fake bitrates
      expect(
        find.descendant(of: queueView, matching: find.text('LOCAL')),
        findsWidgets,
      );
      expect(
        find.descendant(of: queueView, matching: find.text('STREAM')),
        findsWidgets,
      );
      expect(find.textContaining('24/96'), findsNothing);
      expect(find.textContaining('AAC 160K'), findsNothing);

      // Check Recent tab scoped strictly to SessionQueueView
      await tester.tap(
        find.descendant(of: queueView, matching: find.text('Recent')),
      );
      await tester.pump();
      expect(
        find.descendant(of: queueView, matching: find.text('Midnight Echo')),
        findsWidgets,
      );

      // Check Lyrics tab scoped strictly to SessionQueueView
      await tester.tap(
        find.descendant(of: queueView, matching: find.text('Lyrics')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        find.descendant(
          of: queueView,
          matching: find.text('First velvet note in the quiet room'),
        ),
        findsOneWidget,
      );

      // Return to Up Next tab
      await tester.tap(
        find.descendant(of: queueView, matching: find.textContaining('Up Next')),
      );
      await tester.pump();

      // Tap track 2 inside SessionQueueView to jump playback
      await tester.tap(
        find.descendant(of: queueView, matching: find.text('Midnight Echo')).first,
      );
      await tester.pump();
      expect(
        harness.container.read(playerControllerProvider).currentTrack?.id,
        queueTracks[1].id,
      );

      // UI drag-reorder via ReorderableDragStartListener (item 2 -> index 1)
      final dragHandles = find.descendant(
        of: queueView,
        matching: find.byType(ReorderableDragStartListener),
      );
      expect(dragHandles, findsNWidgets(3));
      final handle2Rect = tester.getRect(dragHandles.at(2));
      final handle1Rect = tester.getRect(dragHandles.at(1));
      await tester.drag(
        dragHandles.at(2),
        Offset(0, handle1Rect.center.dy - handle2Rect.center.dy - 10),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(harness.queueManager.queue[1].id, queueTracks[2].id);

      // UI Remove from Queue button tap
      final removeBtns = find.descendant(
        of: queueView,
        matching: find.byTooltip('Remove from Queue'),
      );
      expect(removeBtns, findsNWidgets(3));
      await tester.tap(removeBtns.last);
      await tester.pump();
      expect(harness.queueManager.queue.length, 2);

      // Clear queue + Esc
      final clearBtn = find.descendant(
        of: queueView,
        matching: find.byTooltip('Clear Queue'),
      );
      expect(clearBtn, findsOneWidget);
      await tester.tap(clearBtn);
      await tester.pump();
      expect(harness.queueManager.queue, isEmpty);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byTooltip('Clear Queue'), findsNothing);
    });
  });
}
