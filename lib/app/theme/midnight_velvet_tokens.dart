import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Design tokens for the Miee Desktop "Midnight Velvet" visual specification.
///
/// 100% solid opaque surfaces — zero translucent glassmorphism, zero gradients,
/// and zero neon glow halos.
class MidnightVelvetTokens {
  MidnightVelvetTokens._();

  // --- Solid Opaque Surfaces & Canvas ---
  static const Color canvasBase = Color(0xFF0D0C0F);
  static const Color surfaceSidebar = Color(0xFF121115);
  static const Color surfacePrimary = Color(0xFF16141A);
  static const Color surfaceElevated = Color(0xFF1E1B23);
  static const Color surfaceActive = Color(0xFF26222C);
  static const Color surfaceRecessed = Color(0xFF0A090C);

  // --- Structural Hairlines & Focus Borders ---
  static const Color borderSubtle = Color(0xFF24212A);
  static const Color borderStrong = Color(0xFF35303D);
  static const Color borderFocus = Color(0xFFD8A86E);

  // --- Brand & Studio Accents ---
  static const Color velvetCrimson = Color(0xFFC93B56);
  static const Color velvetCrimsonHover = Color(0xFFDA4C67);
  static const Color velvetCrimsonPressed = Color(0xFFA92D45);
  static const Color velvetCrimsonTint = Color(0xFF28151B);
  static const Color warmChampagne = Color(0xFFD8A86E);

  // --- Text Hierarchy ---
  static const Color textPrimary = Color(0xFFF3EFEA);
  static const Color textSecondary = Color(0xFFABA49D);
  static const Color textMuted = Color(0xFF8A837C);
  static const Color textDisabled = Color(0xFF5C5753);
  static const Color onAccent = Color(0xFFFAF7F4);

  // --- Semantic & Artwork Fallback ---
  static const Color statusSuccess = Color(0xFF4F9D69);
  static const Color statusWarning = Color(0xFFD49B4B);
  static const Color statusError = Color(0xFFD95353);
  static const Color errorContainer = Color(0xFF2B1618);
  static const Color artworkFallbackBg = Color(0xFF1B1821);

  // --- Radii ---
  static const double radiusXs = 4.0;
  static const double radiusSm = 6.0;
  static const double radiusMd = 8.0;
  static const double radiusLg = 12.0;
  static const double radiusFull = 999.0;

  // --- Typography Scale (Newsreader + Plus Jakarta Sans + JetBrains Mono) ---
  static TextStyle get displayHero => GoogleFonts.newsreader(
        fontSize: 32,
        fontWeight: FontWeight.w500,
        height: 1.15,
        letterSpacing: -0.6,
        color: textPrimary,
      );

  static TextStyle get pageTitle => GoogleFonts.newsreader(
        fontSize: 26,
        fontWeight: FontWeight.w500,
        height: 1.20,
        letterSpacing: -0.4,
        color: textPrimary,
      );

  static TextStyle get sectionTitle => GoogleFonts.plusJakartaSans(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        height: 1.25,
        letterSpacing: -0.2,
        color: textPrimary,
      );

  static TextStyle get cardTitle => GoogleFonts.plusJakartaSans(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        height: 1.30,
        letterSpacing: -0.1,
        color: textPrimary,
      );

  static TextStyle get bodyMedium => GoogleFonts.plusJakartaSans(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.45,
        letterSpacing: 0.0,
        color: textSecondary,
      );

  static TextStyle get bodySmall => GoogleFonts.plusJakartaSans(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        height: 1.40,
        letterSpacing: 0.0,
        color: textSecondary,
      );

  static TextStyle get labelMicro => GoogleFonts.plusJakartaSans(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        height: 1.20,
        letterSpacing: 0.6,
        color: textMuted,
      );

