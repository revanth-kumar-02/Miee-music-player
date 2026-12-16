import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../auth/presentation/widgets/auth_components.dart';
import '../../../shared/widgets/artist_avatar.dart';
import '../../../shared/widgets/miee_brand_header.dart';
import '../domain/artist_model.dart';
import '../providers/onboarding_providers.dart';
export '../../../shared/widgets/artist_avatar.dart';

/// Recreated Artist & Language Personalization screen strictly matching Stitch:
/// - Mobile: `05_mobile_miee_mobile_language_artist_personalization.html`
/// - Desktop / Web: `08_desktop_miee_web_artist_personalization.html`
class ArtistSelectionPage extends ConsumerStatefulWidget {
  const ArtistSelectionPage({super.key});

  @override
  ConsumerState<ArtistSelectionPage> createState() =>
      _ArtistSelectionPageState();
}

class _ArtistSelectionPageState extends ConsumerState<ArtistSelectionPage> {
  static const Color _selectionCobalt = Color(0xFF214ED6);
  static const double _ringInnerGap = 1.5;
  static const double _ringStrokeWidth = 2.5;
  static const double _ringOverhead = (_ringInnerGap + _ringStrokeWidth) * 2;

  final _searchController = TextEditingController();

  double _horizontalPaddingForWidth(double width) {
    if (width >= 900) return 48.0;
    if (width >= 600) return 28.0;
    if (width >= 380) return 14.0;
    return 12.0;
  }

  double _contentMaxWidth(double width) {
    if (width >= 900) return 1200.0;
    if (width >= 600) return 840.0;
    return 540.0;
  }

  int _gridColumnsForWidth(double maxWidth, {required bool isDesktop}) {
    if (isDesktop || maxWidth >= 820) return 6;
    if (maxWidth >= 680) return 5;
    if (maxWidth >= 560) return 4;
    if (maxWidth < 290) return 2;
    return 3;
  }

  double _crossAxisSpacingForGrid(
      int columns, double maxWidth, bool isDesktop) {
    if (isDesktop) return 16.0;
    if (columns >= 4) return 14.0;
    return maxWidth >= 380 ? 10.0 : 8.0;
  }

