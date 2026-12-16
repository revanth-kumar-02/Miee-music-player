import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/theme/app_colors.dart';
import '../../../shared/widgets/artist_avatar.dart';
import '../domain/artist_model.dart';
import '../providers/onboarding_providers.dart';
export '../../../shared/widgets/artist_avatar.dart';

/// Favourite Artists onboarding screen combining Spotify's clean, portrait-first
/// mobile composition with Miee's visual identity (`#FAF8F5`, `#111111`,
/// `#214ED6`, `Satoshi`). Preserves the 6-column desktop layout.
class ArtistSelectionPage extends ConsumerStatefulWidget {
  const ArtistSelectionPage({super.key});

  @override
  ConsumerState<ArtistSelectionPage> createState() =>
      _ArtistSelectionPageState();
}

class _ArtistSelectionPageState extends ConsumerState<ArtistSelectionPage> {
  Color get _bgColor =>
      context.isDarkMode ? context.colors.backgroundPrimary : const Color(0xFFFAF8F5);
  Color get _textPrimary =>
      context.isDarkMode ? context.colors.textPrimary : const Color(0xFF111111);
  Color get _textSecondary =>
      context.isDarkMode ? context.colors.textSecondary : const Color(0xFF5C5B58);
  Color get _textMuted =>
      context.isDarkMode ? context.colors.textMuted : const Color(0xFF757470);
  Color get _surfaceColor =>
      context.isDarkMode ? context.colors.surfaceCard : const Color(0xFFFFFFFF);
  Color get _borderColor =>
      context.isDarkMode ? context.colors.borderSubtle : const Color(0xFFE6E3DD);
  Color get _selectionCobalt => const Color(0xFF214ED6);
  Color get _errorRed =>
      context.isDarkMode ? context.colors.error : const Color(0xFFB3261E);
  Color get _errorContainer =>
      context.isDarkMode ? context.colors.errorContainer : const Color(0xFFFDECEC);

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

