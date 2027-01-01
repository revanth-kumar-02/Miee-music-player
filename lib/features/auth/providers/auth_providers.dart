import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';
import 'package:supabase_flutter/supabase_flutter.dart' hide AuthUser;
import '../../../core/storage/hive_boxes.dart';
import '../../../core/sync/supabase_config.dart';
import '../data/supabase_auth_repository.dart';
import '../domain/auth_redirect_config.dart';
import '../domain/auth_repository.dart';
import '../domain/auth_user.dart';

/// Lifecycle states for the Supabase mobile password-recovery flow.
enum PasswordRecoveryStatus {
  /// No recovery flow in progress.
  idle,

  /// Recovery deep link received; awaiting Supabase PKCE/session verification.
  verifying,

  /// Valid recovery session confirmed; user may enter a new password.
  ready,

  /// Password update request in flight.
  updating,

  /// Password successfully updated.
  succeeded,

  /// Recovery link was expired, invalid, already used, missing parameters,
  /// or failed to establish a recovery session.
  error,
}

class PasswordRecoveryState {
  final PasswordRecoveryStatus status;
  final String? errorMessage;
  final bool hasValidRecoverySession;

  const PasswordRecoveryState({
    this.status = PasswordRecoveryStatus.idle,
    this.errorMessage,
    this.hasValidRecoverySession = false,
  });

  /// True while the router must keep the user inside `/reset-password` and
  /// away from authenticated app routes.
  bool get isFlowActive => status != PasswordRecoveryStatus.idle;

  PasswordRecoveryState copyWith({
    PasswordRecoveryStatus? status,
    String? errorMessage,
    bool clearErrorMessage = false,
    bool? hasValidRecoverySession,
  }) {
    return PasswordRecoveryState(
      status: status ?? this.status,
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      hasValidRecoverySession:
          hasValidRecoverySession ?? this.hasValidRecoverySession,
    );
  }
}

/// Manages password-recovery deep-link verification, session gating, and
/// state cleanup without ever logging tokens, codes, or passwords.
class PasswordRecoveryNotifier extends StateNotifier<PasswordRecoveryState> {
  StreamSubscription<AuthState>? _authSub;
  Timer? _verificationTimer;
  String? _lastHandledUriKey;

  PasswordRecoveryNotifier({bool listenToSupabase = true})
      : super(const PasswordRecoveryState()) {
    if (listenToSupabase) {
      _attachAuthListener();
    }
  }

  void _attachAuthListener() {
    if (!SupabaseConfig.hasActiveSupabase) return;
    try {
      _authSub = Supabase.instance.client.auth.onAuthStateChange.listen(
        (data) {
          if (data.event == AuthChangeEvent.passwordRecovery) {
            markRecoverySessionReady();
          } else if (data.event == AuthChangeEvent.signedOut &&
              state.status == PasswordRecoveryStatus.ready) {
            markRecoveryError(
              'Your password reset session has expired. Please request a new reset link.',
            );
          }
        },
        onError: (Object error) {
          if (state.status == PasswordRecoveryStatus.verifying) {
            markRecoveryError(
              AuthRedirectConfig.mapRecoveryErrorMessage(
                errorDescription: error.toString(),
              ),
            );
          }
        },
      );
    } catch (_) {
      // Uninitialized Supabase client in unit/widget tests.
    }
  }

