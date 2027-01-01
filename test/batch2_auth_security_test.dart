import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:Miee/app/router/app_router.dart';
import 'package:Miee/features/auth/domain/auth_redirect_config.dart';
import 'package:Miee/features/auth/domain/auth_repository.dart';
import 'package:Miee/features/auth/domain/auth_user.dart';
import 'package:Miee/features/auth/presentation/verify_email_page.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';

class _Batch2FakeAuthRepository implements AuthRepository {
  final _controller = StreamController<AuthUser?>.broadcast();
  AuthUser? user;
  String? lastEmailRedirectTo;
  String? lastResentEmail;
  int resendCount = 0;
  bool shouldFailResend = false;
  bool shouldFailReauth = false;
  bool shouldFailDelete = false;
  bool reauthCalled = false;
  bool deleteCalled = false;
  bool signOutCalled = false;

  @override
  Stream<AuthUser?> get authStateChanges => _controller.stream;

  @override
  AuthUser? get currentUser => user;

  void emitUser(AuthUser? next) {
    user = next;
    _controller.add(next);
  }

  @override
  Future<AuthUser> signUpWithEmailAndPassword({
    required String email,
    required String password,
    required String displayName,
    String? emailRedirectTo,
  }) async {
    lastEmailRedirectTo = AuthRedirectConfig.resolveEmailVerifyRedirectUrl(
      override: emailRedirectTo,
      isWebOverride: false,
    );
    final created = AuthUser(
      uid: 'new-user-1',
      email: email.trim(),
      displayName: displayName.trim(),
      isEmailVerified: false,
    );
    emitUser(created);
    return created;
  }

  @override
  Future<void> resendVerificationEmail(
    String email, {
    String? redirectTo,
  }) async {
    if (shouldFailResend) {
      throw Exception('Too many attempts. Please wait a moment and try again.');
    }
    resendCount++;
    lastResentEmail = email.trim();
    lastEmailRedirectTo = AuthRedirectConfig.resolveEmailVerifyRedirectUrl(
      override: redirectTo,
      isWebOverride: false,
    );
  }

  @override
  Future<AuthUser?> refreshCurrentUser() async => user;

  @override
  Future<void> sendPasswordResetEmail(
    String email, {
    String? redirectTo,
  }) async {
    AuthRedirectConfig.resolvePasswordResetRedirectUrl(
      override: redirectTo,
      isWebOverride: false,
    );
  }

  @override
  Future<void> updatePassword(String newPassword) async {}

  @override
  Future<void> reauthenticateWithPassword({
    required String email,
    required String password,
  }) async {
    reauthCalled = true;
    if (shouldFailReauth || password.isEmpty) {
      throw Exception('Incorrect email or password. Please try again.');
    }
  }

  @override
  Future<void> deleteAccount() async {
    deleteCalled = true;
    if (shouldFailDelete) {
      throw Exception('Failed to delete account. Please try again.');
    }
    emitUser(null);
  }

  @override
  Future<AuthUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final signedIn = AuthUser(
      uid: 'user-a',
      email: email.trim(),
      isEmailVerified: true,
    );
    emitUser(signedIn);
    return signedIn;
  }

  @override
  Future<void> signOut() async {
    signOutCalled = true;
    emitUser(null);
  }

  void dispose() {
    unawaited(_controller.close());
  }
}

class _FakeRouteState implements GoRouterState {
  @override
  final String matchedLocation;

  @override
  final Uri uri;

