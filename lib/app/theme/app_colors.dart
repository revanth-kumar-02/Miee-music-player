import 'package:flutter/material.dart';

/// Design system color constants for Miee — Nordic Cobalt Identity.
///
/// Strictly reproduces the locked Nordic Cobalt reference design:
/// - Chalk White: `#F6F6F4`
/// - Electric Cobalt: `#1D4ED8`
/// - Cobalt Blue: `#2563EB`
/// - Dense Obsidian: `#131416`
/// - Pale Concrete: `#E8E8E2`
/// - Industrial Steel: `#64748B`
abstract class AppColors {
  // ── Locked Nordic Cobalt Palette Tokens ────────────────────────────────────
  /// Chalk White canvas background: `#F6F6F4`
  static const Color chalkWhite = Color(0xFFF6F6F4);

  /// Electric Cobalt primary brand accent: `#1D4ED8`
  static const Color electricCobalt = Color(0xFF1D4ED8);

  /// Cobalt Blue alternate primary / hover / highlight: `#2563EB`
  static const Color cobaltBlue = Color(0xFF2563EB);

  /// Dense Obsidian deep typography, dark cards, icons: `#131416`
  static const Color denseObsidian = Color(0xFF131416);

  /// Pale Concrete secondary cards, unselected pills, search field: `#E8E8E2`
  static const Color paleConcrete = Color(0xFFE8E8E2);

  /// Industrial Steel secondary text, unselected icons, metadata: `#64748B`
  static const Color industrialSteel = Color(0xFF64748B);

  /// Pure White for elevated card surfaces, dock backing: `#FFFFFF`
  static const Color white = Color(0xFFFFFFFF);

  // ── Backward-Compatible Semantic Mappings ──────────────────────────────────
  /// Legacy mapping for vanillaCream -> Chalk White
  static const Color vanillaCream = chalkWhite;

  /// Legacy mapping for cocoaPlum -> Dense Obsidian
  static const Color cocoaPlum = denseObsidian;

  /// Legacy mapping for dustyRose -> Electric Cobalt
  static const Color dustyRose = electricCobalt;

  /// Legacy mapping for softClay -> Pale Concrete
  static const Color softClay = paleConcrete;

  /// Legacy mapping for oatBeige -> Pale Concrete / divider
  static const Color oatBeige = Color(0xFFE2E2DC);

  /// Legacy mapping for mutedMauve -> Industrial Steel
  static const Color mutedMauve = industrialSteel;

  // ── Semantic Token Mappings ────────────────────────────────────────────────
  /// Base canvas background: Chalk White
  static const Color background = chalkWhite;

  /// Surface dim / border tint
  static const Color surfaceDim = Color(0xFFDFDFD8);

  /// Pure white / bright surface
  static const Color surfaceBright = white;

  /// Elevated surface lowest
  static const Color surfaceContainerLowest = white;

  /// Surface container low (Chalk White tint)
  static const Color surfaceContainerLow = Color(0xFFF9F9F8);

  /// Standard surface container: Pale Concrete
  static const Color surfaceContainer = paleConcrete;

  /// Surface container high
  static const Color surfaceContainerHigh = Color(0xFFE2E2DC);

  /// Surface container highest: Pale Concrete
  static const Color surfaceContainerHighest = paleConcrete;

  /// Primary text / main typography color: Dense Obsidian
  static const Color onSurface = denseObsidian;
  static const Color onBackground = denseObsidian;

  /// Secondary text / metadata color: Industrial Steel
  static const Color onSurfaceVariant = industrialSteel;

  /// Primary action / accent color: Electric Cobalt
  static const Color primary = electricCobalt;

  /// Secondary brand color: Cobalt Blue
  static const Color secondary = cobaltBlue;

  /// Text on primary elements: White
  static const Color onPrimary = white;
  static const Color onSecondary = white;

  /// Active accent: Electric Cobalt
  static const Color accentIndigo = electricCobalt;

  /// Outline border color: Pale Concrete / hairline
  static const Color outline = Color(0xFFE2E2DC);

