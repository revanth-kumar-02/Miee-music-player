import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../app/theme/app_colors.dart';
import '../../app/theme/app_shadows.dart';
import '../../app/theme/app_spacing.dart';
import '../../features/profile/presentation/profile_controller.dart';
import '../../features/profile/providers/profile_providers.dart';
import 'profile_avatar.dart';

/// The canonical Stitch Miee wordmark with the signature crimson dot (`miee.`).
class MieeWordmarkDot extends StatelessWidget {
  final double fontSize;
  final Color? textColor;
  final Color? dotColor;
  final FontWeight fontWeight;
  final double? letterSpacing;

  const MieeWordmarkDot({
    super.key,
    this.fontSize = 22,
    this.textColor,
    this.dotColor,
    this.fontWeight = FontWeight.w800,
    this.letterSpacing,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final double dotSize = (fontSize * 0.22).clamp(4.0, 10.0);
    final double dotLeftGap = (fontSize * 0.06).clamp(1.2, 3.0);
    final double dotBottomOffset = (fontSize * 0.04).clamp(0.5, 1.5);
    return Semantics(
      label: 'miee.',
      child: RichText(
        text: TextSpan(
          style: GoogleFonts.plusJakartaSans(
            fontSize: fontSize,
            fontWeight: fontWeight,
            letterSpacing: letterSpacing ?? -0.6,
            color: textColor ?? c.textPrimary,
          ),
          children: [
            const TextSpan(text: 'miee'),
            WidgetSpan(
              alignment: PlaceholderAlignment.baseline,
              baseline: TextBaseline.alphabetic,
              child: Container(
                width: dotSize,
                height: dotSize,
                margin: EdgeInsets.only(
                  left: dotLeftGap,
                  bottom: dotBottomOffset,
                ),
                decoration: BoxDecoration(
                  color: dotColor ?? c.accentCobalt,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A consistent brand header matching the Stitch Design System screens
/// (`design_source/miee_design_system/active_screens`).
///
/// Features:
/// - Canonical Stitch `miee.` wordmark with crimson accent dot
/// - Screen title separated by a delicate hairline divider
/// - Right-side notification and profile avatar actions
/// - Respects Android status bar safe areas
/// - Adapts dynamically when scrolled with backdrop blur and hairline border
/// - Compatible with Flutter's [Scaffold.appBar] via [PreferredSizeWidget]
class MieeBrandHeader extends StatelessWidget implements PreferredSizeWidget {
  /// Header title text (e.g. 'Search', 'Playlists', 'Settings').
  /// If omitted or empty, the header renders just the `miee.` brand wordmark.
  final String? title;

  /// Custom title widget if advanced header content is needed.
  final Widget? titleWidget;

  /// Optional widget on the left side (back button, etc.).
  /// If null and [automaticallyImplyLeading] is true, automatically shows a back arrow when canPop.
  final Widget? leading;

  /// Optional action buttons on the right side.
  final List<Widget>? actions;

  /// Controls background blur and subtle elevation border when scrolled.
  final bool isScrolled;

  /// Header content height excluding the status bar. Defaults to 56.0.
  final double height;

  /// Whether to automatically show a back button when Navigator can pop.
  final bool automaticallyImplyLeading;

  /// Optional tap callback for the brand logo. Defaults to navigating to `/home`.
  final VoidCallback? onLogoTap;

  /// Optional tap callback for the notification bell icon.
  /// If null, displays a brief, non-blocking SnackBar ("No new notifications").
  final VoidCallback? onNotificationTap;

  /// Whether to display the Stitch default actions (notifications + avatar) when actions are not provided.
  final bool showProfileAvatar;

  /// Whether to display the notification bell icon in the header. Defaults to false.
  final bool showNotificationBell;

  /// Background color of the header bar. Defaults to theme's backgroundPrimary.
  final Color? backgroundColor;

  const MieeBrandHeader({
    super.key,
    this.title,
    this.titleWidget,
    this.leading,
    this.actions,
    this.isScrolled = false,
    this.height = 56.0,
    this.automaticallyImplyLeading = true,
    this.onLogoTap,
    this.onNotificationTap,
    this.showProfileAvatar = true,
    this.showNotificationBell = false,
    this.backgroundColor,
  });

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) {
    String location = '';
    try {
      location = GoRouterState.of(context).matchedLocation;
    } catch (_) {}
    final isHome = location == '/home' || location == '/';
    bool hasBackStack = false;
    try {
      hasBackStack = context.canPop();
    } catch (_) {
      try {
        hasBackStack = Navigator.of(context).canPop();
      } catch (_) {
        hasBackStack = false;
      }
    }
    final showBackButton = automaticallyImplyLeading &&
        (hasBackStack || (!isHome && title != null && title!.trim().isNotEmpty));

    Widget? effectiveLeading = leading;
    final c = context.colors;
    if (effectiveLeading == null && showBackButton) {
      effectiveLeading = IconButton(
        icon: Icon(
          Icons.arrow_back,
          color: c.textPrimary,
          size: 22,
        ),
        splashRadius: 20,
        tooltip: MaterialLocalizations.of(context).backButtonTooltip,
        onPressed: () {
          if (context.canPop()) {
            context.pop();
          } else {
            context.go('/home');
          }
        },
      );
    }

    // Build the brand mark + optional title matching Stitch HTML
    Widget? effectiveTitle = titleWidget;
    if (effectiveTitle == null) {
      if (title != null && title!.trim().isNotEmpty) {
        effectiveTitle = Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onLogoTap ??
                  () {
                    try {
                      context.go('/home');
                    } catch (_) {}
                  },
              child: const MieeWordmarkDot(
                fontSize: 21,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10.0),
              child: Container(
                width: 1.0,
                height: 14.0,
                color: c.borderSubtle,
              ),
            ),
            Flexible(
              child: Text(
                title!,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 16.5,
                  fontWeight: FontWeight.w600,
                  color: c.textPrimary,
                  letterSpacing: -0.2,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        );
      } else {
        // Full brand wordmark for root screens (Home)
        effectiveTitle = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onLogoTap ??
              () {
                try {
                  context.go('/home');
                } catch (_) {}
              },
          child: const MieeWordmarkDot(
            fontSize: 24,
          ),
        );
      }
    }

    List<Widget>? effectiveActions = actions;
    if (effectiveActions == null && showProfileAvatar) {
      effectiveActions = [
        if (showNotificationBell)
          IconButton(
            icon: Icon(
              Icons.notifications_none_rounded,
              color: c.textSecondary,
              size: 22,
            ),
            splashRadius: 20,
            tooltip: 'Notifications',
            onPressed: onNotificationTap ??
                () {
                  final messenger = ScaffoldMessenger.maybeOf(context);
                  if (messenger == null) return;
                  messenger.hideCurrentSnackBar();
                  messenger.showSnackBar(
                    const SnackBar(
                      content: Text('No new notifications'),
                      behavior: SnackBarBehavior.floating,
                      duration: Duration(seconds: 2),
                    ),
                  );
                },
          ),
        Padding(
          padding: const EdgeInsets.only(right: 16),
          child: Center(
            child: Consumer(
              builder: (context, ref, _) {
                final userProfile = ref.watch(currentUserProfileProvider);
                final localProfile = ref.watch(profileProvider);
                final avatarUrl =
                    (userProfile?.avatarUrl?.trim().isNotEmpty == true)
                        ? userProfile!.avatarUrl
                        : (localProfile.profilePicturePath?.trim().isNotEmpty ==
                                true
                            ? localProfile.profilePicturePath
                            : null);
                final displayName =
                    userProfile?.displayName ?? localProfile.displayName;
                return ProfileAvatar(
                  imageUrl: avatarUrl,
                  fallbackInitials: displayName,
                  size: 36.0,
                  onTap: () {
                    try {
                      context.push('/settings');
                    } catch (_) {
                      context.go('/settings');
                    }
                  },
                );
              },
            ),
          ),
        ),
      ];
    }

    final topPadding = MediaQuery.paddingOf(context).top;
    final totalHeight = height + topPadding;

    final effectiveBg = backgroundColor ?? c.backgroundPrimary;
    final headerBox = Container(
      height: totalHeight,
      padding: EdgeInsets.only(top: topPadding),
      decoration: isScrolled
          ? BoxDecoration(
              color: effectiveBg.withValues(alpha: 0.90),
              border: Border(
                bottom: BorderSide(
                  color: c.borderSubtle,
                  width: 0.5,
                ),
              ),
              boxShadow: AppShadows.shadowLow,
            )
          : BoxDecoration(
              color: effectiveBg,
            ),
      child: SizedBox(
        height: height,
        child: AppBar(
          primary: false,
          leading: effectiveLeading,
          automaticallyImplyLeading: false,
          title: effectiveTitle,
          titleSpacing: effectiveLeading == null ? AppSpacing.marginMobile : 0.0,
          centerTitle: false,
          actions: effectiveActions,
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
      ),
    );

    if (isScrolled) {
      return ClipRect(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10.0, sigmaY: 10.0),
          child: headerBox,
        ),
      );
    }

    return headerBox;
  }
}
