import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/music_drop/data/music_drop_native_bridge.dart';
import 'package:Miee/features/music_drop/providers/music_drop_providers.dart';
import 'package:Miee/features/rooms/providers/room_providers.dart';
import 'package:Miee/features/settings/presentation/settings_controller.dart';
import 'package:Miee/features/wrapped/presentation/wrapped_story_page.dart';

import 'helpers/app_harness.dart';
import 'helpers/fixtures.dart';
import 'helpers/opaque_assertions.dart';
import 'helpers/test_env.dart';

void main() {
  testWidgets(
      'T1-ROM-01: Listen Together rooms render Midnight Velvet inside DesktopShell & create/join/chat/leave',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        isGuest: false,
        authUser: TestFixtures.sampleAuthUser,
        userProfile: TestFixtures.sampleCompletedProfile,
        initialRoute: '/rooms',
      );

      assertMidnightVelvetTheme(tester);

      // Navigate to Create Room
      await tester.tap(find.textContaining('Create').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, '/rooms/create');
      assertMidnightVelvetTheme(tester);

      final roomNameField = find.byType(TextField).first;
      await tester.enterText(roomNameField, 'Studio Jam');
      await tester.tap(find.textContaining('Start').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(harness.currentPath, '/rooms/active');
      expect(
        harness.container.read(roomControllerProvider).activeRoom?.name,
        'Studio Jam',
      );

      // Send chat message
      final chatField = find.byType(TextField).first;
      await tester.enterText(chatField, 'Hello Velvet');
      await tester.testTextInput.receiveAction(TextInputAction.send);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Hello Velvet'), findsWidgets);

      // Leave room & test Join Room
      await harness.container.read(roomControllerProvider.notifier).leaveRoom();
      await harness.go(tester, '/rooms/join');
      assertMidnightVelvetTheme(tester);

      final codeField = find.byType(TextField).first;
      await tester.enterText(codeField, 'VELVET');
      await tester.tap(find.textContaining('Join').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.currentPath, '/rooms/active');
    });
  });

  testWidgets(
      'T1-SET-01: Settings UI switches, speed dropdown, Rescan, Clear Cache/History, restart persistence & sub-routes',
      (WidgetTester tester) async {
    final persistentDir = Directory.systemTemp.createTempSync('miee_set_persist_');
    addTearDown(() {
      try {
        if (persistentDir.existsSync()) {
          persistentDir.deleteSync(recursive: true);
        }
      } catch (_) {}
    });

    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/settings',
        persistentTempDir: persistentDir,
        seedLibrary: true,
      );

      await harness.container
          .read(searchHistoryProvider.notifier)
          .addSearch('Midnight');
      await tester.pump();

      assertMidnightVelvetTheme(tester);

      // 1. Toggle switches via UI
      final switches = find.byType(Switch);
      expect(switches, findsNWidgets(3));
      final initialResume =
          harness.container.read(settingsControllerProvider).resumePlayback;
      final initialGapless =
          harness.container.read(settingsControllerProvider).gaplessPlayback;
      await tester.tap(switches.at(0));
      await tester.tap(switches.at(1));
      await tester.pump();
      expect(
        harness.container.read(settingsControllerProvider).resumePlayback,
        !initialResume,
      );
      expect(
        harness.container.read(settingsControllerProvider).gaplessPlayback,
        !initialGapless,
      );

      // 2. Speed DropdownButton UI interaction
      final speedDropdown = find.byType(DropdownButton<double>);
      expect(speedDropdown, findsOneWidget);
      await tester.tap(speedDropdown);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text('1.25x').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        harness.container.read(settingsControllerProvider).playbackSpeed,
        1.25,
      );

      // 3. Rescan Now UI button
      final stageScrollable = findDesktopStageScrollable(tester);
      final rescanBtn = find.text('Rescan Now');
      expect(rescanBtn, findsOneWidget);
      await tester.dragUntilVisible(
        rescanBtn,
        stageScrollable,
        const Offset(0, -200),
      );
      final beforeScan = harness.mediaRepository.scanCount;
      await tester.tap(rescanBtn);
      await tester.pump(const Duration(milliseconds: 150));
      expect(harness.mediaRepository.scanCount, greaterThan(beforeScan));

      // 4. Clear Artwork Cache & Clear Search History UI buttons (no .notifier fallback)
      final clearButtons = findInDesktopStage(tester, 'Clear');
      expect(clearButtons, findsNWidgets(2));

      await tester.dragUntilVisible(
        clearButtons.at(0),
        stageScrollable,
        const Offset(0, -200),
      );
      await tester.tap(clearButtons.at(0));
      await tester.pump(const Duration(milliseconds: 150));
      expect(find.textContaining('Artwork cache cleared'), findsOneWidget);

      await tester.dragUntilVisible(
        clearButtons.at(1),
        stageScrollable,
        const Offset(0, -200),
      );
      await tester.tap(clearButtons.at(1));
      await tester.pump(const Duration(milliseconds: 150));
      expect(harness.container.read(searchHistoryProvider), isEmpty);
      expect(find.textContaining('0 saved queries'), findsOneWidget);

      // 5. Sub-routes render inside DesktopShell in Midnight Velvet
      for (final subRoute in <String>[
        '/favourite-artists',
        '/about-miee',
        '/legal',
        '/profile',
      ]) {
        await harness.go(tester, subRoute);
        assertMidnightVelvetTheme(tester);
      }

      // 6. Verify Settings persist across simulated app restart (FN-10)
      await closeMieeAppForRestart(tester);
      final restarted = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/settings',
        persistentTempDir: persistentDir,
        seedLibrary: true,
      );
      expect(
        restarted.container.read(settingsControllerProvider).resumePlayback,
        !initialResume,
      );
      expect(
        restarted.container.read(settingsControllerProvider).gaplessPlayback,
        !initialGapless,
      );
      expect(
        restarted.container.read(settingsControllerProvider).playbackSpeed,
        1.25,
      );
      expect(restarted.container.read(searchHistoryProvider), isEmpty);
    });
  });

  testWidgets(
      'T1-AUT-01: Splash dark launch, Login & Register Midnight Velvet theme & Guest entry',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        isGuest: false,
        authUser: null,
        initialRoute: '/',
      );

      assertAuthOrOnboardingDarkTheme(tester);

      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(harness.currentPath, '/login');
      assertAuthOrOnboardingDarkTheme(tester);

      // Navigate to /register and verify Midnight Velvet dark styling
      await harness.push(tester, '/register');
      expect(harness.currentPath, '/register');
      assertAuthOrOnboardingDarkTheme(tester);
      expect(find.byType(TextField), findsWidgets);
      await harness.pop(tester);

      // Continue as Guest -> /home
      await tester.tap(find.textContaining('Continue as Guest'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.container.read(guestModeProvider), isTrue);
      expect(harness.currentPath, '/home');
    });
  });

  testWidgets(
      'T1-AUT-02: Onboarding Midnight Velvet dark theme & 3-artist selection flow',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        isGuest: false,
        authUser: TestFixtures.sampleAuthUser,
        userProfile: TestFixtures.sampleIncompleteProfile,
        initialRoute: '/onboarding',
      );

      assertAuthOrOnboardingDarkTheme(tester);

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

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
    });
  });

  testWidgets('T1-AUT-03: Wrapped eligibility gate redirects ineligible user to /home',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final ineligibleHarness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/wrapped',
        wrappedEligible: false,
      );
      expect(ineligibleHarness.currentPath, '/home');
    });
  });

  testWidgets('T1-AUT-04: Wrapped eligible user opens WrappedStoryPage',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/wrapped',
        wrappedEligible: true,
      );
      expect(find.byType(WrappedStoryPage), findsOneWidget);
    });
  });

  testWidgets(
      'T1-DRP-01: Feature #16 Music Drop gracefully reports unsupported on Desktop without crashing',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        platform: TargetPlatform.windows,
        viewport: const Size(1280, 720),
        initialRoute: '/home',
      );

      final bridge = MusicDropNativeBridge();
      expect(await bridge.isSupported(), isFalse);
      final perms = await bridge.checkPermissions();
      expect(perms['granted'], isFalse);
      expect(perms['missing'], contains('unsupported_platform'));

      // Reading controller on Windows must settle cleanly with isSupported == false
      final dropState = harness.container.read(musicDropControllerProvider);
      expect(dropState.isSupported, isFalse);

      // Attempting unknown/Android-only /music-drop route on desktop must not crash
      await harness.go(tester, '/music-drop');
      expect(tester.takeException(), isNull);
    });
  });
}