  /// Light outline border color
  static const Color outlineVariant = Color(0xFFEDEDE8);

  /// Inverse surface (Dense Obsidian dark surfaces)
  static const Color inverseSurface = denseObsidian;

  /// Light text on inverse surface: Chalk White
  static const Color inverseOnSurface = chalkWhite;

  /// Error color
  static const Color error = Color(0xFFBA1A1A);

  /// Error container background
  static const Color errorContainer = Color(0xFFFFDAD6);

  /// Text on error container
  static const Color onError = white;

  /// Semi-transparent overlays
  static const Color scrim = Color(0x66131416);
}

/// Theme-aware semantic color tokens for Miee Light & Midnight Obsidian Dark Mode.
@immutable
class MieeSemanticColors extends ThemeExtension<MieeSemanticColors> {
  final Color backgroundPrimary;
  final Color backgroundSecondary;
  final Color backgroundWarm;
  final Color surfaceCard;
  final Color surfaceElevated;
  final Color surfaceInput;
  final Color textPrimary;
  final Color textSecondary;
  final Color textMuted;
  final Color borderSubtle;
  final Color borderLight;
  final Color accentPrimary;
  final Color accentCobalt;
  final Color accentTint;
  final Color accentSubtleBg;
  final Color onPrimary;
  final Color error;
  final Color errorContainer;
  final Color scrim;
  final Color inverseSurface;
  final Color inverseOnSurface;

  const MieeSemanticColors({
    required this.backgroundPrimary,
    required this.backgroundSecondary,
    required this.backgroundWarm,
    required this.surfaceCard,
    required this.surfaceElevated,
    required this.surfaceInput,
    required this.textPrimary,
    required this.textSecondary,
    required this.textMuted,
    required this.borderSubtle,
    required this.borderLight,
    required this.accentPrimary,
    required this.accentCobalt,
    required this.accentTint,
    required this.accentSubtleBg,
    required this.onPrimary,
    required this.error,
    required this.errorContainer,
    required this.scrim,
    required this.inverseSurface,
    required this.inverseOnSurface,
  });

  static const MieeSemanticColors light = MieeSemanticColors(
    backgroundPrimary: AppColors.chalkWhite,
    backgroundSecondary: AppColors.surfaceContainerLow,
    backgroundWarm: Color(0xFFFAF8F5),
    surfaceCard: AppColors.white,
    surfaceElevated: AppColors.white,
    surfaceInput: AppColors.paleConcrete,
    textPrimary: AppColors.denseObsidian,
    textSecondary: AppColors.industrialSteel,
    textMuted: Color(0xFF94A3B8),
    borderSubtle: AppColors.outline,
    borderLight: AppColors.outlineVariant,
    accentPrimary: AppColors.electricCobalt,
    accentCobalt: Color(0xFF214ED6),
    accentTint: AppColors.electricCobalt,
    accentSubtleBg: Color(0x141D4ED8),
    onPrimary: AppColors.white,
    error: AppColors.error,
    errorContainer: AppColors.errorContainer,
    scrim: AppColors.scrim,
    inverseSurface: AppColors.denseObsidian,
    inverseOnSurface: AppColors.chalkWhite,
  );

  static const MieeSemanticColors dark = MieeSemanticColors(
    backgroundPrimary: Color(0xFF0B0C0F),
    backgroundSecondary: Color(0xFF121419),
    backgroundWarm: Color(0xFF0E1015),
    surfaceCard: Color(0xFF161920),
    surfaceElevated: Color(0xFF1E222B),
    surfaceInput: Color(0xFF1B1E26),
    textPrimary: Color(0xFFF4F5F7),
    textSecondary: Color(0xFF9CA3AF),
    textMuted: Color(0xFF6B7280),
    borderSubtle: Color(0xFF262A35),
    borderLight: Color(0xFF1F232D),
    accentPrimary: Color(0xFF214ED6),
    accentCobalt: Color(0xFF214ED6),
    accentTint: Color(0xFF4C74F0),
    accentSubtleBg: Color(0x2E214ED6),
    onPrimary: Color(0xFFFFFFFF),
    error: Color(0xFFF87171),
    errorContainer: Color(0xFF451A1A),
    scrim: Color(0x99000000),
    inverseSurface: Color(0xFF1E222B),
    inverseOnSurface: Color(0xFFF4F5F7),
  );

