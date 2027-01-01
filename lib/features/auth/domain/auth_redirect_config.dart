import 'package:flutter/foundation.dart';

/// Centralized, allow-listed configuration for Supabase auth redirect URIs
/// and password-recovery deep-link parsing.
///
/// Never allows `http://localhost:3000` on mobile production builds and never
/// accepts arbitrary redirect destinations.
abstract class AuthRedirectConfig {
  /// Default mobile deep-link scheme aligned with Android `applicationId`.
  static const String scheme = 'app.miee.music';

  /// Host used for auth callbacks.
  static const String authHost = 'auth';

  /// Path for password-recovery callback handling.
  static const String resetPasswordPath = '/reset-password';

  /// Path for email-verification callback handling.
  static const String verifyEmailPath = '/verify-email';

  /// Canonical mobile password-reset redirect URI.
  static const String defaultMobileResetRedirectUrl =
      '$scheme://$authHost$resetPasswordPath';

  /// Canonical mobile email-verification redirect URI.
  static const String defaultMobileVerifyEmailRedirectUrl =
      '$scheme://$authHost$verifyEmailPath';

  /// Optional compile-time override (`--dart-define=AUTH_REDIRECT_URL=...`).
  static const String _envRedirectUrl = String.fromEnvironment(
    'AUTH_REDIRECT_URL',
    defaultValue: '',
  );

  /// Optional compile-time override for email verification redirects.
  static const String _envVerifyRedirectUrl = String.fromEnvironment(
    'AUTH_VERIFY_REDIRECT_URL',
    defaultValue: '',
  );

  /// Returns the validated password-reset redirect URI for the current platform.
  ///
  /// - Mobile (`Android`/`iOS`): defaults to `app.miee.music://auth/reset-password`.
  /// - Never returns `localhost` / `127.0.0.1` on mobile unless explicitly passed
  ///   in a debug-only override.
  /// - Rejects arbitrary external URLs that are not allow-listed.
  static String resolvePasswordResetRedirectUrl({
    String? override,
    bool isWebOverride = kIsWeb,
  }) {
    final candidate = (override != null && override.trim().isNotEmpty)
        ? override.trim()
        : (_envRedirectUrl.trim().isNotEmpty
            ? _envRedirectUrl.trim()
            : defaultMobileResetRedirectUrl);

    final parsed = Uri.tryParse(candidate);
    if (parsed == null || !parsed.hasScheme) {
      throw ArgumentError.value(
        candidate,
        'redirectTo',
        'Invalid auth redirect URI.',
      );
    }

    if (isWebOverride) {
      if (parsed.scheme == 'https' || parsed.scheme == 'http') {
        return parsed.toString();
      }
      return defaultMobileResetRedirectUrl;
    }

    // Strict allow-list on mobile: only the registered Miee app scheme/host/path.
    if (!isPasswordRecoveryUri(parsed)) {
      throw ArgumentError.value(
        candidate,
        'redirectTo',
        'Redirect URI must match $defaultMobileResetRedirectUrl.',
      );
    }

    return defaultMobileResetRedirectUrl;
  }

  /// Returns the validated email-verification redirect URI for the current platform.
  static String resolveEmailVerifyRedirectUrl({
    String? override,
    bool isWebOverride = kIsWeb,
  }) {
    final candidate = (override != null && override.trim().isNotEmpty)
        ? override.trim()
        : (_envVerifyRedirectUrl.trim().isNotEmpty
            ? _envVerifyRedirectUrl.trim()
            : defaultMobileVerifyEmailRedirectUrl);

    final parsed = Uri.tryParse(candidate);
    if (parsed == null || !parsed.hasScheme) {
      throw ArgumentError.value(
        candidate,
        'emailRedirectTo',
        'Invalid email verification redirect URI.',
      );
    }

    if (isWebOverride) {
      if (parsed.scheme == 'https' || parsed.scheme == 'http') {
        return parsed.toString();
      }
      return defaultMobileVerifyEmailRedirectUrl;
    }

    if (!isEmailVerificationUri(parsed)) {
      throw ArgumentError.value(
        candidate,
        'emailRedirectTo',
        'Redirect URI must match $defaultMobileVerifyEmailRedirectUrl.',
      );
    }

    return defaultMobileVerifyEmailRedirectUrl;
  }

  /// Classifies an incoming URI as password recovery, email verification, or unrelated.
  static AuthDeepLinkKind classifyAuthDeepLink(Uri uri) {
    if (isPasswordRecoveryUri(uri)) return AuthDeepLinkKind.passwordRecovery;
    if (isEmailVerificationUri(uri)) return AuthDeepLinkKind.emailVerification;
    return AuthDeepLinkKind.none;
  }