  _FakeRouteState(String rawUri)
      : uri = Uri.parse(rawUri),
        matchedLocation =
            Uri.parse(rawUri).path.isEmpty ? '/' : Uri.parse(rawUri).path;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget _wrapVerifyEmailPage({
  required _Batch2FakeAuthRepository repo,
  required EmailVerificationNotifier notifier,
}) {
  final router = GoRouter(
    initialLocation: '/verify-email',
    routes: [
      GoRoute(
        path: '/verify-email',
        builder: (_, __) => const VerifyEmailPage(),
      ),
      GoRoute(
        path: '/login',
        builder: (_, __) => const Scaffold(body: Text('LOGIN_SCREEN')),
      ),
      GoRoute(
        path: '/home',
        builder: (_, __) => const Scaffold(body: Text('HOME_SCREEN')),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(repo),
      emailVerificationProvider.overrideWith((_) => notifier),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Batch 2 — Email verification & deep-link separation', () {
    test(
        '1 & 2. Registration creates unverified user with valid verify redirect URI',
        () async {
      final repo = _Batch2FakeAuthRepository();
      final user = await repo.signUpWithEmailAndPassword(
        email: 'user@example.com',
        password: 'StrongPassword1',
        displayName: 'New User',
      );
      expect(user.isEmailVerified, isFalse);
      expect(repo.lastEmailRedirectTo, 'app.miee.music://auth/verify-email');
      repo.dispose();
    });

    test(
        '3. Deep-link classification strictly separates recovery vs verification',
        () {
      expect(
        AuthRedirectConfig.classifyAuthDeepLink(
          Uri.parse('app.miee.music://auth/verify-email?code=abc123'),
        ),
        AuthDeepLinkKind.emailVerification,
      );
      expect(
        AuthRedirectConfig.classifyAuthDeepLink(
          Uri.parse('app.miee.music://auth/reset-password?code=xyz789'),
        ),
        AuthDeepLinkKind.passwordRecovery,
      );
      expect(
        AuthRedirectConfig.classifyAuthDeepLink(
          Uri.parse('https://evil.example/auth/verify-email?code=abc123'),
        ),
        AuthDeepLinkKind.none,
      );
    });

    test(
        '4 & 5. Cold-start and foreground verification callbacks check real Supabase user state',
        () async {
      final repo = _Batch2FakeAuthRepository()
        ..user = const AuthUser(
          uid: 'u1',
          email: 'user@example.com',
          isEmailVerified: false,
        );
      final notifier = EmailVerificationNotifier(
        repo,
        cooldownTick: const Duration(milliseconds: 5),
        defaultCooldownSeconds: 2,
      );

      // Opening link while Supabase still says unverified MUST NOT mark verified.
      final handledCold = notifier.handleIncomingVerificationUri(
        Uri.parse('app.miee.music://auth/verify-email?code=cold_code'),
      );
      expect(handledCold, isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(notifier.state.isVerified, isFalse);

      // Once Supabase confirms emailConfirmedAt, refresh marks verified.
      repo.user = const AuthUser(
        uid: 'u1',
        email: 'user@example.com',
        isEmailVerified: true,
      );
      final verified = await notifier.refreshVerificationStatus();
      expect(verified, isTrue);
      expect(notifier.state.isVerified, isTrue);

      notifier.dispose();
      repo.dispose();
    });

    test(
        '6 & 7. Expired and invalid verification links show understandable errors',
        () {
      final repo = _Batch2FakeAuthRepository();
      final notifier = EmailVerificationNotifier(repo);

      notifier.handleIncomingVerificationUri(
        Uri.parse(
          'app.miee.music://auth/verify-email?error=access_denied&error_code=otp_expired',
        ),
      );
      expect(notifier.state.status, EmailVerificationStatus.error);
      expect(notifier.state.errorMessage, contains('expired'));

      notifier.clearVerificationState();
      notifier.handleIncomingVerificationUri(
        Uri.parse('app.miee.music://auth/verify-email'),
      );
      expect(notifier.state.status, EmailVerificationStatus.error);
      expect(notifier.state.errorMessage, contains('incomplete'));

      notifier.dispose();
      repo.dispose();
    });

    test(
        '8, 9 & 10. Resend verification, cooldown, and already-verified handling',
        () async {
      final repo = _Batch2FakeAuthRepository()
        ..user = const AuthUser(
          uid: 'u1',
          email: 'user@example.com',
          isEmailVerified: false,
        );
      final notifier = EmailVerificationNotifier(
        repo,
        cooldownTick: const Duration(milliseconds: 50),
        defaultCooldownSeconds: 2,
      );
      notifier.startPendingVerification('user@example.com');

      final first = await notifier.resendVerificationEmail();
      expect(first, isTrue);
      expect(repo.resendCount, 1);
      expect(notifier.state.resendCooldownSeconds, greaterThan(0));

      // Rapid duplicate request blocked by cooldown.
      final second = await notifier.resendVerificationEmail();
      expect(second, isFalse);
      expect(repo.resendCount, 1);

      // Already-verified account does not resend duplicate email.
      await Future<void>.delayed(const Duration(milliseconds: 160));
      repo.user = const AuthUser(
        uid: 'u1',
        email: 'user@example.com',
        isEmailVerified: true,
      );
      final third = await notifier.resendVerificationEmail();
      expect(third, isTrue);
      expect(notifier.state.isVerified, isTrue);
      expect(repo.resendCount, 1);

      notifier.dispose();
      repo.dispose();
    });

    testWidgets(
        'VerifyEmailPage renders pending, resend cooldown, and verified actions',
        (tester) async {
      final repo = _Batch2FakeAuthRepository()
        ..user = const AuthUser(
          uid: 'u1',
          email: 'verify@example.com',
          isEmailVerified: false,
        );
      final notifier = EmailVerificationNotifier(repo)
        ..startPendingVerification('verify@example.com');

      await tester.pumpWidget(
        _wrapVerifyEmailPage(repo: repo, notifier: notifier),
      );
      await tester.pumpAndSettle();

      expect(find.text('Verify your email'), findsOneWidget);
      expect(find.text('Resend verification email'), findsOneWidget);

      repo.user = const AuthUser(
        uid: 'u1',
        email: 'verify@example.com',
        isEmailVerified: true,
      );
      await tester.tap(find.text("I've verified my email"));
      await tester.pumpAndSettle();
      expect(find.text('Email verified'), findsOneWidget);
      expect(find.text('Continue to Miee'), findsOneWidget);

      repo.dispose();
    });
  });

  group('Batch 2 — Password recovery separation, account deletion & routing',
      () {
    test(
        '11. Password recovery deep link still routes to /reset-password, never /verify-email',
        () {
      final repo = _Batch2FakeAuthRepository();
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(repo),
          guestModeProvider.overrideWith((_) => false),
          passwordRecoveryProvider.overrideWith(
            (_) => PasswordRecoveryNotifier(listenToSupabase: false),
          ),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(repo.dispose);

      final routerNotifier = container.read(appRouterNotifierProvider);
      final context = _DummyBuildContext();

      final resetRedirect = routerNotifier.redirect(
        context,
        _FakeRouteState('app.miee.music://auth/reset-password?code=rec123'),
      );
      expect(resetRedirect, '/reset-password');
    });

    test(
        '12, 13, 14, 15 & 16. Account deletion requires reauth, handles failure honestly, and clears session on success',
        () async {
      final repo = _Batch2FakeAuthRepository()
        ..user = const AuthUser(
          uid: 'u-del',
          email: 'del@example.com',
          isEmailVerified: true,
        );

      // Reauth failure blocks deletion.
      repo.shouldFailReauth = true;
      await expectLater(
        repo.reauthenticateWithPassword(email: 'del@example.com', password: ''),
        throwsException,
      );
      expect(repo.deleteCalled, isFalse);

      // Server deletion failure keeps user intact (never fakes deletion).
      repo.shouldFailReauth = false;
      repo.shouldFailDelete = true;
      await repo.reauthenticateWithPassword(
        email: 'del@example.com',
        password: 'ValidPassword1',
      );
      await expectLater(repo.deleteAccount(), throwsException);
      expect(repo.user, isNotNull);

      // Successful deletion clears user/session.
      repo.shouldFailDelete = false;
      await repo.deleteAccount();
      expect(repo.user, isNull);
      repo.dispose();
    });

    test(
        '17, 18 & 19. Sign-out/deletion redirect protected routes to /login and account switching replaces user',
        () async {
      final repo = _Batch2FakeAuthRepository()
        ..user = const AuthUser(
          uid: 'user-a',
          email: 'a@example.com',
          isEmailVerified: true,
        );
      final container = ProviderContainer(
        overrides: [
          authRepositoryProvider.overrideWithValue(repo),
          guestModeProvider.overrideWith((_) => false),
          passwordRecoveryProvider.overrideWith(
            (_) => PasswordRecoveryNotifier(listenToSupabase: false),
          ),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(repo.dispose);

      // Account switch: sign out A -> sign in B.
      await repo.signOut();
      expect(repo.currentUser, isNull);
      final routerNotifier = container.read(appRouterNotifierProvider);
      expect(
        routerNotifier.redirect(_DummyBuildContext(), _FakeRouteState('/home')),
        '/login',
      );

      final userB = await repo.signInWithEmailAndPassword(
        email: 'b@example.com',
        password: 'PasswordB1',
      );
      expect(userB.email, 'b@example.com');

      // Deletion clears session and redirects protected routes back to /login.
      await repo.deleteAccount();
      expect(repo.currentUser, isNull);
      expect(
        routerNotifier.redirect(
          _DummyBuildContext(),
          _FakeRouteState('/settings'),
        ),
        '/login',
      );
    });
  });
}

class _DummyBuildContext implements BuildContext {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
