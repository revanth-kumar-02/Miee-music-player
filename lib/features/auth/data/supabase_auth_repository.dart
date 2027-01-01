import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthUser;
import '../../../core/sync/supabase_config.dart';
import '../domain/auth_redirect_config.dart';
import '../domain/auth_repository.dart';
import '../domain/auth_user.dart';

class SupabaseAuthRepository implements AuthRepository {
  SupabaseClient? get _client {
    if (!SupabaseConfig.hasActiveSupabase) return null;
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<AuthUser?> get authStateChanges {
    final client = _client;
    if (client == null) {
      return Stream.value(null);
    }
    return client.auth.onAuthStateChange.map((data) {
      if (data.event == AuthChangeEvent.signedOut) {
        return null;
      }
      final user = data.session?.user;
      return user != null ? AuthUser.fromSupabase(user) : null;
    });
  }

  @override
  AuthUser? get currentUser {
    final client = _client;
    if (client == null) return null;
    final session = client.auth.currentSession;
    if (session == null) return null;
    final user = client.auth.currentUser;
    return user != null ? AuthUser.fromSupabase(user) : null;
  }

  @override
  Future<AuthUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    final client = _client;
    if (client == null) {
      throw Exception(
          'Supabase is not configured. Please verify your Supabase credentials.');
    }

    try {
      final res = await client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      final user = res.user;
      if (user == null) {
        throw Exception('Sign in failed. Please verify your credentials.');
      }
      return AuthUser.fromSupabase(user);
    } on AuthException catch (e) {
      throw Exception(_mapSupabaseAuthError(e));
    } catch (e) {
      throw Exception(_mapGenericAuthError(e));
    }
  }

  @override
  Future<AuthUser> signUpWithEmailAndPassword({
    required String email,
    required String password,
    required String displayName,
    String? emailRedirectTo,
  }) async {
    final client = _client;
    if (client == null) {
      throw Exception(
          'Supabase is not configured. Please verify your Supabase credentials.');
    }

    try {
      final trimmedName = displayName.trim();
      final resolvedRedirect = AuthRedirectConfig.resolveEmailVerifyRedirectUrl(
        override: emailRedirectTo,
      );
      final res = await client.auth.signUp(
        email: email.trim(),
        password: password,
        emailRedirectTo: resolvedRedirect,
        data: {
          if (trimmedName.isNotEmpty) 'display_name': trimmedName,
          if (trimmedName.isNotEmpty) 'full_name': trimmedName,
        },
      );
      final user = res.user;
      if (user == null) {
        throw Exception('Account creation failed. Please try again.');
      }
      return AuthUser.fromSupabase(user);
    } on ArgumentError catch (e) {
      throw Exception(e.message ?? 'Invalid verification redirect URL.');
    } on AuthException catch (e) {
      throw Exception(_mapSupabaseAuthError(e));
    } catch (e) {
      throw Exception(_mapGenericAuthError(e));
    }
  }

  @override
  Future<void> resendVerificationEmail(
    String email, {
    String? redirectTo,
  }) async {
    final client = _client;
    if (client == null) {
      throw Exception(
          'Supabase is not configured. Please verify your Supabase credentials.');
    }

    try {
      final resolvedRedirect = AuthRedirectConfig.resolveEmailVerifyRedirectUrl(
        override: redirectTo,
      );
      await client.auth.resend(
        type: OtpType.signup,
        email: email.trim(),
        emailRedirectTo: resolvedRedirect,
      );
    } on ArgumentError catch (e) {
      throw Exception(e.message ?? 'Invalid verification redirect URL.');
    } on AuthException catch (e) {
      throw Exception(_mapSupabaseAuthError(e));
    } catch (e) {
      throw Exception(_mapGenericAuthError(e));
    }
  }

  @override
  Future<AuthUser?> refreshCurrentUser() async {
    final client = _client;
    if (client == null) return null;
    if (client.auth.currentSession == null) return null;
    try {
      final response = await client.auth.getUser();
      final user = response.user;
      return user != null ? AuthUser.fromSupabase(user) : null;
    } on AuthException catch (e) {
      throw Exception(_mapSupabaseAuthError(e));
    } catch (e) {
      throw Exception(_mapGenericAuthError(e));
    }
  }

