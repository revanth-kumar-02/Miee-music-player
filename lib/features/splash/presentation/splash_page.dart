import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';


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
      // ref.read(syncManagerProvider).triggerSync();
    });

    // Simulate auto-navigation to Home screen after 2.5 seconds
    Future.delayed(const Duration(milliseconds: 2500), () {
      if (mounted) {
        debugPrint("STARTUP: SplashPage navigating to '/home'");
        try {
          context.go('/home');
        } catch (e) {
          debugPrint('STARTUP: SplashPage navigation failed (no GoRouter in context): $e');
        }
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    debugPrint('STARTUP: SplashPage.build() entered');

    return Scaffold(
      backgroundColor: const Color(0xFF0D0C0F),
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text.rich(
              TextSpan(
                text: 'miee',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 40,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.6,
                  color: AppColors.white,
                ),
                children: const [
                  TextSpan(
                    text: '.',
                    style: TextStyle(
                      color: AppColors.electricCobalt,
                    ),
                  ),
                ],
              ),
            ),
            AppSpacing.heightMd,
            const CircularProgressIndicator(
              valueColor: AlwaysStoppedAnimation<Color>(
                AppColors.electricCobalt,
              ),
              strokeWidth: 2.0,
            ),
          ],
        ),
      ),
    );
  }
}

