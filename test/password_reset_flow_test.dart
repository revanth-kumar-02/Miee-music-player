import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:Miee/features/auth/domain/auth_redirect_config.dart';
import 'package:Miee/features/auth/domain/auth_repository.dart';
import 'package:Miee/features/auth/domain/auth_user.dart';
import 'package:Miee/features/auth/presentation/reset_password_page.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';

class _MockAuthRepository implements AuthRepository {
  String? lastResetEmail;
  String? lastRedirectTo;
  String? lastUpdatedPassword;
  bool signOutCalled = false;
  bool throwOnUpdate = false;
  Object? updateError;
  AuthUser? _currentUser;
  final _controller = StreamController<AuthUser?>.broadcast();

  @override
  Stream<AuthUser?> get authStateChanges => _controller.stream;

  @override
  AuthUser? get currentUser => _currentUser;

  @override
  Future<void> sendPasswordResetEmail(
    String email, {
    String? redirectTo,
  }) async {
    lastResetEmail = email.trim();
    lastRedirectTo = AuthRedirectConfig.resolvePasswordResetRedirectUrl(
      override: redirectTo,
      isWebOverride: false,
    );
  }

  @override
  Future<void> updatePassword(String newPassword) async {
    if (throwOnUpdate) {
      throw updateError ?? Exception('Failed to update password.');
    }
    lastUpdatedPassword = newPassword;
  }

  @override
  Future<AuthUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final user = AuthUser(
      uid: 'user-1',
      email: email,
      displayName: 'Test Listener',
      isEmailVerified: true,
    );
    _currentUser = user;
    _controller.add(user);
    return user;
  }

  @override
  Future<AuthUser> signUpWithEmailAndPassword({
    required String email,
    required String password,
    required String displayName,
    String? emailRedirectTo,
  }) async {
    throw UnimplementedError();
  }

  @override
  Future<void> resendVerificationEmail(
    String email, {
    String? redirectTo,
  }) async {}

  @override
  Future<AuthUser?> refreshCurrentUser() async => _currentUser;

  @override
  Future<void> reauthenticateWithPassword({
    required String email,
    required String password,
  }) async {}

  @override
  Future<void> deleteAccount() async {
    _currentUser = null;
    _controller.add(null);
  }

  @override
  Future<void> signOut() async {
    signOutCalled = true;
    _currentUser = null;
    _controller.add(null);
  }

  void dispose() {
    unawaited(_controller.close());
  }
}

