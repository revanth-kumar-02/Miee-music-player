import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/widget/miee_widget_sync_service.dart';
import '../features/social/presentation/widgets/room_invitation_overlay.dart';
import '../features/social/providers/social_providers.dart';
import '../features/updates/presentation/widgets/app_update_card.dart';
import '../features/updates/providers/app_update_providers.dart';
import 'router/app_router.dart';
import 'theme/app_colors.dart';
import 'theme/app_theme.dart';
import 'theme/theme_provider.dart';

/// Root Widget of the Miee Music Player application.
class MieeApp extends ConsumerStatefulWidget {
  const MieeApp({super.key});

  @override
  ConsumerState<MieeApp> createState() => _MieeAppState();
}

class _MieeAppState extends ConsumerState<MieeApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _enableImmersiveMode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final router = ref.read(appRouterProvider);
      ref.read(widgetSyncServiceProvider).attachRouter(router);
      // Initialize Android social notification channels & tap deep-links.
      ref.read(socialPushServiceProvider).initialize();
      ref.read(socialRealtimeProvider);
      // Auth-independent, non-blocking, session-scoped update check.
      ref.read(appUpdateProvider.notifier).checkForUpdates();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _restoreNormalUi();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _enableImmersiveMode();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _restoreNormalUi();
    }
  }

  bool get _isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  void _enableImmersiveMode() {
    if (!_isMobilePlatform) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  void _restoreNormalUi() {
    if (!_isMobilePlatform) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  @override
  Widget build(BuildContext context) {
    debugPrint('STARTUP: MieeApp.build() entered');
    final router = ref.watch(appRouterProvider);
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp.router(
      title: 'Miee Music Player',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      darkTheme: AppTheme.darkTheme,
      themeMode: themeMode,
      routerConfig: router,
      builder: (context, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final overlayStyle = isDark
            ? SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: Brightness.light,
                statusBarBrightness: Brightness.dark,
                systemNavigationBarColor:
                    MieeSemanticColors.dark.backgroundPrimary,
                systemNavigationBarIconBrightness: Brightness.light,
                systemNavigationBarDividerColor: Colors.transparent,
              )
            : SystemUiOverlayStyle.dark.copyWith(
                statusBarColor: Colors.transparent,
                statusBarIconBrightness: Brightness.dark,
                statusBarBrightness: Brightness.light,
                systemNavigationBarColor:
                    MieeSemanticColors.light.backgroundPrimary,
                systemNavigationBarIconBrightness: Brightness.dark,
                systemNavigationBarDividerColor: Colors.transparent,
              );
        final isBlocked =
            ref.watch(appUpdateProvider.select((s) => s.isBlockedBelowMinimum));
        final routeLocation = _currentRouteLocation(router);
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: Stack(
            children: [
              child ?? const SizedBox.shrink(),
              if (!isBlocked) const RoomInvitationOverlayHost(),
              AppUpdateOverlayHost(
                isHomeReady: routeLocation == '/home',
              ),
            ],
          ),
        );
      },
    );
  }

  String _currentRouteLocation(RouterConfig<Object> router) {
    try {
      final delegate = router.routerDelegate;
      final dynamic dynDelegate = delegate;
      final dynamic config = dynDelegate.currentConfiguration;
      final uri = config?.uri;
      if (uri is Uri) return uri.path;
    } catch (_) {}
    return '';
  }
}
