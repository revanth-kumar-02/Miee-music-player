import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../providers/auth_providers.dart';
import 'widgets/auth_components.dart';

/// Dedicated password-reset screen reached via Supabase recovery deep link
/// (`app.miee.music://auth/reset-password`).
///
/// Only renders the new-password form once a verified recovery session is
/// active. Handles expired, invalid, already-used, and missing-parameter links
/// with clear, non-technical messages.
class ResetPasswordPage extends ConsumerStatefulWidget {
  const ResetPasswordPage({super.key});

  @override
  ConsumerState<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends ConsumerState<ResetPasswordPage> {
  final _formKey = GlobalKey<FormState>();
  final _passwordController = TextEditingController();
  final _confirmPasswordController = TextEditingController();

  bool _isNewPasswordVisible = false;
  bool _isConfirmPasswordVisible = false;

  @override
  void dispose() {
    _passwordController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _handleUpdatePassword() async {
    final recoveryState = ref.read(passwordRecoveryProvider);
    if (recoveryState.status == PasswordRecoveryStatus.updating) return;
    if (!recoveryState.hasValidRecoverySession) {
      ref.read(passwordRecoveryProvider.notifier).markRecoveryError(
            'Your password reset session is no longer valid. Please request a new reset email.',
          );
      return;
    }
    if (!_formKey.currentState!.validate()) return;

    final notifier = ref.read(passwordRecoveryProvider.notifier);
    notifier.markUpdating();

    try {
      final authRepo = ref.read(authRepositoryProvider);
      await authRepo.updatePassword(_passwordController.text);
      // Clear sensitive input fields immediately after success.
      _passwordController.clear();
      _confirmPasswordController.clear();
      try {
        await authRepo.signOut();
      } catch (_) {
        // Non-fatal: user can still sign in fresh with the updated password.
      }
      if (!mounted) return;
      notifier.markSucceeded();
    } catch (e) {
      if (!mounted) return;
      final message = e.toString().replaceFirst('Exception: ', '');
      notifier.markUpdateFailed(message);
    }
  }

  Future<void> _returnToLogin() async {
    ref.read(passwordRecoveryProvider.notifier).clearRecoveryState();
    if (!mounted) return;
    context.go('/login');
  }

  @override
  Widget build(BuildContext context) {
    final recoveryState = ref.watch(passwordRecoveryProvider);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _returnToLogin();
        }
      },
      child: Scaffold(
        backgroundColor: MieeAuthTheme.bg(context),
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const MieeAuthBrandMark(emblemSize: 40, fontSize: 28),
                    const SizedBox(height: 24),
                    _buildBody(context, recoveryState),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, PasswordRecoveryState recoveryState) {
    switch (recoveryState.status) {
      case PasswordRecoveryStatus.verifying:
        return _buildVerifyingView(context);
      case PasswordRecoveryStatus.ready:
      case PasswordRecoveryStatus.updating:
        return _buildPasswordForm(context, recoveryState);
      case PasswordRecoveryStatus.succeeded:
        return _buildSuccessView(context);
      case PasswordRecoveryStatus.error:
      case PasswordRecoveryStatus.idle:
        return _buildErrorView(
          context,
          recoveryState.errorMessage ??
              'This password reset link is invalid or has expired. Please request a new reset email.',
        );
    }
  }

  Widget _buildVerifyingView(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: MieeAuthTheme.panel(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: MieeAuthTheme.inputBorder(context)),
      ),
      child: Column(
        children: [
          CircularProgressIndicator(
            color: MieeAuthTheme.cobaltLink(context),
            strokeWidth: 2.5,
          ),
          const SizedBox(height: 20),
          Text(
            'Verifying reset link',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: MieeAuthTheme.text1(context),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Checking your recovery link securely with Supabase...',
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              color: MieeAuthTheme.text2(context),
            ),
          ),
          const SizedBox(height: 20),
          TextButton(
            onPressed: _returnToLogin,
            child: Text(
              'Cancel',
              style: GoogleFonts.plusJakartaSans(
                fontWeight: FontWeight.w600,
                color: MieeAuthTheme.text2(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPasswordForm(
    BuildContext context,
    PasswordRecoveryState recoveryState,
  ) {
    final isUpdating = recoveryState.status == PasswordRecoveryStatus.updating;

    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Create new password',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 28,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              color: MieeAuthTheme.text1(context),
              height: 1.15,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Enter a strong new password for your Miee account.',
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14.5,
              color: MieeAuthTheme.text2(context),
              height: 1.35,
            ),
          ),
          const SizedBox(height: 24),
          if (recoveryState.errorMessage != null) ...[
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: MieeAuthTheme.error(context).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: MieeAuthTheme.error(context).withValues(alpha: 0.3),
                ),
              ),
              child: Text(
                recoveryState.errorMessage!,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: MieeAuthTheme.error(context),
                ),
              ),
            ),
            const SizedBox(height: 16),
          ],
          TextFormField(
            controller: _passwordController,
            obscureText: !_isNewPasswordVisible,
            enabled: !isUpdating,
            autofillHints: const [AutofillHints.newPassword],
            style: GoogleFonts.plusJakartaSans(
              fontSize: 15,
              color: MieeAuthTheme.text1(context),
            ),
            decoration: _inputDecoration(
              context,
              hintText: 'New password',
              suffixIcon: IconButton(
                icon: Icon(
                  _isNewPasswordVisible
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: MieeAuthTheme.muted(context),
                ),
                onPressed: () => setState(
                  () => _isNewPasswordVisible = !_isNewPasswordVisible,
                ),
              ),
            ),
            validator: (value) {
              final password = value ?? '';
              if (password.isEmpty) {
                return 'Please enter a new password.';
              }
              if (password.length < 6) {
                return 'Password must be at least 6 characters long.';
              }
              return null;
            },
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _confirmPasswordController,
            obscureText: !_isConfirmPasswordVisible,
            enabled: !isUpdating,
            autofillHints: const [AutofillHints.newPassword],
            style: GoogleFonts.plusJakartaSans(
              fontSize: 15,
              color: MieeAuthTheme.text1(context),
            ),
            decoration: _inputDecoration(
              context,
              hintText: 'Confirm new password',
              suffixIcon: IconButton(
                icon: Icon(
                  _isConfirmPasswordVisible
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: MieeAuthTheme.muted(context),
                ),
                onPressed: () => setState(
                  () => _isConfirmPasswordVisible = !_isConfirmPasswordVisible,
                ),
              ),
            ),
            validator: (value) {
              final confirm = value ?? '';
              if (confirm.isEmpty) {
                return 'Please confirm your new password.';
              }
              if (confirm != _passwordController.text) {
                return 'Passwords do not match.';
              }
              return null;
            },
          ),
          const SizedBox(height: 24),
          SizedBox(
            height: 52,
            child: ElevatedButton(
              onPressed: isUpdating ? null : _handleUpdatePassword,
              style: ElevatedButton.styleFrom(
                backgroundColor: MieeAuthTheme.cobaltLink(context),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: isUpdating
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: Colors.white,
                      ),
                    )
                  : Text(
                      'Update Password',
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: isUpdating ? null : _returnToLogin,
            child: Text(
              'Cancel and return to Sign In',
              style: GoogleFonts.plusJakartaSans(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: MieeAuthTheme.text2(context),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuccessView(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: MieeAuthTheme.panel(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: MieeAuthTheme.inputBorder(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.check_circle_outline_rounded,
            size: 48,
            color: MieeAuthTheme.success(context),
          ),
          const SizedBox(height: 16),
          Text(
            'Password updated',
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: MieeAuthTheme.text1(context),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Your password has been changed successfully. Sign in with your new password to continue.',
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              color: MieeAuthTheme.text2(context),
              height: 1.4,
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            height: 50,
            child: ElevatedButton(
              onPressed: _returnToLogin,
              style: ElevatedButton.styleFrom(
                backgroundColor: MieeAuthTheme.cobaltLink(context),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                'Sign In',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorView(BuildContext context, String message) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: MieeAuthTheme.panel(context),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: MieeAuthTheme.inputBorder(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(
            Icons.link_off_rounded,
            size: 48,
            color: MieeAuthTheme.error(context),
          ),
          const SizedBox(height: 16),
          Text(
            'Reset link unavailable',
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 22,
              fontWeight: FontWeight.w800,
              color: MieeAuthTheme.text1(context),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            message,
            textAlign: TextAlign.center,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 14,
              color: MieeAuthTheme.text2(context),
              height: 1.4,
            ),
          ),
          const SizedBox(height: 24),
          SizedBox(
            height: 50,
            child: ElevatedButton(
              onPressed: _returnToLogin,
              style: ElevatedButton.styleFrom(
                backgroundColor: MieeAuthTheme.cobaltLink(context),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: Text(
                'Back to Sign In',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  InputDecoration _inputDecoration(
    BuildContext context, {
    required String hintText,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: GoogleFonts.plusJakartaSans(
        color: MieeAuthTheme.muted(context),
        fontSize: 14.5,
      ),
      prefixIcon: Icon(
        Icons.lock_outline_rounded,
        color: MieeAuthTheme.muted(context),
      ),
      suffixIcon: suffixIcon,
      filled: true,
      fillColor: MieeAuthTheme.inputFill(context),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: MieeAuthTheme.inputBorder(context),
          width: 1.2,
        ),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: MieeAuthTheme.inputBorder(context),
          width: 1.2,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: MieeAuthTheme.cobaltLink(context),
          width: 1.5,
        ),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide(
          color: MieeAuthTheme.error(context),
          width: 1.2,
        ),
      ),
    );
  }
}