  @override
  MieeSemanticColors copyWith({
    Color? backgroundPrimary,
    Color? backgroundSecondary,
    Color? backgroundWarm,
    Color? surfaceCard,
    Color? surfaceElevated,
    Color? surfaceInput,
    Color? textPrimary,
    Color? textSecondary,
    Color? textMuted,
    Color? borderSubtle,
    Color? borderLight,
    Color? accentPrimary,
    Color? accentCobalt,
    Color? accentTint,
    Color? accentSubtleBg,
    Color? onPrimary,
    Color? error,
    Color? errorContainer,
    Color? scrim,
    Color? inverseSurface,
    Color? inverseOnSurface,
  }) {
    return MieeSemanticColors(
      backgroundPrimary: backgroundPrimary ?? this.backgroundPrimary,
      backgroundSecondary: backgroundSecondary ?? this.backgroundSecondary,
      backgroundWarm: backgroundWarm ?? this.backgroundWarm,
      surfaceCard: surfaceCard ?? this.surfaceCard,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      surfaceInput: surfaceInput ?? this.surfaceInput,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      borderSubtle: borderSubtle ?? this.borderSubtle,
      borderLight: borderLight ?? this.borderLight,
      accentPrimary: accentPrimary ?? this.accentPrimary,
      accentCobalt: accentCobalt ?? this.accentCobalt,
      accentTint: accentTint ?? this.accentTint,
      accentSubtleBg: accentSubtleBg ?? this.accentSubtleBg,
      onPrimary: onPrimary ?? this.onPrimary,
      error: error ?? this.error,
      errorContainer: errorContainer ?? this.errorContainer,
      scrim: scrim ?? this.scrim,
      inverseSurface: inverseSurface ?? this.inverseSurface,
      inverseOnSurface: inverseOnSurface ?? this.inverseOnSurface,
    );
  }

  @override
  MieeSemanticColors lerp(
    covariant ThemeExtension<MieeSemanticColors>? other,
    double t,
  ) {
    if (other is! MieeSemanticColors) return this;
    return MieeSemanticColors(
      backgroundPrimary:
          Color.lerp(backgroundPrimary, other.backgroundPrimary, t)!,
      backgroundSecondary:
          Color.lerp(backgroundSecondary, other.backgroundSecondary, t)!,
      backgroundWarm: Color.lerp(backgroundWarm, other.backgroundWarm, t)!,
      surfaceCard: Color.lerp(surfaceCard, other.surfaceCard, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceInput: Color.lerp(surfaceInput, other.surfaceInput, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      borderLight: Color.lerp(borderLight, other.borderLight, t)!,
      accentPrimary: Color.lerp(accentPrimary, other.accentPrimary, t)!,
      accentCobalt: Color.lerp(accentCobalt, other.accentCobalt, t)!,
      accentTint: Color.lerp(accentTint, other.accentTint, t)!,
      accentSubtleBg: Color.lerp(accentSubtleBg, other.accentSubtleBg, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      error: Color.lerp(error, other.error, t)!,
      errorContainer: Color.lerp(errorContainer, other.errorContainer, t)!,
      scrim: Color.lerp(scrim, other.scrim, t)!,
      inverseSurface: Color.lerp(inverseSurface, other.inverseSurface, t)!,
      inverseOnSurface:
          Color.lerp(inverseOnSurface, other.inverseOnSurface, t)!,
    );
  }
}

/// Concise theme-aware helper on [BuildContext].
extension MieeThemeContext on BuildContext {
  MieeSemanticColors get colors {
    final ext = Theme.of(this).extension<MieeSemanticColors>();
    if (ext != null) return ext;
    return Theme.of(this).brightness == Brightness.dark
        ? MieeSemanticColors.dark
        : MieeSemanticColors.light;
  }

  bool get isDarkMode => Theme.of(this).brightness == Brightness.dark;
}
