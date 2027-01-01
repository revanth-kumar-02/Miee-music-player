import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../providers/auth_providers.dart';
import 'widgets/auth_components.dart';

/// Screen displayed when a user needs to verify their email address or
/// returns to Miee from a Supabase email-verification deep link.
class VerifyEmailPage extends ConsumerWidget {
  const VerifyEmailPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final verifyState = ref.watch(emailVerificationProvider);
    final notifier = ref.read(emailVerificationProvider.notifier);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        notifier.clearVerificationState();
        context.go('/login');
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
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: MieeAuthTheme.panel(context),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: MieeAuthTheme.inputBorder(context),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Icon(
                            verifyState.isVerified
                                ? Icons.verified_outlined
                                : (verifyState.status ==
                                        EmailVerificationStatus.error
                                    ? Icons.mark_email_unread_outlined
                                    : Icons.mark_email_read_outlined),
                            size: 48,
                            color: verifyState.isVerified
                                ? MieeAuthTheme.success(context)
                                : (verifyState.status ==
                                        EmailVerificationStatus.error
                                    ? MieeAuthTheme.error(context)
                                    : MieeAuthTheme.cobaltLink(context)),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            verifyState.isVerified
                                ? 'Email verified'
                                : (verifyState.status ==
                                        EmailVerificationStatus.verifying
                                    ? 'Verifying email'
                                    : 'Verify your email'),
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: MieeAuthTheme.text1(context),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            verifyState.pendingEmail != null
                                ? 'We sent a confirmation link to ${verifyState.pendingEmail}.'
                                : 'Open the confirmation link sent to your inbox to activate your account.',
                            textAlign: TextAlign.center,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 14,
                              color: MieeAuthTheme.text2(context),
                              height: 1.4,
                            ),
                          ),
                          if (verifyState.infoMessage != null) ...[
                            const SizedBox(height: 14),
                            Text(
                              verifyState.infoMessage!,
                              textAlign: TextAlign.center,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: verifyState.isVerified
                                    ? MieeAuthTheme.success(context)
                                    : MieeAuthTheme.text2(context),
                              ),
                            ),
                          ],
                          if (verifyState.errorMessage != null) ...[
                            const SizedBox(height: 14),
                            Text(
                              verifyState.errorMessage!,
                              textAlign: TextAlign.center,
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                                color: MieeAuthTheme.error(context),
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                          if (verifyState.isVerified)
                            SizedBox(
                              height: 50,
                              child: ElevatedButton(
                                onPressed: () {
                                  notifier.clearVerificationState();
                                  context.go('/home');
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor:
                                      MieeAuthTheme.cobaltLink(context),
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: Text(
                                  'Continue to Miee',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            )
                          else ...[
                            SizedBox(
                              height: 50,
                              child: ElevatedButton(
                                onPressed: verifyState.isChecking
                                    ? null
                                    : () =>
                                        notifier.refreshVerificationStatus(),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor:
                                      MieeAuthTheme.cobaltLink(context),
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: verifyState.isChecking
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : Text(
                                        "I've verified my email",
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            SizedBox(
                              height: 48,
                              child: OutlinedButton(
                                onPressed: verifyState.canResend
                                    ? () => notifier.resendVerificationEmail()
                                    : null,
                                style: OutlinedButton.styleFrom(
                                  side: BorderSide(
                                    color: MieeAuthTheme.inputBorder(context),
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                child: verifyState.isResending
                                    ? SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color:
                                              MieeAuthTheme.cobaltLink(context),
                                        ),
                                      )
                                    : Text(
                                        verifyState.resendCooldownSeconds > 0
                                            ? 'Resend in ${verifyState.resendCooldownSeconds}s'
                                            : 'Resend verification email',
                                        style: GoogleFonts.plusJakartaSans(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          color: verifyState.canResend
                                              ? MieeAuthTheme.text1(context)
                                              : MieeAuthTheme.muted(context),
                                        ),
                                      ),
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: () {
                              notifier.clearVerificationState();
                              context.go('/login');
                            },
                            child: Text(
                              'Back to Sign In',
                              style: GoogleFonts.plusJakartaSans(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: MieeAuthTheme.text2(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