  @override
  Future<void> reauthenticateWithPassword({
    required String email,
    required String password,
  }) async {
    final client = _client;
    if (client == null) {
      throw Exception(
          'Supabase is not configured. Please verify your Supabase credentials.');
    }
    try {
      final res = await client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );
      if (res.user == null) {
        throw Exception('Please verify your password to continue.');
      }
    } on AuthException catch (e) {
      throw Exception(_mapSupabaseAuthError(e));
    } catch (e) {
      throw Exception(_mapGenericAuthError(e));
    }
  }

  @override
  Future<void> deleteAccount() async {
    final client = _client;
    if (client == null) {
      throw Exception(
          'Supabase is not configured. Please verify your Supabase credentials.');
    }
    final session = client.auth.currentSession;
    if (session == null) {
      throw Exception(
          'Your session has expired. Please sign in again before deleting your account.');
    }

    try {
      final response = await client.functions.invoke('delete-account');
      if (response.status < 200 || response.status >= 300) {
        final data = response.data;
        final serverMsg = (data is Map && data['error'] is String)
            ? data['error'] as String
            : 'Unable to delete your account right now. Please try again.';
        throw Exception(serverMsg);
      }
    } on FunctionException catch (e) {
      final details = e.details;
      final serverMsg = (details is Map && details['error'] is String)
          ? details['error'] as String
          : 'Unable to delete your account right now. Please try again.';
      throw Exception(serverMsg);
    } on AuthException catch (e) {
      throw Exception(_mapSupabaseAuthError(e));
    } catch (e) {
      throw Exception(_mapGenericAuthError(e));
    }
  }

  @override
  Future<void> sendPasswordResetEmail(
    String email, {
    String? redirectTo,
  }) async {
    final client = _client;
    if (client == null) {
      throw Exception(
          'Supabase is not configured. Please verify your Supabase credentials.');
    }

    try {
      final resolvedRedirect =
          AuthRedirectConfig.resolvePasswordResetRedirectUrl(
        override: redirectTo,
      );
      await client.auth.resetPasswordForEmail(
        email.trim(),
        redirectTo: resolvedRedirect,
      );
    } on ArgumentError catch (e) {
      throw Exception(e.message ?? 'Invalid password reset redirect URL.');
    } on AuthException catch (e) {
      throw Exception(_mapSupabaseAuthError(e));
    } catch (e) {
      throw Exception(_mapGenericAuthError(e));
    }
  }

  @override
  Future<void> updatePassword(String newPassword) async {
    final client = _client;
    if (client == null) {
      throw Exception(
          'Supabase is not configured. Please verify your Supabase credentials.');
    }
    if (client.auth.currentSession == null) {
      throw Exception(
          'Your password reset session has expired. Please request a new reset link.');
    }

    try {
      await client.auth.updateUser(UserAttributes(password: newPassword));
    } on AuthException catch (e) {
      throw Exception(_mapSupabaseAuthError(e));
    } catch (e) {
      throw Exception(_mapGenericAuthError(e));
    }
  }

  @override
  Future<void> signOut() async {
    final client = _client;
    if (client == null) return;
    try {
      await client.auth.signOut();
    } catch (e) {
      debugPrint('[SupabaseAuthRepository] Error during signOut: $e');
      rethrow;
    }
  }

  String _mapGenericAuthError(dynamic e) {
    if (e is AuthException) {
      return _mapSupabaseAuthError(e);
    }
    final str = e.toString().toLowerCase();
    if (str.contains('socketexception') ||
        str.contains('failed host lookup') ||
        str.contains('no address associated') ||
        str.contains('network is unreachable') ||
        str.contains('connection refused') ||
        str.contains('connection timed out') ||
        str.contains('clientexception')) {
      return 'Unable to reach the server. Please check your internet connection or Private DNS settings, or tap "Continue as Guest".';
    }
    if (str.contains('timeout')) {
      return 'Connection timed out. Please check your network and try again.';
    }
    return e.toString().replaceFirst('Exception: ', '');
  }

  String _mapSupabaseAuthError(AuthException e) {
    final msg = e.message.toLowerCase();
    if (msg.contains('invalid login credentials') ||
        msg.contains('invalid credentials') ||
        msg.contains('wrong password')) {
      return 'Incorrect email or password. Please try again.';
    }
    if (msg.contains('user already registered') ||
        msg.contains('already exists')) {
      return 'An account already exists with this email address.';
    }
    if (msg.contains('weak password') ||
        msg.contains('password should be at least')) {
      return 'Password must be at least 6 characters long.';
    }
    if (msg.contains('invalid email') ||
        msg.contains('unable to validate email')) {
      return 'The provided email address is invalid.';
    }
    if (msg.contains('same password') ||
        msg.contains('should be different from the old password')) {
      return 'New password must be different from your previous password.';
    }
    if (msg.contains('session missing') ||
        msg.contains('auth session missing') ||
        msg.contains('invalid jwt') ||
        msg.contains('jwt expired')) {
      return 'Your password reset session has expired. Please request a new reset link.';
    }
    if (msg.contains('rate limit') ||
        msg.contains('over_email_send_rate_limit')) {
      return 'Too many attempts. Please wait a moment and try again.';
    }
    return e.message;
  }
}
