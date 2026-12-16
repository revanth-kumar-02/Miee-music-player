import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/midnight_velvet_tokens.dart';
import '../../../core/audio/playback_state.dart' as pb;
import '../../../core/audio/providers.dart';
import '../../../shared/models/track.dart';
import '../../artwork/presentation/miee_artwork_image.dart';
import '../../desktop/presentation/widgets/desktop_components.dart';
import '../../library/providers/library_providers.dart';
import 'widgets/add_to_playlist_sheet.dart';

/// Full Liked Songs Screen backed by the real persisted [favoritesProvider].
/// Adheres strictly to the Vanilla Cream, Cocoa Plum, Dusty Rose, and Soft Clay design system.
class LikedSongsPage extends ConsumerStatefulWidget {
  const LikedSongsPage({super.key});

  @override
  ConsumerState<LikedSongsPage> createState() => _LikedSongsPageState();
}

class _LikedSongsPageState extends ConsumerState<LikedSongsPage> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  bool _isDesktopPlatform() {
    if (kIsWeb) return false;
    return defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS;
  }

  void _navigateBack(BuildContext context) {
    final router = GoRouter.maybeOf(context);
    if (router != null) {
      if (router.canPop()) {
        router.pop();
      } else {
        router.go('/home');
      }
      return;
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final favorites = ref.watch(favoritesProvider);

    final filteredTracks = favorites.where((t) {
      if (_searchQuery.isEmpty) return true;
      final q = _searchQuery.toLowerCase();
      return t.title.toLowerCase().contains(q) ||
          t.artist.toLowerCase().contains(q);
    }).toList();

    if (isDark) {
      final playbackMeta = ref.watch(
        playerControllerProvider.select(
          (s) => (
            currentTrackId: s.currentTrack?.id,
            status: s.status,
            loadingTrackId: s.loadingTrackId,
          ),
        ),
      );

      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _navigateBack(context);
        },
        child: DesktopDetailScaffold(
          title: 'Liked Songs',
          eyebrow: 'FAVORITES',
          subtitle: '${favorites.length} ${favorites.length == 1 ? 'song' : 'songs'}',
          coverItem: favorites.isNotEmpty ? favorites.first : null,
          onBack: () => _navigateBack(context),
          actions: [
            ElevatedButton.icon(
              onPressed: favorites.isEmpty
                  ? null
                  : () {
                      ref.read(playerControllerProvider.notifier).selectTrack(
                            favorites.first,
                            favorites,
                            playingFrom: 'Liked Songs',
                          );
                    },
              icon: const Icon(Icons.play_arrow_rounded, size: 18),
              label: const Text('Play All'),
              style: ElevatedButton.styleFrom(
                backgroundColor: MidnightVelvetTokens.velvetCrimson,
                foregroundColor: MidnightVelvetTokens.onAccent,
                disabledBackgroundColor: MidnightVelvetTokens.surfaceActive,
                disabledForegroundColor: MidnightVelvetTokens.textDisabled,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                ),
              ),
            ),
            OutlinedButton.icon(
              onPressed: favorites.isEmpty
                  ? null
                  : () {
                      final shuffled = List<Track>.from(favorites)..shuffle();
                      ref.read(playerControllerProvider.notifier).selectTrack(
                            shuffled.first,
                            shuffled,
                            playingFrom: 'Liked Songs',
                          );
                    },
              icon: const Icon(Icons.shuffle_rounded, size: 18),
              label: const Text('Shuffle'),
              style: OutlinedButton.styleFrom(
                foregroundColor: MidnightVelvetTokens.textPrimary,
                backgroundColor: MidnightVelvetTokens.surfacePrimary,
                disabledForegroundColor: MidnightVelvetTokens.textDisabled,
                side: const BorderSide(color: MidnightVelvetTokens.borderStrong),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                ),
              ),
            ),
          ],
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (favorites.isEmpty)
                DesktopStateBox(
                  icon: Icons.favorite_border_rounded,
                  title: 'No liked songs yet',
                  subtitle:
                      'Tap the heart icon on any song while listening or browsing to save it here.',
                  actionLabel: 'Discover Music',
                  onAction: () => GoRouter.maybeOf(context)?.go('/search'),
                )
              else ...[
                Row(
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 320),
                          child: Container(
                            height: 40,
                            decoration: BoxDecoration(
                              color: MidnightVelvetTokens.surfaceRecessed,
                              borderRadius: BorderRadius.circular(
                                MidnightVelvetTokens.radiusMd,
                              ),
                              border: Border.all(
                                color: MidnightVelvetTokens.borderSubtle,
                              ),
                            ),
                            child: TextField(
                              controller: _searchController,
                              onChanged: (val) =>
                                  setState(() => _searchQuery = val),
                              style: MidnightVelvetTokens.bodyMedium.copyWith(
                                color: MidnightVelvetTokens.textPrimary,
                              ),
                              cursorColor: MidnightVelvetTokens.warmChampagne,
                              decoration: InputDecoration(
                                hintText: 'Search liked songs...',
                                hintStyle:
                                    MidnightVelvetTokens.bodySmall.copyWith(
                                  color: MidnightVelvetTokens.textMuted,
                                ),
                                prefixIcon: const Icon(
                                  Icons.search_rounded,
                                  size: 18,
                                  color: MidnightVelvetTokens.textSecondary,
                                ),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(
                                          Icons.clear_rounded,
                                          size: 16,
                                          color:
                                              MidnightVelvetTokens.textSecondary,
                                        ),
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _searchQuery = '');
                                        },
                                      )
                                    : null,
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      '${filteredTracks.length} of ${favorites.length} tracks',
                      style: MidnightVelvetTokens.monoTime.copyWith(
                        color: MidnightVelvetTokens.textMuted,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (filteredTracks.isEmpty)
                  DesktopStateBox(
                    icon: Icons.search_off_rounded,
                    title: 'No liked songs matching "$_searchQuery"',
                    subtitle: 'Try a different song title or artist name.',
                    actionLabel: 'Clear filter',
                    onAction: () {
                      _searchController.clear();
                      setState(() => _searchQuery = '');
                    },
                  )
                else
                  Column(
                    children: [
                      for (var i = 0; i < filteredTracks.length; i++) ...[
                        if (i > 0) const SizedBox(height: 6),
                        Builder(
                          builder: (context) {
                            final track = filteredTracks[i];
                            final isActive = pb.isSameTrackId(
                              playbackMeta.currentTrackId,
                              track.id,
                            );
                            final isPlaying = isActive &&
                                playbackMeta.status ==
                                    pb.PlaybackStatus.playing;
                            final isLoading = pb.isSameTrackId(
                              playbackMeta.loadingTrackId,
                              track.id,
                            );
                            return DesktopTrackRow(
                              index: i + 1,
                              track: track,
                              isActive: isActive,
                              isPlaying: isPlaying,
                              isLoading: isLoading,
                              isFavorited: true,
                              onTap: () {
                                ref
                                    .read(playerControllerProvider.notifier)
                                    .selectTrack(
                                      track,
                                      filteredTracks,
                                      playingFrom: 'Liked Songs',
                                    );
                              },
                              onFavoriteTap: () {
                                ref
                                    .read(favoritesProvider.notifier)
                                    .removeFavorite(track.id);
                              },
                              onAddToQueueTap: () {
                                ref
                                    .read(playerControllerProvider.notifier)
                                    .addTrackToQueue(track);
                              },
                              onMoreTap: () =>
                                  showAddToPlaylistSheet(context, track),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
              ],
              if (!_isDesktopPlatform()) const SizedBox(height: 88),
            ],
          ),
        ),
      );
    }

    final activePlayingTrackId = ref.watch(
      playerControllerProvider.select((s) =>
          s.status == pb.PlaybackStatus.playing ? s.currentTrack?.id : null),
    );
    final isDesktop = MediaQuery.of(context).size.width >= 960;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _navigateBack(context);
      },
      child: Scaffold(
        backgroundColor: context.colors.backgroundPrimary,
        body: SingleChildScrollView(
          padding: EdgeInsets.symmetric(
            horizontal: isDesktop ? 28.0 : AppSpacing.marginMobile,
            vertical: 16.0,
          ),
          physics: const BouncingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Top Header Row with Back Button ──
              Row(
                children: [
                  IconButton(
                    icon: Icon(
                      Icons.arrow_back_rounded,
                      color: context.colors.textPrimary,
                      size: 24,
                    ),
                    onPressed: () => _navigateBack(context),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Liked Songs',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.playfairDisplay(
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                        color: context.colors.textPrimary,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Container(
                    padding:
                        EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    decoration: BoxDecoration(
                      color: context.colors.surfaceCard,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: context.colors.borderSubtle),
                    ),
                    child: Text(
                      '${favorites.length} ${favorites.length == 1 ? "song" : "songs"}',
                      style: GoogleFonts.geist(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: context.colors.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: 20),

              // ── Editorial Banner Card (Solid Dusty Rose) ──
              Container(
                width: double.infinity,
                padding: EdgeInsets.all(22),
                decoration: BoxDecoration(
                  color: context.colors.accentTint,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(
                      color: context.colors.accentTint.withOpacity(0.3),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 68,
                      height: 68,
                      decoration: BoxDecoration(
                        color: context.colors.surfaceCard.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        Icons.favorite_rounded,
                        size: 38,
                        color: context.colors.surfaceCard,
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Your Favorites',
                            style: GoogleFonts.playfairDisplay(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: context.colors.surfaceCard,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            favorites.isEmpty
                                ? 'Songs you like will appear here for easy listening.'
                                : 'All your favorite songs gathered in one place.',
                            style: GoogleFonts.geist(
                              fontSize: 13,
                              color: context.colors.surfaceCard.withOpacity(0.9),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // ── Action Buttons: Play All + Shuffle + Search ──
              if (favorites.isNotEmpty) ...[
                Row(
                  children: [
                    // Play All Button
                    Material(
                      color: context.colors.accentTint,
                      borderRadius: BorderRadius.circular(20),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () {
                          if (favorites.isEmpty) return;
                          ref
                              .read(playerControllerProvider.notifier)
                              .selectTrack(
                                favorites.first,
                                favorites,
                                playingFrom: 'Liked Songs',
                              );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.play_arrow_rounded,
                                size: 20,
                                color: context.colors.surfaceCard,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'Play All',
                                style: GoogleFonts.geist(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: context.colors.surfaceCard,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: 12),

                    // Shuffle Button
                    Material(
                      color: context.colors.surfaceCard,
                      borderRadius: BorderRadius.circular(20),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: () {
                          if (favorites.isEmpty) return;
                          final shuffled = List<Track>.from(favorites)
                            ..shuffle();
                          ref
                              .read(playerControllerProvider.notifier)
                              .selectTrack(
                                shuffled.first,
                                shuffled,
                                playingFrom: 'Liked Songs',
                              );
                        },
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: context.colors.borderSubtle),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.shuffle_rounded,
                                size: 18,
                                color: context.colors.textPrimary,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'Shuffle',
                                style: GoogleFonts.geist(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: context.colors.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(width: 12),

                    // Search within liked songs
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 240),
                          child: Container(
                            height: 38,
                            decoration: BoxDecoration(
                              color: context.colors.surfaceCard,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: context.colors.borderSubtle),
                            ),
                            child: TextField(
                              controller: _searchController,
                              onChanged: (val) =>
                                  setState(() => _searchQuery = val),
                              style: GoogleFonts.geist(
                                fontSize: 13,
                                color: context.colors.textPrimary,
                              ),
                              decoration: InputDecoration(
                                hintText: 'Search liked songs...',
                                hintStyle: GoogleFonts.geist(
                                  fontSize: 12,
                                  color: context.colors.textSecondary,
                                ),
                                prefixIcon: Icon(
                                  Icons.search_rounded,
                                  size: 18,
                                  color: context.colors.textSecondary,
                                ),
                                suffixIcon: _searchQuery.isNotEmpty
                                    ? IconButton(
                                        icon: Icon(
                                          Icons.clear_rounded,
                                          size: 16,
                                          color: context.colors.textSecondary,
                                        ),
                                        onPressed: () {
                                          _searchController.clear();
                                          setState(() => _searchQuery = '');
                                        },
                                      )
                                    : null,
                                border: InputBorder.none,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 9,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
              ],

              // ── Track List or Empty State ──
              if (favorites.isEmpty)
                Container(
                  width: double.infinity,
                  padding:
                      const EdgeInsets.symmetric(vertical: 60, horizontal: 20),
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: context.colors.surfaceInput.withOpacity(0.4),
                        ),
                        child: Icon(
                          Icons.favorite_border_rounded,
                          size: 36,
                          color: context.colors.textSecondary,
                        ),
                      ),
                      SizedBox(height: 16),
                      Text(
                        'No liked songs yet',
                        style: GoogleFonts.playfairDisplay(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: context.colors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'Tap the heart icon on any song while listening or browsing to save it here.',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.geist(
                          fontSize: 13,
                          color: context.colors.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 20),
                      OutlinedButton.icon(
                        onPressed: () =>
                            GoRouter.maybeOf(context)?.go('/search'),
                        icon: Icon(Icons.search_rounded, size: 18),
                        label: Text(
                          'Discover Music',
                          style: GoogleFonts.geist(fontWeight: FontWeight.w600),
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: context.colors.textPrimary,
                          side: BorderSide(color: context.colors.borderSubtle),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(20),
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              else if (filteredTracks.isEmpty)
                Container(
                  width: double.infinity,
                  padding: EdgeInsets.symmetric(vertical: 40),
                  alignment: Alignment.center,
                  child: Text(
                    'No liked songs matching "$_searchQuery"',
                    style: GoogleFonts.geist(
                      fontSize: 13,
                      color: context.colors.textSecondary,
                    ),
                  ),
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: filteredTracks.length,
                  separatorBuilder: (_, __) =>
                      Divider(color: context.colors.borderSubtle, height: 1),
                  itemBuilder: (context, index) {
                    final track = filteredTracks[index];
                    final isPlaying = activePlayingTrackId == track.id;

                    return InkWell(
                      onTap: () {
                        ref.read(playerControllerProvider.notifier).selectTrack(
                              track,
                              filteredTracks,
                              playingFrom: 'Liked Songs',
                            );
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 10,
                        ),
                        child: Row(
                          children: [
                            // Track index / Play indicator
                            SizedBox(
                              width: 28,
                              child: isPlaying
                                  ? Icon(
                                      Icons.equalizer_rounded,
                                      size: 18,
                                      color: context.colors.accentTint,
                                    )
                                  : Text(
                                      '${index + 1}',
                                      style: GoogleFonts.geist(
                                        fontSize: 12,
                                        color: context.colors.textSecondary,
                                      ),
                                    ),
                            ),

                            // Artwork
                            MieeArtworkImage(
                              musicItem: track,
                              explicitUrl: track.imageUrl,
                              width: 44,
                              height: 44,
                              borderRadius: BorderRadius.circular(8),
                              fit: BoxFit.cover,
                              errorWidget: Container(
                                width: 44,
                                height: 44,
                                color: context.colors.surfaceInput,
                                child: Icon(
                                  Icons.music_note_rounded,
                                  size: 22,
                                  color: context.colors.textPrimary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),

                            // Title & Artist
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.geist(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: isPlaying
                                          ? context.colors.accentTint
                                          : context.colors.textPrimary,
                                    ),
                                  ),
                                  SizedBox(height: 2),
                                  Text(
                                    track.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.geist(
                                      fontSize: 12,
                                      color: context.colors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            // Duration
                            Text(
                              track.duration,
                              style: GoogleFonts.geist(
                                fontSize: 12,
                                color: context.colors.textSecondary,
                              ),
                            ),
                            SizedBox(width: 8),

                            // Unlike action
                            IconButton(
                              icon: Icon(
                                Icons.favorite_rounded,
                                size: 20,
                                color: context.colors.accentTint,
                              ),
                              splashRadius: 18,
                              onPressed: () {
                                ref
                                    .read(favoritesProvider.notifier)
                                    .removeFavorite(track.id);
                              },
                            ),

                            // Overflow menu
                            IconButton(
                              icon: Icon(
                                Icons.more_vert_rounded,
                                size: 18,
                                color: context.colors.textSecondary,
                              ),
                              splashRadius: 18,
                              onPressed: () {
                                showAddToPlaylistSheet(context, track);
                              },
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),

              const SizedBox(height: 80),
            ],
          ),
        ),
      ),
    );
  }
}
