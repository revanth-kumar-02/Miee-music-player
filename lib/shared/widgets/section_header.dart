import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';
import '../../app/theme/app_typography.dart';

/// Reusable Section Header.
/// Used to separate sections with optional actions (text button or icon button).
class SectionHeader extends StatelessWidget {
  /// The header text.
  final String title;

  /// Toggles between standard headline style and uppercase label style.
  final bool isUppercase;

  /// Optional text label for the right-aligned button.
  final String? actionLabel;

  /// Callback when the text button is tapped.
  final VoidCallback? onActionTap;

  /// Optional custom color for the text action button (defaults to AppColors.primary).
  final Color? actionColor;

  /// Optional icon for the right-aligned icon button.
  final IconData? actionIcon;

  /// Callback when the icon button is tapped.
  final VoidCallback? onIconTap;

  const SectionHeader({
    super.key,
    required this.title,
    this.isUppercase = false,
    this.actionLabel,
    this.onActionTap,
    this.actionColor,
    this.actionIcon,
    this.onIconTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surfaceBg =
        context.findAncestorWidgetOfExactType<Scaffold>()?.backgroundColor ??
            theme.scaffoldBackgroundColor;
    final isDark = surfaceBg.computeLuminance() < 0.5;
    final primaryText =
        isDark ? const Color(0xFFECE7E2) : AppColors.onSurface;
    final mutedText =
        isDark ? const Color(0xFF9E9793) : AppColors.onSurfaceVariant;
    final titleStyle = isUppercase
        ? AppTypography.labelMedium.copyWith(
            color: mutedText,
            letterSpacing: 1.5,
          )
        : AppTypography.headlineMedium.copyWith(
            color: primaryText,
          );

    final cleanTitle = isUppercase ? title.toUpperCase() : title;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            cleanTitle,
            style: titleStyle,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (actionLabel != null)
          TextButton(
            onPressed: onActionTap,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 4.0),
              minimumSize: const Size(48.0, 36.0),
              tapTargetSize: MaterialTapTargetSize.padded,
            ),
            child: Text(
              actionLabel!.toUpperCase(),
              style: AppTypography.labelMedium.copyWith(
                color: actionColor ?? AppColors.primary,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.8,
              ),
            ),
          )
        else if (actionIcon != null)
          IconButton(
            onPressed: onIconTap,
            icon: Icon(
              actionIcon,
              size: 20.0,
              color: AppColors.onSurfaceVariant,
            ),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(),
            splashRadius: 20.0,
          ),
      ],
    );
  }
}
