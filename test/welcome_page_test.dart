import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hive/hive.dart';

import 'package:Miee/app/router/app_router.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/features/auth/domain/auth_user.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/profile/providers/profile_providers.dart';
import 'package:Miee/features/splash/presentation/splash_page.dart';
import 'package:Miee/features/welcome/presentation/welcome_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const expectedCobalt = Color(0xFF214ED6);

  Future<ProviderContainer> pumpRoutedApp(
    WidgetTester tester, {
    Size viewport = const Size(412, 915),
    String initialLocation = '/',
    bool isGuest = false,
    bool hasSeenWelcome = false,
    AuthUser? authUser,
    UserProfileState? profileState,
  }) async {
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final routerProvider = Provider<GoRouter>((ref) {
      final notifier = ref.watch(appRouterNotifierProvider);
      final router = GoRouter(
        initialLocation: initialLocation,
        refreshListenable: notifier,
        redirect: notifier.redirect,
        routes: [
          GoRoute(path: '/', builder: (_, __) => const SplashPage()),
          GoRoute(path: '/welcome', builder: (_, __) => const WelcomePage()),
          GoRoute(
            path: '/register',
            builder: (_, __) => const Scaffold(body: Text('REGISTER_SCREEN')),
          ),
          GoRoute(
            path: '/login',
            builder: (_, __) => const Scaffold(body: Text('LOGIN_SCREEN')),
          ),
          GoRoute(
            path: '/home',
            builder: (_, __) => const Scaffold(body: Text('HOME_SCREEN')),
          ),
          GoRoute(
            path: '/onboarding',
            builder: (_, __) =>
                const Scaffold(body: Text('ONBOARDING_SCREEN')),
          ),
        ],
      );
      ref.onDispose(router.dispose);
      return router;
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          guestModeProvider.overrideWith((ref) => isGuest),
          hasSeenWelcomeProvider.overrideWith(
            () => _FakeHasSeenWelcomeNotifier(hasSeenWelcome),
          ),
          authStateChangesProvider.overrideWith((ref) => Stream.value(authUser)),
          currentAuthUserProvider.overrideWith((ref) => authUser),
          userProfileNotifierProvider.overrideWith(
            (ref) => _FakeUserProfileNotifier(
              profileState ?? const UserProfileState(),
            ),
          ),
        ],
        child: Consumer(
          builder: (context, ref, _) {
            return MaterialApp.router(routerConfig: ref.watch(routerProvider));
          },
        ),
      ),
    );
    await tester.pump();
    return ProviderScope.containerOf(tester.element(find.byType(MaterialApp)));
  }

  group('WelcomePage & Routing Widget Tests', () {
    testWidgets(
        'First-launch flow routes / -> /welcome with approved UI and navigates to /register',
        (WidgetTester tester) async {
      final container =
          await pumpRoutedApp(tester, viewport: const Size(412, 915));

      // Wait for SplashPage 2500ms timer and WelcomePage entrance animation.
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump(const Duration(milliseconds: 700));

      expect(find.byType(WelcomePage), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Exact copy assertions.
      expect(find.text('Miee'), findsOneWidget);
      expect(
        find.text('A simple, personal and\ndistraction-free music experience.'),
        findsOneWidget,
      );
      expect(find.text('Get Started'), findsOneWidget);
      expect(find.byIcon(Icons.arrow_forward_rounded), findsOneWidget);
      expect(find.text('Log in'), findsNothing);
      expect(find.text('Skip'), findsNothing);

      // Two-line headline with #214ED6 highlight on "Music,".
      final headlineRichText = tester.widget<RichText>(
        find.byWidgetPredicate(
          (w) =>
              w is RichText &&
              w.text.toPlainText() == 'Your Music,\nYour Space.',
        ),
      );
      final children = (headlineRichText.text as TextSpan).children!;
      expect(children.length, 3);
      expect((children[1] as TextSpan).text, 'Music,\n');
      expect((children[1] as TextSpan).style?.color, expectedCobalt);

      // Photographic background image using BoxFit.cover.
      final bgImage = tester.widget<Image>(find.byType(Image).first);
      expect(bgImage.fit, BoxFit.cover);
      expect(
        (bgImage.image as AssetImage).assetName,
        'assets/images/welcome_sunset_bg.jpg',
      );

      // CTA pill uses exact #214ED6.
      final ctaMaterial = tester.widget<Material>(
        find
            .ancestor(
              of: find.text('Get Started'),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(ctaMaterial.color, expectedCobalt);

      // Tap CTA -> marks welcome seen and routes to /register.
      await tester.tap(find.text('Get Started'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(container.read(hasSeenWelcomeProvider), isTrue);
      expect(find.text('REGISTER_SCREEN'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'WelcomePage fits 360x640 short Android viewport with visible CTA and no overflow',
        (WidgetTester tester) async {
      await pumpRoutedApp(
        tester,
        viewport: const Size(360, 640),
        initialLocation: '/welcome',
      );
      await tester.pump(const Duration(milliseconds: 700));

      expect(find.byType(WelcomePage), findsOneWidget);
      expect(tester.takeException(), isNull);

      final ctaRect = tester.getRect(find.text('Get Started'));
      expect(ctaRect.top, greaterThanOrEqualTo(0));
      expect(ctaRect.bottom, lessThanOrEqualTo(640));
    });

    testWidgets(
        'Returning unauthenticated user with hasSeenWelcome skips WelcomePage to /login',
        (WidgetTester tester) async {
      await pumpRoutedApp(tester, hasSeenWelcome: true);
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(WelcomePage), findsNothing);
      expect(find.text('LOGIN_SCREEN'), findsOneWidget);
    });

    testWidgets(
        'Returning authenticated user retains /home routing even when hasSeenWelcome is false',
        (WidgetTester tester) async {
      const authUser = AuthUser(
        uid: 'u_1',
        email: 'listener@miee.app',
        displayName: 'Revanth',
      );
      final completedProfile = UserProfile.initial(
        uid: 'u_1',
        email: 'listener@miee.app',
        displayName: 'Revanth',
      ).copyWith(onboardingCompleted: true);

      await pumpRoutedApp(
        tester,
        authUser: authUser,
        profileState:
            UserProfileState(profile: completedProfile, isLoading: false),
      );
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(WelcomePage), findsNothing);
      expect(find.text('HOME_SCREEN'), findsOneWidget);
    });

    testWidgets(
        'Returning guest user retains /home routing even when hasSeenWelcome is false',
        (WidgetTester tester) async {
      await pumpRoutedApp(tester, isGuest: true);
      await tester.pump(const Duration(milliseconds: 2600));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(WelcomePage), findsNothing);
      expect(find.text('HOME_SCREEN'), findsOneWidget);
    });

    testWidgets(
        'AppRouterNotifier redirects authenticated users away from /welcome',
        (WidgetTester tester) async {
      const authUser = AuthUser(
        uid: 'u_1',
        email: 'listener@miee.app',
        displayName: 'Revanth',
      );

      final container = ProviderContainer(
        overrides: [
          guestModeProvider.overrideWith((ref) => false),
          currentAuthUserProvider.overrideWith((ref) => authUser),
          userProfileNotifierProvider.overrideWith(
            (ref) => _FakeUserProfileNotifier(
              UserProfileState(
                profile: UserProfile.initial(
                  uid: 'u_1',
                  email: 'listener@miee.app',
                  displayName: 'Revanth',
                ).copyWith(onboardingCompleted: true),
                isLoading: false,
              ),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final notifier = container.read(appRouterNotifierProvider);
      expect(
        notifier.redirect(_FakeBuildContext(), _FakeGoRouterState('/welcome')),
        '/home',
      );
    });
  });

  group('hasSeenWelcomeProvider Hive Persistence Tests', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('miee_welcome_hive_');
      Hive.init(tempDir.path);
      await Hive.openBox<dynamic>(HiveBoxes.preferences);
    });

    tearDown(() async {
      await Hive.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('Persists hasSeenWelcome=true to Hive and restores on fresh container',
        () async {
      final firstContainer = ProviderContainer();
      expect(firstContainer.read(hasSeenWelcomeProvider), isFalse);

      firstContainer.read(hasSeenWelcomeProvider.notifier).markSeen();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        Hive.box<dynamic>(HiveBoxes.preferences)
            .get(PreferenceKeys.hasSeenWelcome),
        isTrue,
      );
      firstContainer.dispose();

      final secondContainer = ProviderContainer();
      addTearDown(secondContainer.dispose);
      expect(secondContainer.read(hasSeenWelcomeProvider), isTrue);
    });
  });
}

class _FakeGoRouterState implements GoRouterState {
  @override
  final String matchedLocation;

  _FakeGoRouterState(this.matchedLocation);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBuildContext extends BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeHasSeenWelcomeNotifier extends HasSeenWelcomeNotifier {
  _FakeHasSeenWelcomeNotifier(this._initial);

  final bool _initial;

  @override
  bool build() => _initial;

  @override
  void markSeen() {
    state = true;
  }
}

class _FakeUserProfileNotifier extends StateNotifier<UserProfileState>
    implements UserProfileNotifier {
  _FakeUserProfileNotifier(super.state);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