  static TextStyle get monoTime => GoogleFonts.jetBrainsMono(
        fontSize: 11.5,
        fontWeight: FontWeight.w500,
        height: 1.20,
        letterSpacing: 0.0,
        color: textMuted,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  static TextStyle get monoBadge => GoogleFonts.jetBrainsMono(
        fontSize: 10,
        fontWeight: FontWeight.w600,
        height: 1.20,
        letterSpacing: 0.5,
        color: textSecondary,
        fontFeatures: const [FontFeature.tabularFigures()],
      );

  // --- Complete Material 3 Dark Theme for Desktop Midnight Velvet ---
  static ThemeData get darkTheme => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: canvasBase,
        canvasColor: canvasBase,
        cardColor: surfacePrimary,
        dividerColor: borderSubtle,
        colorScheme: const ColorScheme.dark(
          primary: velvetCrimson,
          onPrimary: onAccent,
          secondary: warmChampagne,
          onSecondary: canvasBase,
          surface: surfacePrimary,
          onSurface: textPrimary,
          onSurfaceVariant: textSecondary,
          surfaceContainerLowest: surfaceRecessed,
          surfaceContainerLow: surfaceSidebar,
          surfaceContainer: surfacePrimary,
          surfaceContainerHigh: surfaceElevated,
          surfaceContainerHighest: surfaceActive,
          error: statusError,
          onError: onAccent,
          errorContainer: errorContainer,
          outline: borderSubtle,
          outlineVariant: borderStrong,
        ),
        appBarTheme: AppBarTheme(
          backgroundColor: canvasBase,
          elevation: 0,
          scrolledUnderElevation: 0,
          iconTheme: const IconThemeData(color: textPrimary),
          titleTextStyle: pageTitle,
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: surfaceElevated,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusLg),
            side: const BorderSide(color: borderStrong),
          ),
        ),
        scrollbarTheme: ScrollbarThemeData(
          thumbVisibility: WidgetStateProperty.all(false),
          thickness: WidgetStateProperty.all(6.0),
          radius: const Radius.circular(radiusFull),
          thumbColor: WidgetStateProperty.resolveWith(
            (states) => (states.contains(WidgetState.hovered) ||
                    states.contains(WidgetState.dragged))
                ? borderStrong
                : textDisabled,
          ),
        ),
        snackBarTheme: SnackBarThemeData(
          backgroundColor: surfaceElevated,
          contentTextStyle: bodyMedium.copyWith(color: textPrimary),
          actionTextColor: warmChampagne,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(radiusMd),
            side: const BorderSide(color: borderStrong),
          ),
        ),
        dividerTheme: const DividerThemeData(
          color: borderSubtle,
          thickness: 1,
          space: 1,
        ),
        textTheme: TextTheme(
          displayLarge: displayHero,
          displayMedium: pageTitle,
          titleLarge: sectionTitle,
          titleMedium: cardTitle,
          bodyLarge: bodyMedium.copyWith(color: textPrimary, fontSize: 15),
          bodyMedium: bodyMedium,
          bodySmall: bodySmall,
          labelMedium: labelMicro,
          labelSmall: labelMicro,
        ),
      );

  // ===========================================================================
  // Temporary @Deprecated Compatibility Aliases (M2/M3/M4 Migration Bridge)
  // Mapped strictly to opaque Midnight Velvet dark tokens — zero shadows/blur.
  // ===========================================================================

  @Deprecated('Use canvasBase instead')
  static const Color desktopCanvas = canvasBase;

  @Deprecated('Use surfaceSidebar instead')
  static const Color desktopSidebar = surfaceSidebar;

  @Deprecated('Use surfacePrimary instead')
  static const Color desktopSurface = surfacePrimary;

  @Deprecated('Use surfaceElevated instead')
  static const Color desktopSurfaceHover = surfaceElevated;

  @Deprecated('Use surfaceElevated instead')
  static const Color desktopSurfaceElevated = surfaceElevated;

  @Deprecated('Use surfacePrimary instead')
  static const Color desktopDockBar = surfacePrimary;

  @Deprecated('Use borderSubtle instead')
  static const Color desktopBorder = borderSubtle;

  @Deprecated('Use borderStrong instead')
  static const Color desktopBorderStrong = borderStrong;

  @Deprecated('Use velvetCrimson instead')
  static const Color desktopChampagne = velvetCrimson;

  @Deprecated('Use velvetCrimsonHover instead')
  static const Color desktopChampagneMuted = velvetCrimsonHover;

  @Deprecated('Use textPrimary instead')
  static const Color desktopTextPrimary = textPrimary;

  @Deprecated('Use textSecondary instead')
  static const Color desktopTextSecondary = textSecondary;

  @Deprecated('Use textMuted instead')
  static const Color desktopTextMuted = textMuted;

  @Deprecated('Use onAccent instead')
  static const Color desktopOnAccent = onAccent;

  @Deprecated('Use surfaceSidebar instead')
  static const Color surfaceLayer1 = surfaceSidebar;

  @Deprecated('Use surfacePrimary instead')
  static const Color surfaceCard = surfacePrimary;

  @Deprecated('Use surfaceElevated instead')
  static const Color surfaceCardHover = surfaceElevated;

  @Deprecated('Use borderSubtle instead')
  static const Color hairlineRim = borderSubtle;

  @Deprecated('Use borderStrong instead')
  static const Color hairlineRimHighlight = borderStrong;

  @Deprecated('Use borderSubtle instead')
  static const Color hairlineRimSubtle = borderSubtle;

  @Deprecated('Use velvetCrimson instead')
  static const Color primaryEmber = velvetCrimson;

  @Deprecated('Use warmChampagne instead')
  static const Color amberChampagne = warmChampagne;

  @Deprecated('Use statusSuccess instead')
  static const Color emeraldStream = statusSuccess;

  @Deprecated('Use velvetCrimsonTint instead')
  static const Color glowEmberLow = velvetCrimsonTint;

  @Deprecated('Use velvetCrimsonTint instead')
  static const Color glowEmberMid = velvetCrimsonTint;

  @Deprecated('Use surfaceActive instead')
  static const Color glowAmberLow = surfaceActive;

  @Deprecated('Use textPrimary instead')
  static const Color textDisplay = textPrimary;

  @Deprecated('DesktopSidebar defines responsive rail width directly')
  static const double consoleRailWidth = 220.0;

  @Deprecated('DesktopPageHeader defines header height directly')
  static const double telemetryHeaderHeight = 56.0;

  @Deprecated('DesktopPlayerBar height is 80px docked')
  static const double masterDeckHeight = 80.0;

  @Deprecated('DesktopPlayerBar is docked with zero bottom margin')
  static const double masterDeckBottomMargin = 0.0;

  @Deprecated('Glassmorphism blur is removed in Midnight Velvet')
  static const double glassBlurSigma = 0.0;

  @Deprecated('Use displayHero instead')
  static TextStyle get fontDisplayLarge => displayHero;

  @Deprecated('Use pageTitle instead')
  static TextStyle get fontDisplayMedium => pageTitle;

  @Deprecated('Use sectionTitle instead')
  static TextStyle get fontSectionTitle => sectionTitle;

  @Deprecated('Use bodyMedium instead')
  static TextStyle get fontBodyMedium => bodyMedium;

  @Deprecated('Use labelMicro instead')
  static TextStyle get fontLabelSmall => labelMicro;

  @Deprecated('Use monoTime instead')
  static TextStyle get fontMonoTimecode => monoTime;

  @Deprecated('Use monoBadge instead')
  static TextStyle get fontMonoTelemetry => monoBadge;

  @Deprecated('Use opaque BoxDecoration with surfacePrimary and borderSubtle')
  static BoxDecoration glassPanel({
    double radius = radiusMd,
    Color surfaceColor = surfacePrimary,
    Color borderColor = borderSubtle,
    List<BoxShadow>? shadows,
  }) {
    return BoxDecoration(
      color: surfaceColor,
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: borderColor, width: 1.0),
    );
  }

  @Deprecated('Use opaque BoxDecoration with velvetCrimson / velvetCrimsonHover')
  static BoxDecoration emberButton({
    double radius = radiusFull,
    bool isHovered = false,
  }) {
    return BoxDecoration(
      color: isHovered ? velvetCrimsonHover : velvetCrimson,
      borderRadius: BorderRadius.circular(radius),
    );
  }
}
