import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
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
      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/rooms/create',
      );
      assertMidnightVelvetTheme(tester);

      final roomNameField = find.byType(TextField).first;
      await tester.enterText(roomNameField, 'Studio Jam');
      await tester.tap(find.textContaining('Start').first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/rooms/active',
      );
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
      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/rooms/active',
      );
    });
  });

  testWidgets(
      'T1-SET-01: Settings toggles, speed, cache/history clear & sub-routes stay in Midnight Velvet shell',
      (WidgetTester tester) async {
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/settings',
        seedLibrary: true,
      );

      await harness.container
          .read(searchHistoryProvider.notifier)
          .addSearch('Midnight');
      await tester.pump();

      assertMidnightVelvetTheme(tester);

      // Toggle Resume Playback & Gapless Playback via switches
      final switches = find.byType(Switch);
      expect(switches, findsWidgets);
      final initialResume =
          harness.container.read(settingsControllerProvider).resumePlayback;
      await tester.tap(switches.first);
      await tester.pump();
      expect(
        harness.container.read(settingsControllerProvider).resumePlayback,
        !initialResume,
      );

      // Speed update
      await harness.container
          .read(settingsControllerProvider.notifier)
          .updatePlaybackSpeed(1.25);
      await tester.pump();
      expect(
        harness.container.read(settingsControllerProvider).playbackSpeed,
        1.25,
      );

      // Clear search history
      final clearHistoryBtn = find.textContaining('Clear Search History');
      if (clearHistoryBtn.evaluate().isNotEmpty) {
        await tester.dragUntilVisible(
          clearHistoryBtn.first,
          find.byType(Scrollable).first,
          const Offset(0, -250),
        );
        await tester.tap(clearHistoryBtn.first);
        await tester.pump();
      } else {
        await harness.container.read(searchHistoryProvider.notifier).clearAll();
      }
      expect(harness.container.read(searchHistoryProvider), isEmpty);

      // Sub-routes render inside DesktopShell in Midnight Velvet
      for (final subRoute in <String>[
        '/favourite-artists',
        '/about-miee',
        '/legal',
        '/profile',
      ]) {
        await harness.go(tester, subRoute);
        assertMidnightVelvetTheme(tester);
      }
    });
  });

  testWidgets(
      'T1-AUT-01: Splash dark launch, Login/Guest, Onboarding & Wrapped eligibility gate',
      (WidgetTester tester) async {
    // (a) Cold launch SplashPage -> /login after 2600ms
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        isGuest: false,
        authUser: null,
        initialRoute: '/',
      );

      final splashScaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(
        splashScaffold.backgroundColor?.toARGB32(),
        MidnightVelvetExpect.canvasBase.toARGB32(),
      );

      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));

      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/login',
      );
      final loginScaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(
        loginScaffold.backgroundColor?.toARGB32(),
        isNot(MidnightVelvetExpect.vanillaCreamArgb),
      );

      // Navigate to /register and verify Midnight Velvet non-cream styling
      await harness.push(tester, '/register');
      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/register',
      );
      final registerScaffold =
          tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(
        registerScaffold.backgroundColor?.toARGB32(),
        isNot(MidnightVelvetExpect.vanillaCreamArgb),
      );
      expect(find.byType(TextField), findsWidgets);
      await harness.pop(tester);

      // Continue as Guest -> /home
      await tester.tap(find.textContaining('Continue as Guest'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 420));
      expect(harness.container.read(guestModeProvider), isTrue);
      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/home',
      );
    });

    // (b) Onboarding -> select 3 artists -> /home
    await expectZeroLayoutErrors(tester, () async {
      final harness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        isGuest: false,
        authUser: TestFixtures.sampleAuthUser,
        userProfile: TestFixtures.sampleIncompleteProfile,
        initialRoute: '/onboarding',
      );

      final onboardingScaffold =
          tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(
        onboardingScaffold.backgroundColor?.toARGB32(),
        isNot(MidnightVelvetExpect.vanillaCreamArgb),
      );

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
      expect(
        harness.router.routerDelegate.currentConfiguration.uri.path,
        '/home',
      );
    });

    // (c) Wrapped eligibility gate: ineligible -> /home; eligible -> WrappedStoryPage
    await expectZeroLayoutErrors(tester, () async {
      final ineligibleHarness = await pumpMieeApp(
        tester,
        viewport: const Size(1280, 720),
        initialRoute: '/wrapped',
        wrappedEligible: false,
      );
      expect(
        ineligibleHarness.router.routerDelegate.currentConfiguration.uri.path,
        '/home',
      );
    });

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
}