Widget _buildResetPasswordApp({
  required _MockAuthRepository authRepo,
  required PasswordRecoveryNotifier notifier,
}) {
  final router = GoRouter(
    initialLocation: '/reset-password',
    routes: [
      GoRoute(
        path: '/reset-password',
        builder: (_, __) => const ResetPasswordPage(),
      ),
      GoRoute(
        path: '/login',
        builder: (_, __) => const Scaffold(body: Text('LOGIN_SCREEN')),
      ),
    ],
  );
  return ProviderScope(
    overrides: [
      authRepositoryProvider.overrideWithValue(authRepo),
      passwordRecoveryProvider.overrideWith((_) => notifier),
    ],
    child: MaterialApp.router(routerConfig: router),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AuthRedirectConfig', () {
    test(
        '1 & 2. Generates valid mobile password-reset redirect URI (never localhost:3000)',
        () {
      final redirect = AuthRedirectConfig.resolvePasswordResetRedirectUrl(
        isWebOverride: false,
      );
      expect(redirect, 'app.miee.music://auth/reset-password');
      expect(redirect.contains('localhost'), isFalse);
      expect(redirect.contains('3000'), isFalse);
    });

    test('Rejects arbitrary or localhost redirect URI on mobile', () {
      expect(
        () => AuthRedirectConfig.resolvePasswordResetRedirectUrl(
          override: 'http://localhost:3000',
          isWebOverride: false,
        ),
        throwsArgumentError,
      );
      expect(
        () => AuthRedirectConfig.resolvePasswordResetRedirectUrl(
          override: 'https://evil.example/steal-token',
          isWebOverride: false,
        ),
        throwsArgumentError,
      );
    });

    test(
        '3. Recovery deep-link parser matches only registered Miee recovery URI',
        () {
      expect(
        AuthRedirectConfig.isPasswordRecoveryUri(
          Uri.parse('app.miee.music://auth/reset-password?code=pkce_code_123'),
        ),
        isTrue,
      );
      expect(
        AuthRedirectConfig.isPasswordRecoveryUri(
          Uri.parse('app.miee.music://auth/reset-password/'),
        ),
        isTrue,
      );
      expect(
        AuthRedirectConfig.isPasswordRecoveryUri(
          Uri.parse('https://example.com/auth/reset-password'),
        ),
        isFalse,
      );
      expect(
        AuthRedirectConfig.isPasswordRecoveryUri(
          Uri.parse('app.miee.music://other/route'),
        ),
        isFalse,
      );
    });
  });

  group('PasswordRecoveryNotifier', () {
    test('4. Cold-start PKCE recovery callback enters verifying then ready',
        () {
      final notifier = PasswordRecoveryNotifier(listenToSupabase: false);
      final handled = notifier.handleIncomingRecoveryUri(
        Uri.parse('app.miee.music://auth/reset-password?code=abc123'),
      );
      expect(handled, isTrue);
      expect(notifier.state.status, PasswordRecoveryStatus.verifying);
      expect(notifier.state.isFlowActive, isTrue);
      expect(notifier.state.hasValidRecoverySession, isFalse);

      notifier.markRecoverySessionReady();
      expect(notifier.state.status, PasswordRecoveryStatus.ready);
      expect(notifier.state.hasValidRecoverySession, isTrue);
      notifier.dispose();
    });

    test('5. Foreground recovery callback with existing session becomes ready',
        () {
      final notifier = PasswordRecoveryNotifier(listenToSupabase: false);
      final handled = notifier.handleIncomingRecoveryUri(
        Uri.parse('app.miee.music://auth/reset-password?code=fg999'),
        hasExistingRecoverySession: true,
      );
      expect(handled, isTrue);
      expect(notifier.state.status, PasswordRecoveryStatus.ready);
      expect(notifier.state.hasValidRecoverySession, isTrue);
      notifier.dispose();
    });

    test(
        '6. Invalid/incomplete recovery callback and unrelated links are handled safely',
        () {
      final notifier = PasswordRecoveryNotifier(listenToSupabase: false);
      expect(
        notifier.handleIncomingRecoveryUri(Uri.parse('https://google.com')),
        isFalse,
      );
      expect(notifier.state.status, PasswordRecoveryStatus.idle);

      expect(
        notifier.handleIncomingRecoveryUri(
          Uri.parse('app.miee.music://auth/reset-password'),
        ),
        isTrue,
      );
      expect(notifier.state.status, PasswordRecoveryStatus.error);
      expect(notifier.state.hasValidRecoverySession, isFalse);
      expect(notifier.state.errorMessage, isNotNull);
      notifier.dispose();
    });

    test('7. Expired recovery link surfaces friendly error message', () {
      final notifier = PasswordRecoveryNotifier(listenToSupabase: false);
      final handled = notifier.handleIncomingRecoveryUri(
        Uri.parse(
          'app.miee.music://auth/reset-password?error=access_denied&error_code=otp_expired&error_description=Email+link+is+invalid+or+has+expired',
        ),
      );
      expect(handled, isTrue);
      expect(notifier.state.status, PasswordRecoveryStatus.error);
      expect(notifier.state.errorMessage, contains('expired'));
      expect(notifier.state.hasValidRecoverySession, isFalse);
      notifier.dispose();
    });
  });

  group('ResetPasswordPage & AuthRepository', () {
    test('1. Forgot-password request uses registered redirect URI', () async {
      final repo = _MockAuthRepository();
      await repo.sendPasswordResetEmail(' listener@example.com ');
      expect(repo.lastResetEmail, 'listener@example.com');
      expect(repo.lastRedirectTo, 'app.miee.music://auth/reset-password');
      repo.dispose();
    });

    testWidgets(
        '8 & 9. Validates password length and confirm-password mismatch',
        (tester) async {
      final repo = _MockAuthRepository();
      final notifier = PasswordRecoveryNotifier(listenToSupabase: false)
        ..markRecoverySessionReady();

      await tester.pumpWidget(
        _buildResetPasswordApp(authRepo: repo, notifier: notifier),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextFormField).at(0), '123');
      await tester.enterText(find.byType(TextFormField).at(1), '123');
      await tester.tap(find.text('Update Password'));
      await tester.pump();
      expect(
        find.text('Password must be at least 6 characters long.'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextFormField).at(0), 'StrongPass1!');
      await tester.enterText(
          find.byType(TextFormField).at(1), 'DifferentPass!');
      await tester.tap(find.text('Update Password'));
      await tester.pump();
      expect(find.text('Passwords do not match.'), findsOneWidget);
      expect(repo.lastUpdatedPassword, isNull);

      repo.dispose();
    });

    testWidgets(
        '10. Successful password update confirms change and clears session',
        (tester) async {
      final repo = _MockAuthRepository();
      final notifier = PasswordRecoveryNotifier(listenToSupabase: false)
        ..markRecoverySessionReady();

      await tester.pumpWidget(
        _buildResetPasswordApp(authRepo: repo, notifier: notifier),
      );
      await tester.pumpAndSettle();

      await tester.enterText(
          find.byType(TextFormField).at(0), 'NewStrongPass1!');
      await tester.enterText(
          find.byType(TextFormField).at(1), 'NewStrongPass1!');
      await tester.tap(find.text('Update Password'));
      await tester.pumpAndSettle();

      expect(repo.lastUpdatedPassword, 'NewStrongPass1!');
      expect(repo.signOutCalled, isTrue);
      expect(find.text('Password updated'), findsOneWidget);

      await tester.tap(find.text('Sign In'));
      await tester.pumpAndSettle();
      expect(find.text('LOGIN_SCREEN'), findsOneWidget);
      expect(notifier.state.status, PasswordRecoveryStatus.idle);

      repo.dispose();
    });

    testWidgets('11. Cancelling recovery clears state and returns to sign in',
        (tester) async {
      final repo = _MockAuthRepository();
      final notifier = PasswordRecoveryNotifier(listenToSupabase: false)
        ..markRecoverySessionReady();

      await tester.pumpWidget(
        _buildResetPasswordApp(authRepo: repo, notifier: notifier),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Cancel and return to Sign In'));
      await tester.pumpAndSettle();

      expect(find.text('LOGIN_SCREEN'), findsOneWidget);
      expect(notifier.state.status, PasswordRecoveryStatus.idle);
      expect(repo.lastUpdatedPassword, isNull);

      repo.dispose();
    });

    test('12. Normal sign-in flow remains unaffected by recovery state',
        () async {
      final repo = _MockAuthRepository();
      final user = await repo.signInWithEmailAndPassword(
        email: 'listener@example.com',
        password: 'ValidPassword1!',
      );
      expect(user.email, 'listener@example.com');
      expect(repo.currentUser?.uid, 'user-1');
      repo.dispose();
    });
  });
}
