import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/providers.dart';
import '../../../../shared/models/track.dart';
import '../../../artwork/presentation/miee_artwork_image.dart';
import '../../../library/presentation/artist_detail_page.dart';
import '../../../library/providers/library_providers.dart';

/// Midnight Velvet desktop-native Artist Profile stage.
class DesktopArtistProfileView extends ConsumerStatefulWidget {
  final ArtistProfileData data;
  final VoidCallback onBack;
  final VoidCallback onPlayAll;
  final VoidCallback onShuffle;
  final VoidCallback onLoadMore;
  final void Function(Track track) onSelectTrack;

  const DesktopArtistProfileView({
    super.key,
    required this.data,
    required this.onBack,
    required this.onPlayAll,
    required this.onShuffle,
    required this.onLoadMore,
    required this.onSelectTrack,
  });

  @override
  ConsumerState<DesktopArtistProfileView> createState() =>
      _DesktopArtistProfileViewState();
}

class _DesktopArtistProfileViewState
    extends ConsumerState<DesktopArtistProfileView> {
  int? _hoveredIndex;

  String _formatCount(int n) {
    if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
    if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
    return '$n';
  }

  @override
  Widget build(BuildContext context) {
    final artist = widget.data.artist;
    final tracks = widget.data.tracks;
    final albums = widget.data.albums;
    final playbackState = ref.watch(playerControllerProvider);
    final currentTrack = playbackState.currentTrack;
    final loadingTrackId = playbackState.loadingTrackId;
    final favorites = ref.watch(favoritesProvider);

    return Scaffold(
      backgroundColor: MidnightVelvetTokens.canvasBase,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 120),
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Top Back Navigation
            InkWell(
              onTap: widget.onBack,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.arrow_back_rounded,
                      size: 16,
                      color: MidnightVelvetTokens.textSecondary,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Back',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        color: MidnightVelvetTokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 16),

            // Artist Studio Hero Banner
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: MidnightVelvetTokens.surfaceCard,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: MidnightVelvetTokens.hairlineRim),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _buildPortrait(artist.name, artist.imageUrl, 136),
                  const SizedBox(width: 24),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                artist.name,
                                style: MidnightVelvetTokens.fontDisplayLarge
                                    .copyWith(fontSize: 30, letterSpacing: -0.6),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(
                              Icons.verified_rounded,
                              size: 20,
                              color: MidnightVelvetTokens.amberChampagne,
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text(
                          artist.formattedMonthlyListeners != null
                              ? '${artist.formattedMonthlyListeners!} · ${tracks.length} tracks'
                              : '${tracks.length} tracks',
                          style: MidnightVelvetTokens.fontBodyMedium.copyWith(
                            color: MidnightVelvetTokens.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          children: [
                            ElevatedButton.icon(
                              onPressed: tracks.isEmpty ? null : widget.onPlayAll,
                              icon: const Icon(Icons.play_arrow_rounded,
                                  size: 18, color: Color(0xFF16141B)),
                              label: Text(
                                'Play',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: const Color(0xFF16141B),
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFE5A96A),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 18, vertical: 11),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(18),
                                ),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: tracks.isEmpty ? null : widget.onShuffle,
                              icon: const Icon(Icons.shuffle_rounded, size: 16),
                              label: const Text('Shuffle'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor:
                                    MidnightVelvetTokens.textDisplay,
                                side: const BorderSide(
                                  color: MidnightVelvetTokens.hairlineRimHighlight,
                                ),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 11),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(18),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 28),

            // Two-Column Body: Popular Tracks + Albums
            LayoutBuilder(
              builder: (context, constraints) {
                final tracksSection = _buildTracksSection(
                  tracks: tracks,
                  currentTrackId: currentTrack?.id,
                  loadingTrackId: loadingTrackId,
                  favorites: favorites,
                );
                if (albums.isEmpty) {
                  return tracksSection;
                }
                final albumsSection = _buildAlbumsSection(albums);
                if (constraints.maxWidth >= 900) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 6, child: tracksSection),
                      const SizedBox(width: 24),
                      Expanded(flex: 4, child: albumsSection),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    tracksSection,
                    const SizedBox(height: 28),
                    albumsSection,
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPortrait(String name, String imageUrl, double size) {
    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'A';
    final fallback = Container(
      width: size,
      height: size,
      color: MidnightVelvetTokens.surfaceElevated,
      alignment: Alignment.center,
      child: Text(
        initial,
        style: GoogleFonts.inter(
          fontSize: size * 0.34,
          fontWeight: FontWeight.w700,
          color: MidnightVelvetTokens.amberChampagne,
        ),
      ),
    );

    Widget image;
    if (imageUrl.startsWith('http')) {
      image = Image.network(
        imageUrl,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => fallback,
      );
    } else if (imageUrl.isNotEmpty && File(imageUrl).existsSync()) {
      image = Image.file(
        File(imageUrl),
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => fallback,
      );
    } else {
      image = fallback;
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: MidnightVelvetTokens.hairlineRimHighlight,
          width: 1.5,
        ),
      ),
      child: ClipOval(child: image),
    );
  }

  Widget _buildTracksSection({
    required List<Track> tracks,
    required String? currentTrackId,
    required String? loadingTrackId,
    required List<Track> favorites,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'POPULAR TRACKS',
          style: MidnightVelvetTokens.fontSectionTitle.copyWith(
            fontSize: 13,
            letterSpacing: 1.1,
            color: MidnightVelvetTokens.textMuted,
          ),
        ),
        const SizedBox(height: 12),
        if (tracks.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: MidnightVelvetTokens.surfaceCard,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: MidnightVelvetTokens.hairlineRim),
            ),
            child: Center(
              child: Text(
                'No tracks available for this artist.',
                style: MidnightVelvetTokens.fontBodyMedium
                    .copyWith(color: MidnightVelvetTokens.textMuted),
              ),
            ),
          )
        else
          ...List.generate(tracks.length, (index) {
            final track = tracks[index];
            final isActive = isSameTrackId(currentTrackId, track.id);
            final isLoading =
                loadingTrackId != null && isSameTrackId(loadingTrackId, track.id);
            final isFav = favorites.any((f) => isSameTrackId(f.id, track.id));
            final isHovered = _hoveredIndex == index;

            return MouseRegion(
              onEnter: (_) => setState(() => _hoveredIndex = index),
              onExit: (_) => setState(() {
                if (_hoveredIndex == index) _hoveredIndex = null;
              }),
              child: InkWell(
                onTap: isLoading ? null : () => widget.onSelectTrack(track),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  margin: const EdgeInsets.only(bottom: 4),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: isActive
                        ? MidnightVelvetTokens.primaryEmber
                            .withValues(alpha: 0.12)
                        : isHovered
                            ? MidnightVelvetTokens.surfaceCardHover
                            : MidnightVelvetTokens.surfaceCard,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: isActive
                          ? MidnightVelvetTokens.primaryEmber
                              .withValues(alpha: 0.35)
                          : MidnightVelvetTokens.hairlineRim,
                    ),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 26,
                        child: isLoading
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: MidnightVelvetTokens.amberChampagne,
                                ),
                              )
                            : Text(
                                '${index + 1}'.padLeft(2, '0'),
                                style: MidnightVelvetTokens.fontMonoTimecode
                                    .copyWith(
                                  fontSize: 11,
                                  color: isActive
                                      ? MidnightVelvetTokens.amberChampagne
                                      : MidnightVelvetTokens.textMuted,
                                ),
                              ),
                      ),
                      const SizedBox(width: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: MieeArtworkImage(
                          musicItem: track,
                          width: 38,
                          height: 38,
                          fit: BoxFit.cover,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              track.displayTitle,
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isActive
                                    ? MidnightVelvetTokens.amberChampagne
                                    : MidnightVelvetTokens.textDisplay,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              track.albumName ?? track.artist,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: MidnightVelvetTokens.textSecondary,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        track.duration.isNotEmpty ? track.duration : '--:--',
                        style: MidnightVelvetTokens.fontMonoTimecode.copyWith(
                          fontSize: 11,
                          color: MidnightVelvetTokens.textMuted,
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: isFav
                            ? 'Remove from Favorites'
                            : 'Add to Favorites',
                        icon: Icon(
                          isFav
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 17,
                          color: isFav
                              ? MidnightVelvetTokens.primaryEmber
                              : MidnightVelvetTokens.textMuted,
                        ),
                        constraints:
                            const BoxConstraints(minWidth: 28, minHeight: 28),
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          final fav = ref.read(favoritesProvider.notifier);
                          if (isFav) {
                            fav.removeFavorite(track.id);
                          } else {
                            fav.addFavorite(track);
                          }
                        },
                      ),
                      IconButton(
                        tooltip: 'Add to Queue',
                        icon: const Icon(
                          Icons.playlist_add_rounded,
                          size: 18,
                          color: MidnightVelvetTokens.textMuted,
                        ),
                        constraints:
                            const BoxConstraints(minWidth: 28, minHeight: 28),
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          ref
                              .read(playerControllerProvider.notifier)
                              .addTrackToQueue(track);
                        },
                      ),
                    ],
                  ),
                ),
              ),
            );
          }),
        if (widget.data.hasMoreTracks || widget.data.isLoadingMore) ...[
          const SizedBox(height: 12),
          Center(
            child: widget.data.isLoadingMore
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: MidnightVelvetTokens.amberChampagne,
                    ),
                  )
                : OutlinedButton.icon(
                    onPressed: widget.onLoadMore,
                    icon: const Icon(Icons.expand_more_rounded, size: 18),
                    label: const Text('Load More Tracks'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: MidnightVelvetTokens.textDisplay,
                      side: const BorderSide(
                          color: MidnightVelvetTokens.hairlineRimHighlight),
                    ),
                  ),
          ),
        ],
      ],
    );
  }

  Widget _buildAlbumsSection(List<dynamic> albums) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'ALBUMS & RELEASES',
          style: MidnightVelvetTokens.fontSectionTitle.copyWith(
            fontSize: 13,
            letterSpacing: 1.1,
            color: MidnightVelvetTokens.textMuted,
          ),
        ),
        const SizedBox(height: 12),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 180,
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
            childAspectRatio: 0.78,
          ),
          itemCount: albums.length,
          itemBuilder: (context, index) {
            final album = albums[index];
            final coverUrl = album.coverUrl as String;
            final title = album.title as String;
            final releaseDate = album.releaseDate as String;

            return Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: MidnightVelvetTokens.surfaceCard,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: MidnightVelvetTokens.hairlineRim),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        width: double.infinity,
                        color: MidnightVelvetTokens.surfaceElevated,
                        child: coverUrl.startsWith('http')
                            ? Image.network(
                                coverUrl,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.album_rounded,
                                  size: 36,
                                  color: MidnightVelvetTokens.textMuted,
                                ),
                              )
                            : coverUrl.isNotEmpty && File(coverUrl).existsSync()
                                ? Image.file(File(coverUrl), fit: BoxFit.cover)
                                : const Icon(
                                    Icons.album_rounded,
                                    size: 36,
                                    color: MidnightVelvetTokens.textMuted,
                                  ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    title,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: MidnightVelvetTokens.textDisplay,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (releaseDate.isNotEmpty)
                    Text(
                      releaseDate.split('-').first,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        color: MidnightVelvetTokens.textMuted,
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      ],
    );
  }
}
