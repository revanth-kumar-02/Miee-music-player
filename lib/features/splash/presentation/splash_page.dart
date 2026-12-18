import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/sync/sync_manager.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../auth/providers/auth_providers.dart';
import '../../welcome/presentation/welcome_page.dart';

/// Splash screen that handles branding visualization and triggers background cloud sync.
class SplashPage extends ConsumerStatefulWidget {
  const SplashPage({super.key});

  @override
  ConsumerState<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends ConsumerState<SplashPage> {
  @override
  void initState() {
    super.initState();
    debugPrint('STARTUP: SplashPage.initState() entered');

    // Trigger offline-first background cloud synchronization
    WidgetsBinding.instance.addPostFrameCallback((_) {
      debugPrint('STARTUP: SplashPage post-frame callback fired');
      if (ref.read(currentAuthUserProvider) != null) {
        ref.read(syncManagerProvider).triggerSync();
      }
    });

    // Navigate after splash delay based on session and welcome status.
    Future.delayed(const Duration(milliseconds: 2500), () {
      if (!mounted) return;
      final nextRoute = _resolveNextRoute();
      debugPrint("STARTUP: SplashPage navigating to '$nextRoute'");
      try {
        context.go(nextRoute);
      } catch (e) {
        debugPrint(
          'STARTUP: SplashPage navigation failed (no GoRouter in context): $e',
        );
      }
    });
  }

  String _resolveNextRoute() {
    final isAuthenticated = ref.read(currentAuthUserProvider) != null;
    final isGuest = ref.read(guestModeProvider);
    final hasSeenWelcome = ref.read(hasSeenWelcomeProvider);
    if (isAuthenticated || isGuest || hasSeenWelcome) {
      return '/home';
    }
    return '/welcome';
  }

  @override
  Widget build(BuildContext context) {
    debugPrint('STARTUP: SplashPage.build() entered');

    final c = context.colors;

    return Scaffold(
      backgroundColor: c.backgroundPrimary,
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text.rich(
              TextSpan(
                text: 'Miee',
                style: AppTypography.displayLarge.copyWith(
                  color: c.textPrimary,
                ),
                children: [
                  TextSpan(
                    text: '.',
                    style: TextStyle(
                      color: c.accentCobalt,
                    ),
                  ),
                ],
              ),
            ),
            AppSpacing.heightMd,
            CircularProgressIndicator(
              valueColor: AlwaysStoppedAnimation<Color>(
                c.accentCobalt,
              ),
              strokeWidth: 2.0,
            ),
          ],
        ),
      ),
    );
  }
}