  /// Processes an incoming URI received via cold-start or foreground deep link.
  ///
  /// Returns `true` if the URI matched Miee's password-recovery route and was
  /// handled; returns `false` for all unrelated links.
  bool handleIncomingRecoveryUri(
    Uri uri, {
    bool hasExistingRecoverySession = false,
  }) {
    if (!AuthRedirectConfig.isPasswordRecoveryUri(uri)) {
      return false;
    }

    // Deduplicate identical redirect callbacks while keeping token values out of logs.
    final dedupeKey =
        '${uri.scheme}://${uri.host}${uri.path}#${uri.query.length}:${uri.fragment.length}';
    if (_lastHandledUriKey == dedupeKey && state.isFlowActive) {
      return true;
    }
    _lastHandledUriKey = dedupeKey;

    final uriError = AuthRedirectConfig.extractRecoveryError(uri);
    if (uriError != null) {
      debugPrint(
          '[PasswordRecovery] Recovery callback returned error code=${uriError.code ?? 'unknown'}');
      markRecoveryError(uriError.userMessage);
      return true;
    }

    if (hasExistingRecoverySession) {
      markRecoverySessionReady();
      return true;
    }

    if (AuthRedirectConfig.hasRecoveryAuthPayload(uri)) {
      debugPrint(
          '[PasswordRecovery] Recovery callback received; verifying session.');
      _verificationTimer?.cancel();
      state = const PasswordRecoveryState(
        status: PasswordRecoveryStatus.verifying,
        hasValidRecoverySession: false,
      );
      _verificationTimer = Timer(const Duration(seconds: 12), () {
        if (!mounted) return;
        if (state.status == PasswordRecoveryStatus.verifying) {
          markRecoveryError(
            'This reset link could not be verified or was opened on another device. Please request a new reset email on this phone.',
          );
        }
      });
      return true;
    }

    markRecoveryError(
      'This password reset link is incomplete or invalid. Please request a new reset email.',
    );
    return true;
  }

  /// Marks a verified Supabase recovery session as ready for password update.
  void markRecoverySessionReady() {
    _verificationTimer?.cancel();
    state = const PasswordRecoveryState(
      status: PasswordRecoveryStatus.ready,
      hasValidRecoverySession: true,
    );
  }

  /// Marks the recovery flow as failed with a sanitized user-facing message.
  void markRecoveryError(String message) {
    _verificationTimer?.cancel();
    state = PasswordRecoveryState(
      status: PasswordRecoveryStatus.error,
      errorMessage: message,
      hasValidRecoverySession: false,
    );
  }

  /// Marks password update submission as in-progress (blocks duplicate submits).
  void markUpdating() {
    if (!state.hasValidRecoverySession) return;
    state = state.copyWith(
      status: PasswordRecoveryStatus.updating,
      clearErrorMessage: true,
    );
  }

  /// Reverts from `updating` to `ready` with an error message when update fails.
  void markUpdateFailed(String message) {
    state = state.copyWith(
      status: PasswordRecoveryStatus.ready,
      errorMessage: message,
      hasValidRecoverySession: true,
    );
  }

  /// Marks password update as succeeded and clears recovery-session authority.
  void markSucceeded() {
    _verificationTimer?.cancel();
    state = const PasswordRecoveryState(
      status: PasswordRecoveryStatus.succeeded,
      hasValidRecoverySession: false,
    );
  }

  /// Clears recovery-specific state (used on cancellation or returning to login).
  void clearRecoveryState() {
    _verificationTimer?.cancel();
    _lastHandledUriKey = null;
    state = const PasswordRecoveryState();
  }

  @override
  void dispose() {
    _verificationTimer?.cancel();
    _authSub?.cancel();
    super.dispose();
  }
}

final passwordRecoveryProvider =
    StateNotifierProvider<PasswordRecoveryNotifier, PasswordRecoveryState>(
        (ref) {
  return PasswordRecoveryNotifier();
});

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return SupabaseAuthRepository();
});

final authStateChangesProvider = StreamProvider<AuthUser?>((ref) {
  final repo = ref.watch(authRepositoryProvider);
  return repo.authStateChanges;
});

final currentAuthUserProvider = Provider<AuthUser?>((ref) {
  final asyncUser = ref.watch(authStateChangesProvider);
  if (asyncUser.hasValue) {
    return asyncUser.value;
  }
  return ref.read(authRepositoryProvider).currentUser;
});

/// Allows users to explore and play music as a guest without signing in.
/// Backed by Hive to persist guest session state across app restarts.
final guestModeProvider = StateProvider<bool>((ref) {
  bool initial = false;
  try {
    if (Hive.isBoxOpen(HiveBoxes.preferences)) {
      initial = Hive.box<dynamic>(HiveBoxes.preferences)
              .get('is_guest_mode', defaultValue: false) as bool? ??
          false;
    }
  } catch (_) {}

  // ignore: deprecated_member_use
  ref.listenSelf((previous, next) {
    try {
      if (Hive.isBoxOpen(HiveBoxes.preferences)) {
        Hive.box<dynamic>(HiveBoxes.preferences).put('is_guest_mode', next);
      }
    } catch (_) {}
  });

  return initial;
});