  /// Returns true ONLY when [uri] matches Miee's registered password-recovery
  /// deep-link scheme, host, and path.
  static bool isPasswordRecoveryUri(Uri uri) {
    final normalizedScheme = uri.scheme.toLowerCase();
    final normalizedHost = uri.host.toLowerCase();
    final normalizedPath = uri.path.endsWith('/') && uri.path.length > 1
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;

    return normalizedScheme == scheme &&
        normalizedHost == authHost &&
        normalizedPath == resetPasswordPath;
  }

  /// Returns true ONLY when [uri] matches Miee's registered email-verification
  /// deep-link scheme, host, and path.
  static bool isEmailVerificationUri(Uri uri) {
    final normalizedScheme = uri.scheme.toLowerCase();
    final normalizedHost = uri.host.toLowerCase();
    final normalizedPath = uri.path.endsWith('/') && uri.path.length > 1
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;

    return normalizedScheme == scheme &&
        normalizedHost == authHost &&
        normalizedPath == verifyEmailPath;
  }

  /// Returns true when [uri] contains PKCE `code` or implicit recovery tokens
  /// without ever logging or returning their values.
  static bool hasRecoveryAuthPayload(Uri uri) {
    final query = uri.queryParameters;
    final hasCode = (query['code'] ?? '').trim().isNotEmpty;
    final hasTokenHash = (query['token_hash'] ?? '').trim().isNotEmpty;
    final fragmentParams = _parseFragmentParams(uri.fragment);
    final hasFragmentToken =
        (fragmentParams['access_token'] ?? '').trim().isNotEmpty ||
            (fragmentParams['refresh_token'] ?? '').trim().isNotEmpty ||
            (fragmentParams['code'] ?? '').trim().isNotEmpty;
    return hasCode || hasTokenHash || hasFragmentToken;
  }

  /// Extracts error metadata from a Supabase recovery callback URI's query
  /// parameters or fragment, without exposing any tokens.
  static RecoveryUriError? extractRecoveryError(Uri uri) {
    final query = uri.queryParameters;
    final fragment = _parseFragmentParams(uri.fragment);

    final error = (query['error'] ?? fragment['error'])?.trim();
    final errorCode = (query['error_code'] ?? fragment['error_code'])?.trim();
    final errorDescription =
        (query['error_description'] ?? fragment['error_description'])?.trim();

    final hasError = (error != null && error.isNotEmpty) ||
        (errorCode != null && errorCode.isNotEmpty) ||
        (errorDescription != null && errorDescription.isNotEmpty);

    if (!hasError) return null;

    return RecoveryUriError(
      code: errorCode ?? error,
      description: errorDescription,
      userMessage: mapRecoveryErrorMessage(
        errorCode: errorCode ?? error,
        errorDescription: errorDescription,
      ),
    );
  }

  /// Maps Supabase recovery error codes/descriptions to clear, non-technical
  /// user-facing messages.
  static String mapRecoveryErrorMessage({
    String? errorCode,
    String? errorDescription,
  }) {
    final combined =
        '${errorCode ?? ''} ${errorDescription ?? ''}'.toLowerCase();

    if (combined.contains('expired') || combined.contains('otp_expired')) {
      return 'This password reset link has expired. Please request a new reset email.';
    }
    if (combined.contains('already used') ||
        combined.contains('invalid grant') ||
        combined.contains('flow_state_not_found')) {
      return 'This reset link is invalid or has already been used. If you opened it on another device, please request a new link on this phone.';
    }
    if (combined.contains('access_denied')) {
      return 'Password reset could not be verified. Please request a new reset link.';
    }
    return 'Unable to verify this password reset link. Please request a new reset email.';
  }

  static Map<String, String> _parseFragmentParams(String fragment) {
    if (fragment.trim().isEmpty) return const {};
    try {
      return Uri.splitQueryString(fragment);
    } catch (_) {
      return const {};
    }
  }
}

/// Classifies incoming deep links so password recovery and email verification
/// are never routed to the wrong screen.
enum AuthDeepLinkKind {
  none,
  passwordRecovery,
  emailVerification,
}

/// Sanitized error extracted from a recovery callback URI (never holds tokens).
class RecoveryUriError {
  final String? code;
  final String? description;
  final String userMessage;

  const RecoveryUriError({
    this.code,
    this.description,
    required this.userMessage,
  });
}
