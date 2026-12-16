import 'package:flutter/material.dart';
import 'app_colors.dart';
import 'app_typography.dart';

/// Unified design system theme assembler for Miee.
abstract class AppTheme {
  /// Assembled Theme for the application (Material 3 enabled).
  static ThemeData get theme {
    return ThemeData(
      useMaterial3: true,
      colorScheme: const ColorScheme(
        brightness: Brightness.light,
        primary: AppColors.primary,
        onPrimary: AppColors.onPrimary,
        secondary: AppColors.secondary,
        onSecondary: AppColors.onSecondary,
        error: AppColors.error,
        onError: AppColors.onError,
        errorContainer: AppColors.errorContainer,
        onErrorContainer: AppColors.onSurface,
        background: AppColors.background,
        onBackground: AppColors.onBackground,
        surface: AppColors.surfaceBright,
        onSurface: AppColors.onSurface,
        surfaceVariant: AppColors.surfaceContainerHigh,
        onSurfaceVariant: AppColors.onSurfaceVariant,
        outline: AppColors.outline,
        outlineVariant: AppColors.outlineVariant,
        scrim: AppColors.scrim,
        inverseSurface: AppColors.inverseSurface,
        onInverseSurface: AppColors.inverseOnSurface,
      ),
      scaffoldBackgroundColor: AppColors.background,
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.background,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: AppColors.onSurface),
        actionsIconTheme: IconThemeData(color: AppColors.onSurface),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: AppColors.surfaceContainerLowest,
        elevation: 8,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: MaterialStateProperty.resolveWith((states) {
          if (states.contains(MaterialState.selected)) {
            return AppTypography.labelSmall.copyWith(
                fontWeight: FontWeight.bold, color: AppColors.primary);
          }
          return AppTypography.labelSmall
              .copyWith(color: AppColors.onSurfaceVariant);
        }),
      ),
      sliderTheme: const SliderThemeData(
        activeTrackColor: AppColors.accentIndigo,
        inactiveTrackColor: AppColors.surfaceContainerHighest,
        thumbColor: AppColors.accentIndigo,
        trackHeight: 2.0,
      ),
      textTheme: TextTheme(
        displayLarge: AppTypography.displayLarge,
        headlineLarge: AppTypography.headlineLarge,
        headlineMedium: AppTypography.headlineMedium,
        bodyLarge: AppTypography.bodyLarge,
        bodyMedium: AppTypography.bodyMedium,
        labelMedium: AppTypography.labelMedium,
        labelSmall: AppTypography.labelSmall,
      ),
      extensions: const [
        MieeSemanticColors.light,
      ],
    );
  }

  /// Midnight Obsidian Dark Theme preserving Miee's `#214ED6` cobalt identity.
  static ThemeData get darkTheme {
    const dark = MieeSemanticColors.dark;
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme(
        brightness: Brightness.dark,
        primary: dark.accentPrimary,
        onPrimary: dark.onPrimary,
        secondary: dark.accentTint,
        onSecondary: dark.onPrimary,
        error: dark.error,
        onError: dark.backgroundPrimary,
        errorContainer: dark.errorContainer,
        onErrorContainer: dark.textPrimary,
        surface: dark.surfaceCard,
        onSurface: dark.textPrimary,
        surfaceContainerLowest: dark.backgroundPrimary,
        surfaceContainerLow: dark.backgroundSecondary,
        surfaceContainer: dark.surfaceCard,
        surfaceContainerHigh: dark.surfaceElevated,
        surfaceContainerHighest: dark.surfaceInput,
        onSurfaceVariant: dark.textSecondary,
        outline: dark.borderSubtle,
        outlineVariant: dark.borderLight,
        scrim: dark.scrim,
        inverseSurface: dark.inverseSurface,
        onInverseSurface: dark.inverseOnSurface,
      ),
      scaffoldBackgroundColor: dark.backgroundPrimary,
      canvasColor: dark.backgroundPrimary,
      cardColor: dark.surfaceCard,
      dividerColor: dark.borderSubtle,
      appBarTheme: AppBarTheme(
        backgroundColor: dark.backgroundPrimary,
        foregroundColor: dark.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: dark.textPrimary),
        actionsIconTheme: IconThemeData(color: dark.textPrimary),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: dark.surfaceElevated,
        elevation: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return AppTypography.labelSmall.copyWith(
              fontWeight: FontWeight.bold,
              color: dark.accentTint,
            );
          }
          return AppTypography.labelSmall.copyWith(
            color: dark.textSecondary,
          );
        }),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: dark.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: dark.surfaceElevated,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dark.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: AppTypography.headlineMedium.copyWith(
          color: dark.textPrimary,
        ),
        contentTextStyle: AppTypography.bodyMedium.copyWith(
          color: dark.textSecondary,
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: dark.accentPrimary,
        inactiveTrackColor: dark.borderSubtle,
        thumbColor: dark.accentTint,
        trackHeight: 2.0,
      ),
      dividerTheme: DividerThemeData(
        color: dark.borderSubtle,
        thickness: 1,
      ),
      textTheme: TextTheme(
        displayLarge:
            AppTypography.displayLarge.copyWith(color: dark.textPrimary),
        headlineLarge:
            AppTypography.headlineLarge.copyWith(color: dark.textPrimary),
        headlineMedium:
            AppTypography.headlineMedium.copyWith(color: dark.textPrimary),
        bodyLarge: AppTypography.bodyLarge.copyWith(color: dark.textPrimary),
        bodyMedium:
            AppTypography.bodyMedium.copyWith(color: dark.textSecondary),
        labelMedium:
            AppTypography.labelMedium.copyWith(color: dark.textPrimary),
        labelSmall:
            AppTypography.labelSmall.copyWith(color: dark.textSecondary),
      ),
      extensions: const [
        MieeSemanticColors.dark,
      ],
    );
  }
}