  TextStyle _satoshi({
    required double fontSize,
    FontWeight fontWeight = FontWeight.w500,
    Color? color,
    double? height,
    double? letterSpacing,
  }) {
    return TextStyle(
      fontFamily: 'Satoshi',
      fontSize: fontSize,
      fontWeight: fontWeight,
      color: color ?? _textPrimary,
      height: height,
      letterSpacing: letterSpacing,
    );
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

  void _openLanguageFilterSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _bgColor,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        return Consumer(
          builder: (context, sheetRef, _) {
            final state = sheetRef.watch(onboardingNotifierProvider);
            final notifier = sheetRef.read(onboardingNotifierProvider.notifier);
            final isAll = state.isAllLanguagesSelected;

            return SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: _borderColor,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Filter by language',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: _satoshi(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                            ),
                          ),
                        ),
                        if (!isAll)
                          TextButton(
                            onPressed: notifier.clearLanguageFilters,
                            style: TextButton.styleFrom(
                              foregroundColor: _selectionCobalt,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              minimumSize: const Size(44, 36),
                            ),
                            child: Text(
                              'Clear',
                              style: _satoshi(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: _selectionCobalt,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _buildFilterChip(
                          label: 'All',
                          isSelected: isAll,
                          onTap: () => notifier.setLanguage('All'),
                        ),
                        ...state.supportedLanguages.map((lang) {
                          final selected = !isAll &&
                              state.selectedLanguages.contains(lang);
                          return _buildFilterChip(
                            label: lang,
                            isSelected: selected,
                            onTap: () {
                              if (isAll) {
                                notifier.setLanguage(lang);
                              } else {
                                notifier.toggleLanguage(lang);
                              }
                            },
                          );
                        }),
                      ],
                    ),
                    const SizedBox(height: 18),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        onPressed: () => Navigator.of(sheetContext).pop(),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _selectionCobalt,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9999),
                          ),
                        ),
                        child: Text(
                          'Done',
                          style: _satoshi(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildFilterChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9999),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: isSelected ? _selectionCobalt : _surfaceColor,
          borderRadius: BorderRadius.circular(9999),
          border: Border.all(
            color: isSelected ? _selectionCobalt : _borderColor,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isSelected) ...[
              const Icon(Icons.check_rounded, size: 15, color: Colors.white),
              const SizedBox(width: 5),
            ],
            Text(
              label,
              style: _satoshi(
                fontSize: 13.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? Colors.white : _textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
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
      backgroundColor: _bgColor,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                padding: EdgeInsets.fromLTRB(
                  horizontalPad,
                  isDesktop ? 28 : 16,
                  horizontalPad,
                  20,
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxContentWidth),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildHeadline(width: width, isDesktop: isDesktop),
                        SizedBox(height: isDesktop ? 20 : 14),
                        _buildSearchRow(
                          onboardingState,
                          notifier,
                          isDesktop: isDesktop,
                        ),
                        if (isDesktop) ...[
                          const SizedBox(height: 14),
                          _buildDesktopLanguageChips(
                            onboardingState,
                            notifier,
                          ),
                        ] else if (!onboardingState.isAllLanguagesSelected) ...[
                          const SizedBox(height: 10),
                          _buildActiveFilterSummary(onboardingState, notifier),
                        ],
                        if (onboardingState.errorMessage != null) ...[
                          const SizedBox(height: 12),
                          _buildErrorBanner(onboardingState.errorMessage!),
                        ],
                        SizedBox(height: isDesktop ? 22 : 18),
                        if (onboardingState.isLoading &&
                            onboardingState.discoveredArtists.isEmpty)
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.all(40.0),
                              child: CircularProgressIndicator(
                                color: _selectionCobalt,
                              ),
                            ),
                          )
                        else if (isDesktop)
                          _buildDesktopGroupedArtists(
                            onboardingState,
                            notifier,
                          )
                        else
                          _buildUnifiedMobileGrid(
                            onboardingState,
                            notifier,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            _buildBottomDock(
              onboardingState,
              screenWidth: width,
              horizontalPad: horizontalPad,
              maxContentWidth: maxContentWidth,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeadline({required double width, required bool isDesktop}) {
    final fontSize = isDesktop ? 34.0 : (width < 360 ? 25.0 : 29.0);
    return Text(
      'Choose 5 or more artists you like.',
      style: _satoshi(
        fontSize: fontSize,
        fontWeight: FontWeight.w800,
        color: _textPrimary,
        height: 1.12,
        letterSpacing: -0.6,
      ),
    );
  }

  Widget _buildSearchRow(
    OnboardingState state,
    OnboardingNotifier notifier, {
    required bool isDesktop,
  }) {
    final isFiltered = !state.isAllLanguagesSelected;

    return Row(
      children: [
        Expanded(
          child: Container(
            height: 48,
            decoration: BoxDecoration(
              color: _surfaceColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _borderColor),
            ),
            child: TextField(
              controller: _searchController,
              onChanged: notifier.onSearchChanged,
              style: _satoshi(
                fontSize: 15,
                fontWeight: FontWeight.w500,
                color: _textPrimary,
              ),
              decoration: InputDecoration(
                hintText: 'Search artists',
                hintStyle: _satoshi(
                  fontSize: 15,
                  fontWeight: FontWeight.w400,
                  color: _textMuted,
                ),
                prefixIcon: const Icon(
                  Icons.search_rounded,
                  color: _textPrimary,
                  size: 22,
                ),
                suffixIcon: _searchController.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded, size: 18),
                        color: _textMuted,
                        onPressed: () {
                          _searchController.clear();
                          notifier.onSearchChanged('');
                        },
                      )
                    : null,
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
              ),
            ),
          ),
        ),
        if (!isDesktop) ...[
          const SizedBox(width: 10),
          Semantics(
            button: true,
            label: 'Filter artists by language',
            child: InkWell(
              key: const Key('language_filter_button'),
              onTap: _openLanguageFilterSheet,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: isFiltered ? _selectionCobalt : _surfaceColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isFiltered ? _selectionCobalt : _borderColor,
                  ),
                ),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Icon(
                      Icons.tune_rounded,
                      size: 21,
                      color: isFiltered ? Colors.white : _textPrimary,
                    ),
                    if (isFiltered)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          width: 7,
                          height: 7,
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildActiveFilterSummary(
    OnboardingState state,
    OnboardingNotifier notifier,
  ) {
    final activeLabels = state.supportedLanguages
        .where(state.selectedLanguages.contains)
        .toList();

    return Row(
      children: [
        Expanded(
          child: Text(
            'Languages: ${activeLabels.join(', ')}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _satoshi(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: _textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: notifier.clearLanguageFilters,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Text(
              'Clear',
              style: _satoshi(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: _selectionCobalt,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktopLanguageChips(
    OnboardingState state,
    OnboardingNotifier notifier,
  ) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      physics: const BouncingScrollPhysics(),
      child: Row(
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: _buildFilterChip(
              label: 'All',
              isSelected: state.isAllLanguagesSelected,
              onTap: () => notifier.setLanguage('All'),
            ),
          ),
          ...state.supportedLanguages.map((lang) {
            final isSelected = state.selectedLanguages.contains(lang);
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _buildFilterChip(
                label: lang,
                isSelected: isSelected,
                onTap: () => notifier.toggleLanguage(lang),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _errorContainer,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _errorRed.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          const Icon(Icons.info_outline_rounded, color: _errorRed, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: _satoshi(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: _errorRed,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptySearchState() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 44),
        child: Column(
          children: [
            const Icon(
              Icons.person_search_rounded,
              size: 44,
              color: _textMuted,
            ),
            const SizedBox(height: 10),
            Text(
              'No artists found',
              style: _satoshi(
                fontSize: 15,
                fontWeight: FontWeight.w700,
                color: _textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Try another language filter or search term.',
              style: _satoshi(
                fontSize: 13,
                fontWeight: FontWeight.w400,
                color: _textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUnifiedMobileGrid(
    OnboardingState state,
    OnboardingNotifier notifier,
  ) {
    final artists = state.filteredArtists;
    if (artists.isEmpty) {
      return _buildEmptySearchState();
    }
    return _buildArtistGrid(
      artists: artists,
      state: state,
      notifier: notifier,
      isDesktop: false,
    );
  }

  Widget _buildDesktopGroupedArtists(
    OnboardingState state,
    OnboardingNotifier notifier,
  ) {
    final grouped = state.groupedArtists;
    if (grouped.isEmpty) {
      return _buildEmptySearchState();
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '$language Artists',
                    style: _satoshi(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  Text(
                    '${artists.length} artists',
                    style: _satoshi(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: _textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _buildArtistGrid(
                artists: artists,
                state: state,
                notifier: notifier,
                isDesktop: true,
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildArtistGrid({
    required List<ArtistModel> artists,
    required OnboardingState state,
    required OnboardingNotifier notifier,
    required bool isDesktop,
  }) {
    return LayoutBuilder(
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
        final textScaler = MediaQuery.textScalerOf(context);
        final nameTextHeight =
            textScaler.scale(nameFontSize) * nameLineHeight * 2;
        final gapAfterPortrait = isCompactCell ? 6.0 : 8.0;
        const double cardVerticalPad = 6.0;
        const double lineSafetySlack = 4.0;
        final mainAxisExtent = (cardVerticalPad +
                outerDiameter +
                gapAfterPortrait +
                nameTextHeight +
                lineSafetySlack)
            .ceilToDouble();
        final mainSpacing =
            isCompactCell ? 14.0 : (portraitDiameter >= 112.0 ? 18.0 : 16.0);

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
            final isSelected =
                state.selectedArtists.any((a) => a.id == artist.id);

            return _buildArtistCard(
              artist: artist,
              isSelected: isSelected,
              portraitRadius: portraitRadius,
              outerDiameter: outerDiameter,
              nameFontSize: nameFontSize,
              gapAfterPortrait: gapAfterPortrait,
              onTap: () => notifier.toggleArtist(artist),
            );
          },
        );
      },
    );
  }

  Widget _buildArtistCard({
    required ArtistModel artist,
    required bool isSelected,
    required double portraitRadius,
    required double outerDiameter,
    required double nameFontSize,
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
                            color: _bgColor,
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
              Text(
                artist.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: _satoshi(
                  fontSize: nameFontSize,
                  height: 1.18,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected ? _selectionCobalt : _textPrimary,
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
  }) {
    final canContinue = state.canContinue;
    final isCompact = screenWidth < 360;

    return Container(
      decoration: const BoxDecoration(
        color: _surfaceColor,
        border: Border(
          top: BorderSide(color: _borderColor, width: 1.0),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: horizontalPad,
            vertical: 12,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxContentWidth),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          state.counterText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: _satoshi(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: _textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          state.helperText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: _satoshi(
                            fontSize: 11.5,
                            fontWeight:
                                canContinue ? FontWeight.w600 : FontWeight.w400,
                            color:
                                canContinue ? _selectionCobalt : _textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: isCompact ? 8 : 12),
                  Flexible(
                    fit: FlexFit.loose,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: SizedBox(
                        height: 48,
                        child: ElevatedButton(
                          onPressed: canContinue ? _handleContinue : null,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _selectionCobalt,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: context.isDarkMode
                                ? context.colors.surfaceInput
                                : const Color(0xFFE4E2DD),
                            disabledForegroundColor: _textMuted,
                            elevation: 0,
                            padding: EdgeInsets.symmetric(
                              horizontal: isCompact ? 16 : 22,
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
                                      style: _satoshi(
                                        fontSize: isCompact ? 13 : 14,
                                        fontWeight: FontWeight.w700,
                                        color: canContinue
                                            ? Colors.white
                                            : _textMuted,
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
        ),
      ),
    );
  }
}