  double _portraitDiameterForCell(
    double cellWidth, {
    required int columns,
    required bool isDesktop,
  }) {
    final maxDiameter = (isDesktop || columns >= 6) ? 108.0 : 116.0;
    final maxSafe = (cellWidth - _ringOverhead).floorToDouble();
    if (maxSafe <= 0) return 64.0;
    return maxSafe.clamp(64.0, maxDiameter);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _handleContinue() async {
    final notifier = ref.read(onboardingNotifierProvider.notifier);
    final profile = await notifier.completeOnboarding();
    if (profile != null && mounted) {
      context.go('/home');
    }
  }

  @override
  Widget build(BuildContext context) {
    final onboardingState = ref.watch(onboardingNotifierProvider);
    final notifier = ref.read(onboardingNotifierProvider.notifier);
    final width = MediaQuery.of(context).size.width;
    final isDesktop = width >= 900;
    final horizontalPad = _horizontalPaddingForWidth(width);
    final maxContentWidth = _contentMaxWidth(width);

    return Scaffold(
      backgroundColor: AuthPalette.background,
      body: SafeArea(
        child: Column(
          children: [
            // Top Navigation Bar
            _buildTopBar(
              context,
              screenWidth: width,
              horizontalPad: horizontalPad,
              maxContentWidth: maxContentWidth,
              isDesktop: isDesktop,
            ),

            // Scrollable Content
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  isDesktop ? 24 : 12,
                  horizontalPad,
                  20,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: maxContentWidth,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Header Narrative
                        _buildHeader(onboardingState, isDesktop: isDesktop),
                        const SizedBox(height: 18),

                        // Language Selection Chips
                        _buildLanguageSelector(onboardingState, notifier,
                            isDesktop: isDesktop),
                        const SizedBox(height: 14),

                        // Search Input Across Selected Languages
                        _buildSearchBar(notifier),
                        const SizedBox(height: 12),

                        // Selection Counter Badge
                        _buildCounterBadge(onboardingState),

                        // Error / Max Toast Banner
                        if (onboardingState.errorMessage != null) ...[
                          const SizedBox(height: 10),
                          _buildErrorBanner(onboardingState.errorMessage!),
                        ],
                        const SizedBox(height: 18),

                        // Grouped Artists by Language
                        if (onboardingState.isLoading &&
                            onboardingState.discoveredArtists.isEmpty)
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.all(40.0),
                              child: CircularProgressIndicator(
                                color: AuthPalette.primaryButton,
                              ),
                            ),
                          )
                        else
                          _buildGroupedArtists(
                            onboardingState,
                            notifier,
                            isDesktop: isDesktop,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // Sticky Bottom Continuation Dock
            _buildBottomDock(
              onboardingState,
              screenWidth: width,
              horizontalPad: horizontalPad,
              maxContentWidth: maxContentWidth,
              isDesktop: isDesktop,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopBar(
    BuildContext context, {
    required double screenWidth,
    required double horizontalPad,
    required double maxContentWidth,
    required bool isDesktop,
  }) {
    final isCompact = screenWidth < 360;
    return Container(
      constraints: const BoxConstraints(minHeight: 60),
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPad,
        vertical: 10,
      ),
      decoration: const BoxDecoration(
        color: AuthPalette.background,
        border: Border(
          bottom: BorderSide(color: Color(0xFFE9E8E6), width: 0.8),
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxContentWidth),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const MieeWordmarkDot(
                        fontSize: 20,
                        textColor: AuthPalette.textPrimary,
                        dotColor: AuthPalette.accent,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.5,
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: isCompact ? 6 : 8,
                          vertical: 2.5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFEEEC),
                          borderRadius: BorderRadius.circular(9999),
                        ),
                        child: Text(
                          'AUDIO SETUP',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.6,
                            color: AuthPalette.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Step Indicator
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: isDesktop ? 140 : (isCompact ? 48 : 80),
                        height: 5,
                        decoration: BoxDecoration(
                          color: const Color(0xFFE3E2E0),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: FractionallySizedBox(
                          alignment: Alignment.centerLeft,
                          widthFactor: 0.66,
                          child: Container(
                            decoration: BoxDecoration(
                              color: AuthPalette.primaryButton,
                              borderRadius: BorderRadius.circular(3),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Step 2 of 3',
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AuthPalette.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(OnboardingState state, {required bool isDesktop}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
          decoration: BoxDecoration(
            color: const Color(0xFFFFDADC),
            borderRadius: BorderRadius.circular(9999),
          ),
          child: Text(
            'TUNING ACOUSTIC PROFILE',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.plusJakartaSans(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color: const Color(0xFF4B0014),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          'Which languages do you listen to?',
          style: GoogleFonts.plusJakartaSans(
            fontSize: isDesktop ? 32 : 24,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
            color: AuthPalette.textPrimary,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Select your musical languages, then choose 3 to 5 artists to calibrate your personalized sound sanctuary.',
          style: GoogleFonts.plusJakartaSans(
            fontSize: isDesktop ? 15 : 13.5,
            fontWeight: FontWeight.w400,
            color: AuthPalette.textSecondary,
            height: 1.45,
          ),
        ),
      ],
    );
  }

  Widget _buildLanguageSelector(
      OnboardingState state, OnboardingNotifier notifier,
      {required bool isDesktop}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              flex: 3,
              child: Text(
                'ACTIVE DIALECTS & TRADITIONS',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.8,
                  color: AuthPalette.textSecondary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              flex: 2,
              child: Text(
                'Tap to toggle languages',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 11,
                  color: AuthPalette.textMuted,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          child: Row(
            children: state.supportedLanguages.map((lang) {
              final isSelected = state.selectedLanguages.contains(lang);
              return Padding(
                padding: const EdgeInsets.only(right: 8.0),
                child: InkWell(
                  onTap: () => notifier.toggleLanguage(lang),
                  borderRadius: BorderRadius.circular(9999),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8.5),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? AuthPalette.primaryButton
                          : AuthPalette.cardSurface,
                      borderRadius: BorderRadius.circular(9999),
                      border: Border.all(
                        color: isSelected
                            ? AuthPalette.primaryButton
                            : AuthPalette.cardBorder,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x081A0F12),
                          blurRadius: 4,
                          offset: Offset(0, 1),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isSelected) ...[
                          const Icon(
                            Icons.check_rounded,
                            size: 15,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 5),
                        ],
                        Text(
                          lang,
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 13,
                            fontWeight: isSelected
                                ? FontWeight.w600
                                : FontWeight.w500,
                            color: isSelected
                                ? Colors.white
                                : AuthPalette.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _buildSearchBar(OnboardingNotifier notifier) {
    return Container(
      height: 48,
      decoration: BoxDecoration(
        color: AuthPalette.cardSurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AuthPalette.cardBorder),
        boxShadow: const [
          BoxShadow(
            color: Color(0x081A0F12),
            blurRadius: 6,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: TextField(
        controller: _searchController,
        onChanged: notifier.onSearchChanged,
        style: GoogleFonts.plusJakartaSans(
          fontSize: 14,
          color: AuthPalette.textPrimary,
        ),
        decoration: InputDecoration(
          hintText: 'Search artists across selected languages...',
          hintStyle: GoogleFonts.plusJakartaSans(
            fontSize: 13.5,
            color: AuthPalette.textMuted.withValues(alpha: 0.7),
          ),
          prefixIcon: const Icon(
            Icons.search_rounded,
            color: AuthPalette.textMuted,
            size: 20,
          ),
          suffixIcon: _searchController.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  color: AuthPalette.textMuted,
                  onPressed: () {
                    _searchController.clear();
                    notifier.onSearchChanged('');
                  },
                )
              : null,
          border: InputBorder.none,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
      ),
    );
  }

  Widget _buildCounterBadge(OnboardingState state) {
    final count = state.selectedArtists.length;
    final isReady = count >= 3 && count <= 5;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFF4F3F1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE9E8E6)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.stars_rounded,
                  size: 20,
                  color: isReady
                      ? AuthPalette.primaryButton
                      : AuthPalette.textSecondary,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    state.counterText,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AuthPalette.textPrimary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              state.helperText,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isReady
                    ? AuthPalette.primaryButton
                    : AuthPalette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AuthPalette.errorContainer,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: AuthPalette.errorRed.withValues(alpha: 0.3),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.info_outline_rounded,
            color: AuthPalette.errorRed,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.plusJakartaSans(
                fontSize: 12,
                color: AuthPalette.errorRed,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroupedArtists(
      OnboardingState state, OnboardingNotifier notifier,
      {required bool isDesktop}) {
    final grouped = state.groupedArtists;

    if (grouped.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 40.0),
          child: Column(
            children: [
              const Icon(
                Icons.person_search_rounded,
                size: 48,
                color: AuthPalette.textMuted,
              ),
              const SizedBox(height: 12),
              Text(
                'No artists found for your search',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AuthPalette.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Try selecting another language or clear your search term.',
                style: GoogleFonts.plusJakartaSans(
                  fontSize: 13,
                  color: AuthPalette.textSecondary,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: grouped.entries.map((entry) {
        final language = entry.key;
        final artists = entry.value;

        return Padding(
          padding: const EdgeInsets.only(bottom: 24.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Section Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Flexible(
                          child: Text(
                            '$language Artists',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: AuthPalette.textPrimary,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFEEEC),
                            borderRadius: BorderRadius.circular(9999),
                          ),
                          child: Text(
                            language,
                            style: GoogleFonts.plusJakartaSans(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              color: AuthPalette.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${artists.length} artists',
                    style: GoogleFonts.plusJakartaSans(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: AuthPalette.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Open Spotify-inspired circular artist grid sized to actual available width
              LayoutBuilder(
                builder: (context, constraints) {
                  final cols = _gridColumnsForWidth(
                    constraints.maxWidth,
                    isDesktop: isDesktop,
                  );
                  final crossSpacing = _crossAxisSpacingForGrid(
                    cols,
                    constraints.maxWidth,
                    isDesktop,
                  );
                  final cellWidth =
                      (constraints.maxWidth - crossSpacing * (cols - 1)) / cols;
                  final portraitDiameter = _portraitDiameterForCell(
                    cellWidth,
                    columns: cols,
                    isDesktop: isDesktop,
                  );
                  final portraitRadius = portraitDiameter / 2;
                  final outerDiameter = portraitDiameter + _ringOverhead;
                  final isCompactCell = portraitDiameter < 100.0;
                  final nameFontSize = isCompactCell ? 12.5 : 13.0;
                  const double nameLineHeight = 1.18;
                  final listenerFontSize = isCompactCell ? 10.5 : 11.0;
                  const double listenerLineHeight = 1.2;
                  final textScaler = MediaQuery.textScalerOf(context);
                  final nameTextHeight =
                      textScaler.scale(nameFontSize) * nameLineHeight * 2;
                  final listenerTextHeight =
                      textScaler.scale(listenerFontSize) * listenerLineHeight;
                  final gapAfterPortrait = isCompactCell ? 6.0 : 7.0;
                  const double cardVerticalPad = 6.0;
                  const double gapBetweenTextLines = 2.0;
                  const double lineSafetySlack = 4.0;
                  final mainAxisExtent = (cardVerticalPad +
                          outerDiameter +
                          gapAfterPortrait +
                          nameTextHeight +
                          gapBetweenTextLines +
                          listenerTextHeight +
                          lineSafetySlack)
                      .ceilToDouble();
                  final mainSpacing = isCompactCell
                      ? 14.0
                      : (portraitDiameter >= 112.0 ? 18.0 : 16.0);

                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      mainAxisSpacing: mainSpacing,
                      crossAxisSpacing: crossSpacing,
                      mainAxisExtent: mainAxisExtent,
                    ),
                    itemCount: artists.length,
                    itemBuilder: (context, index) {
                      final artist = artists[index];
                      final isSelected = state.selectedArtists
                          .any((a) => a.id == artist.id);

                      return _buildArtistCard(
                        artist: artist,
                        isSelected: isSelected,
                        portraitRadius: portraitRadius,
                        outerDiameter: outerDiameter,
                        nameFontSize: nameFontSize,
                        listenerFontSize: listenerFontSize,
                        gapAfterPortrait: gapAfterPortrait,
                        onTap: () => notifier.toggleArtist(artist),
                      );
                    },
                  );
                },
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildArtistCard({
    required ArtistModel artist,
    required bool isSelected,
    required double portraitRadius,
    required double outerDiameter,
    required double nameFontSize,
    required double listenerFontSize,
    required double gapAfterPortrait,
    required VoidCallback onTap,
  }) {
    final badgeSize =
        (portraitRadius * 2 * 0.22).roundToDouble().clamp(22.0, 26.0);
    final badgeInset = (outerDiameter * 0.04).clamp(2.0, 5.0);

    return Semantics(
      button: true,
      selected: isSelected,
      label: artist.name,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 4),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.start,
            children: [
              // Circular portrait with exact #214ED6 selection ring & rim checkmark badge
              Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    padding: const EdgeInsets.all(_ringInnerGap),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: isSelected
                            ? _selectionCobalt
                            : Colors.transparent,
                        width: _ringStrokeWidth,
                      ),
                    ),
                    child: ArtistAvatar(
                      name: artist.name,
                      imageUrl: artist.imageUrl,
                      radius: portraitRadius,
                    ),
                  ),
                  if (isSelected)
                    Positioned(
                      top: badgeInset,
                      right: badgeInset,
                      child: Container(
                        width: badgeSize,
                        height: badgeSize,
                        decoration: BoxDecoration(
                          color: _selectionCobalt,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AuthPalette.background,
                            width: 2,
                          ),
                        ),
                        child: Icon(
                          Icons.check_rounded,
                          size: (badgeSize * 0.58).roundToDouble(),
                          color: Colors.white,
                        ),
                      ),
                    ),
                ],
              ),
              SizedBox(height: gapAfterPortrait),

              // Artist Name
              Text(
                artist.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: nameFontSize,
                  height: 1.18,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected
                      ? _selectionCobalt
                      : AuthPalette.textPrimary,
                ),
              ),
              const SizedBox(height: 2),

              // Listener / Artist Label
              Text(
                artist.fanCount > 0
                    ? '${(artist.fanCount / 1000).toStringAsFixed(0)}k listeners'
                    : 'Artist',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  fontSize: listenerFontSize,
                  height: 1.2,
                  color: AuthPalette.textMuted,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomDock(
    OnboardingState state, {
    required double screenWidth,
    required double horizontalPad,
    required double maxContentWidth,
    required bool isDesktop,
  }) {
    final canContinue = state.canContinue;
    final isCompact = screenWidth < 360;

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: horizontalPad,
        vertical: 14,
      ),
      decoration: const BoxDecoration(
        color: AuthPalette.cardSurface,
        border: Border(
          top: BorderSide(color: Color(0xFFE9E8E6), width: 1.0),
        ),
        boxShadow: [
          BoxShadow(
            color: Color(0x0C1A0F12),
            blurRadius: 16,
            offset: Offset(0, -4),
          ),
        ],
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxContentWidth),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Selected Summary
              Expanded(
                flex: 6,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Selected Artists (${state.selectedArtists.length}/5)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AuthPalette.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      canContinue
                          ? 'Profile ready to calibrate'
                          : 'Select 3 to 5 artists to continue',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.plusJakartaSans(
                        fontSize: 11.5,
                        color: canContinue
                            ? AuthPalette.primaryButton
                            : AuthPalette.textMuted,
                        fontWeight:
                            canContinue ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: isCompact ? 8 : 12),

              // Continue CTA
              Flexible(
                flex: 5,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: canContinue ? _handleContinue : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AuthPalette.primaryButton,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: const Color(0xFFE3E2E0),
                        disabledForegroundColor: const Color(0xFF897173),
                        elevation: 0,
                        padding: EdgeInsets.symmetric(
                          horizontal: isCompact ? 16 : 24,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(9999),
                        ),
                      ),
                      child: state.isSaving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Continue to Miee',
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: isCompact ? 13 : 14,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 16,
                                ),
                              ],
                            ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
