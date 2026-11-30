import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart' show isSameTrackId;
import '../../../../core/audio/providers.dart';
import '../../../../core/storage/adapters/history_entry.dart';
import '../../../../shared/models/music_item.dart';
import '../../../../shared/models/track.dart';
import '../../../artwork/presentation/miee_artwork_image.dart';
import '../../../library/presentation/artist_detail_page.dart';
import '../../../library/providers/library_providers.dart';
import '../widgets/studio_audio_output_modal.dart';
import '../../../media/domain/models.dart';
import '../../../media/providers/media_providers.dart';
import '../../../onboarding/domain/artist_model.dart';
import '../../../profile/domain/user_profile.dart';
import '../../../profile/providers/profile_providers.dart';
import '../../../recommendations/domain/daily_mix.dart';
import '../../../recommendations/presentation/daily_mix_playback_helper.dart';
import '../../../recommendations/providers/daily_mix_providers.dart';
import '../../../recommendations/providers/recommendation_providers.dart';
import '../widgets/desktop_components.dart';

/// The Desktop Primary Dashboard View strictly reproducing the
/// Midnight Velvet & Warm Studio design language.
///
/// Sections:
/// 1. Top Bar (Search pill, Notification bell with amber pip, User Avatar)
/// 2. Quick Filter Chips (All, On Repeat, Made For You, Playlists, New Releases)
/// 3. Editorial Spotlight Hero Banner (Featured Release / Master Spotlight)
/// 4. Continue Listening (Row of 6 square cards with dynamic vinyl sleeves)
/// 5. Popular Artists (Row of 6 circular portrait cards with tactile play triggers)
/// 6. Daily Mixes (Row of 6 editorial sleeve cards with wave cutouts)
class DesktopDashboardView extends ConsumerStatefulWidget {
  final VoidCallback? onSearchTap;
  final VoidCallback? onSeeAllContinue;
  final VoidCallback? onSeeAllArtists;
  final VoidCallback? onSeeAllMixes;
  final VoidCallback? onProfileTap;
  final void Function(ArtistModel artist)? onArtistTap;

  const DesktopDashboardView({
    super.key,
    this.onSearchTap,
    this.onSeeAllContinue,
    this.onSeeAllArtists,
    this.onSeeAllMixes,
    this.onProfileTap,
    this.onArtistTap,
  });

  @override
  ConsumerState<DesktopDashboardView> createState() =>
      _DesktopDashboardViewState();
}

class _DesktopDashboardViewState extends ConsumerState<DesktopDashboardView> {
  String _selectedFilter = 'All';
  String? _hoveredArtistId;
  bool _isBannerHovered = false;

  static const List<String> _filters = [
    'All',
    'On Repeat',
    'Made For You',
    'Playlists',
    'New Releases',
  ];

  static const List<({String id, String name, String imageUrl})>
      _curatedPopularArtists = [
    (
      id: '223843195',
      name: 'Sai Abhyankkar',
      imageUrl:
          'https://cdn-images.dzcdn.net/images/artist/234646e93d6ab2923f3bdc363f53d330/500x500-000000-80-0-0.jpg',
    ),
    (
      id: '491',
      name: 'A. R. Rahman',
      imageUrl:
          'https://cdn-images.dzcdn.net/images/artist/bd34315ef977a62a9e28c1ab19bb8ac4/500x500-000000-80-0-0.jpg',
    ),
    (
      id: '1516162',
      name: 'Anirudh Ravichander',
      imageUrl:
          'https://cdn-images.dzcdn.net/images/artist/9da0a547b39e99bc35c6a9724aef91bf/500x500-000000-80-0-0.jpg',
    ),
    (
      id: '362663',
      name: 'Harris Jayaraj',
      imageUrl:
          'https://cdn-images.dzcdn.net/images/artist/b10caf45eae518a2b16997874ded7143/500x500-000000-80-0-0.jpg',
    ),
    (
      id: '3847661',
      name: 'Yuvan Shankar Raja',
      imageUrl:
          'https://cdn-images.dzcdn.net/images/artist/1dbf7d81a2e964d9c707e53478407974/500x500-000000-80-0-0.jpg',
    ),
    (
      id: '4325950',
      name: 'Santhosh Narayanan',
      imageUrl:
          'https://cdn-images.dzcdn.net/images/artist/74004fed94dddf9ae2d7c83084eaf1ad/500x500-000000-80-0-0.jpg',
    ),
  ];

  String _cleanTrackTitle(String title) {
    var cleaned = title
        .replaceAll(
            RegExp(
                r'\s*\([^)]*(From|Soundtrack|OST|Version|Audio|feat|ft\.)[^)]*\)',
                caseSensitive: false),
            '')
        .replaceAll(
            RegExp(
                r'\s*\[[^\]]*(From|Soundtrack|OST|Version|Audio|feat|ft\.)[^\]]*\]',
                caseSensitive: false),
            '')
        .trim();
    return cleaned.isNotEmpty ? cleaned : title;
  }

  String _formatDurationMs(int? ms) {
    if (ms == null || ms <= 0) return '--:--';
    final d = Duration(milliseconds: ms);
    final m = d.inMinutes;
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _onArtistSelected(String artistId, String artistName, String imageUrl) {
    final artist = ArtistModel(
      id: artistId,
      name: artistName,
      imageUrl: imageUrl,
    );
    if (widget.onArtistTap != null) {
      widget.onArtistTap!(artist);
      return;
    }
    try {
      context.push('/artist/$artistId', extra: artist);
    } catch (_) {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ArtistDetailPage(
            artistId: artistId,
            initialArtist: artist,
          ),
        ),
      );
    }
  }

  void _playArtistTracks(String artistName, List<MediaSong> localSongs) {
    final cleanName = artistName.toLowerCase().trim();
    final matchingSongs = localSongs.where((s) {
      return s.artist.toLowerCase().contains(cleanName) ||
          cleanName.contains(s.artist.toLowerCase());
    }).toList();

    if (matchingSongs.isNotEmpty) {
      final queue = matchingSongs
          .map((s) => Track(
                id: s.id,
                title: _cleanTrackTitle(s.title),
                artist: s.artist,
                imageUrl: s.artworkPath,
                duration: _formatDurationMs(s.durationMs),
                filePath: s.filePath,
              ))
          .toList();

      ref.read(playerControllerProvider.notifier).setQueue(
            queue,
            startIndex: 0,
            playingFrom: 'Popular Artists • $artistName',
          );
    } else {
      final artistDef = _curatedPopularArtists.firstWhere(
        (a) => a.name.toLowerCase() == cleanName,
        orElse: () => (id: '0', name: artistName, imageUrl: ''),
      );
      _onArtistSelected(artistDef.id, artistDef.name, artistDef.imageUrl);
    }
  }

  Track _resolveFeaturedSpotlightTrack(List<MediaSong> localSongs) {
    final match = localSongs
        .where((s) =>
            s.title.toLowerCase().contains('kannukulla') ||
            s.artist.toLowerCase().contains('abhyankkar'))
        .firstOrNull;

    if (match != null) {
      return Track(
        id: match.id,
        title: _cleanTrackTitle(match.title),
        artist: match.artist,
        imageUrl: match.artworkPath,
        duration: _formatDurationMs(match.durationMs),
        filePath: match.filePath,
      );
    }
    return const Track(
      id: 'youtube_sdajTOjARNg',
      title: 'Kannukulla',
      artist: 'Sai Abhyankkar',
      imageUrl: '',
      duration: '04:38',
      sourceProvider: 'youtube',
      sourceId: 'sdajTOjARNg',
    );
  }

  void _playFeaturedSpotlight(List<MediaSong> localSongs) {
    final trackToPlay = _resolveFeaturedSpotlightTrack(localSongs);
    ref.read(playerControllerProvider.notifier).playTrack(trackToPlay);
  }

  @override
  Widget build(BuildContext context) {
    final historyAsync = ref.watch(recentlyPlayedProvider);
    final history = historyAsync.valueOrNull ?? const <HistoryEntry>[];
    final localSongs = ref.watch(songsProvider);
    final localAlbums = ref.watch(albumsProvider);
    final favorites = ref.watch(favoritesProvider);
    final dailyMixAsync = ref.watch(dailyMixSnapshotProvider);
    final recs = ref.watch(recommendationSectionsProvider).valueOrNull;
    final userProfile = ref.watch(currentUserProfileProvider);

    // Filter-aware dashboard section visibility and ordering
    final showSpotlight =
        _selectedFilter == 'All' || _selectedFilter == 'New Releases';
    final showContinue = _selectedFilter == 'All' ||
        _selectedFilter == 'On Repeat' ||
        _selectedFilter == 'Made For You' ||
        _selectedFilter == 'New Releases';
    final showArtists = _selectedFilter == 'All' ||
        _selectedFilter == 'On Repeat' ||
        _selectedFilter == 'New Releases';
    final showAlbums = (_selectedFilter == 'All' ||
            _selectedFilter == 'On Repeat' ||
            _selectedFilter == 'Playlists') &&
        localAlbums.isNotEmpty;
    final showNewReleases = (_selectedFilter == 'All' ||
            _selectedFilter == 'New Releases') &&
        recs != null &&
        recs.recentReleases.isNotEmpty;
    final showMixes = _selectedFilter == 'All' ||
        _selectedFilter == 'Made For You' ||
        _selectedFilter == 'Playlists';

    final baseContinueItems = _resolveContinueListeningItems(history, localSongs);
    final List<MusicItem> continueItems;
    if (_selectedFilter == 'On Repeat' && favorites.isNotEmpty) {
      final favIds = favorites.map((f) => f.id).toSet();
      continueItems = [
        ...favorites.take(6),
        ...baseContinueItems.where((item) => !favIds.contains(item.id)),
      ].take(6).toList();
    } else if (_selectedFilter == 'New Releases' &&
        recs != null &&
        recs.recentReleases.isNotEmpty) {
      continueItems = recs.recentReleases.take(6).toList();
    } else if (_selectedFilter == 'Made For You' &&
        recs != null &&
        recs.fromYourArtists.isNotEmpty) {
      continueItems = recs.fromYourArtists.take(6).toList();
    } else {
      continueItems = baseContinueItems;
    }

    return Scaffold(
      backgroundColor: MidnightVelvetTokens.desktopCanvas,
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(32, 24, 32, 32),
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTopHeader(context, userProfile),
            const SizedBox(height: 18),
            _buildFilterChipsRow(),
            const SizedBox(height: 22),

            // 1. Featured Music Spotlight
            if (showSpotlight) ...[
              _buildFeaturedHeaderBanner(context, localSongs),
              const SizedBox(height: 28),
            ],

            // 2. Continue Listening
            if (showContinue) ...[
              DesktopSectionHeader(
                title: _selectedFilter == 'On Repeat'
                    ? 'Heavy Rotation & Recent'
                    : 'Continue Listening',
                actionLabel: 'See all >',
                onAction: widget.onSeeAllContinue,
              ),
              const SizedBox(height: 14),
              _buildContinueListeningRow(context, continueItems),
              const SizedBox(height: 30),
            ],

            // 3. Popular Artists
            if (showArtists) ...[
              DesktopSectionHeader(
                title: 'Popular Artists',
                actionLabel: 'See all >',
                onAction: widget.onSeeAllArtists,
              ),
              const SizedBox(height: 14),
              _buildPopularArtistsRow(context, localSongs),
              const SizedBox(height: 30),
            ],

            // 4. Recommended Albums
            if (showAlbums) ...[
              DesktopSectionHeader(
                title: 'Recommended Albums',
                actionLabel: 'See all >',
                onAction: widget.onSeeAllContinue,
              ),
              const SizedBox(height: 14),
              _buildRecommendedAlbumsRow(localAlbums, localSongs),
              const SizedBox(height: 30),
            ],

            // 5. New Releases
            if (showNewReleases) ...[
              DesktopSectionHeader(
                title: 'New Releases',
                actionLabel: 'See all >',
                onAction: widget.onSearchTap,
              ),
              const SizedBox(height: 14),
              _buildTrackStripRow(
                recs.recentReleases.take(6).toList(),
                'New Releases',
              ),
              const SizedBox(height: 30),
            ],

            // 6. Personalized Recommendations (Daily Mixes)
            if (showMixes) ...[
              DesktopSectionHeader(
                title: 'Daily Mixes',
                actionLabel: 'See All >',
                onAction: widget.onSeeAllMixes,
              ),
              const SizedBox(height: 14),
              _buildDailyMixesRow(context, dailyMixAsync, localSongs),
              if (recs != null && recs.fromYourArtists.isNotEmpty) ...[
                const SizedBox(height: 30),
                DesktopSectionHeader(
                  title: 'Personalized Recommendations',
                  actionLabel: 'See all >',
                  onAction: widget.onSeeAllMixes,
                ),
                const SizedBox(height: 14),
                _buildTrackStripRow(
                  recs.fromYourArtists.take(6).toList(),
                  'Made For You',
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRecommendedAlbumsRow(
    List<MediaAlbum> albums,
    List<MediaSong> localSongs,
  ) {
    final visible = albums.take(6).toList();
    return SizedBox(
      height: 222,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: visible.length,
        separatorBuilder: (_, __) => const SizedBox(width: 16),
        itemBuilder: (context, index) {
          final album = visible[index];
          return DesktopArtworkCard(
            width: 164,
            title: album.title,
            subtitle: '${album.artist} • ${album.trackCount} tracks',
            onTap: () {
              final albumTracks = localSongs
                  .where((s) =>
                      s.album.toLowerCase() == album.title.toLowerCase())
                  .map((s) => Track(
                        id: s.id,
                        title: _cleanTrackTitle(s.title),
                        artist: s.artist,
                        imageUrl: s.artworkPath,
                        duration: _formatDurationMs(s.durationMs),
                        filePath: s.filePath,
                        albumName: s.album,
                      ))
                  .toList();
              if (albumTracks.isNotEmpty) {
                ref.read(playerControllerProvider.notifier).setQueue(
                      albumTracks,
                      startIndex: 0,
                      playingFrom: album.title,
                    );
              } else {
                widget.onSeeAllContinue?.call();
              }
            },
            artwork: MieeArtworkImage(
              explicitUrl:
                  album.artworkPath.isNotEmpty ? album.artworkPath : null,
              fit: BoxFit.cover,
              placeholder: _buildDarkAbstractPlaceholder(index),
              errorWidget: _buildDarkAbstractPlaceholder(index),
            ),
          );
        },
      ),
    );
  }

  Widget _buildTrackStripRow(List<MusicItem> items, String sourceLabel) {
    return SizedBox(
      height: 222,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 16),
        itemBuilder: (context, index) {
          final item = items[index];
          return DesktopArtworkCard(
            width: 164,
            title: item.displayTitle,
            subtitle: item.artist,
            onTap: () => ref.read(playerControllerProvider.notifier).selectTrack(
                  item,
                  items,
                  playingFrom: sourceLabel,
                ),
            artwork: MieeArtworkImage(
              musicItem: item,
              fit: BoxFit.cover,
              placeholder: _buildDarkAbstractPlaceholder(index),
              errorWidget: _buildDarkAbstractPlaceholder(index),
            ),
          );
        },
      ),
    );
  }

  // ── Editorial Featured Spotlight ───────────────────────────────────────
  Widget _buildFeaturedHeaderBanner(
      BuildContext context, List<MediaSong> localSongs) {
    final spotlightTrack = _resolveFeaturedSpotlightTrack(localSongs);
    final isSaved = ref
        .watch(favoritesProvider)
        .any((t) => isSameTrackId(t.id, spotlightTrack.id));

    return MouseRegion(
      onEnter: (_) => setState(() => _isBannerHovered = true),
      onExit: (_) => setState(() => _isBannerHovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: MidnightVelvetTokens.desktopSurface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _isBannerHovered
                ? MidnightVelvetTokens.desktopBorderStrong
                : MidnightVelvetTokens.desktopBorder,
            width: 1.0,
          ),
        ),
        child: Row(
          children: [
            // Featured Artwork (Primary Visual Focus)
            Container(
              width: 132,
              height: 132,
              decoration: BoxDecoration(
                color: MidnightVelvetTokens.desktopSurfaceElevated,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: MidnightVelvetTokens.desktopBorder,
                  width: 1.0,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: MieeArtworkImage(
                  musicItem: spotlightTrack,
                  width: 132,
                  height: 132,
                  fit: BoxFit.cover,
                  placeholder: const Center(
                    child: Icon(
                      Icons.album_rounded,
                      size: 48,
                      color: MidnightVelvetTokens.desktopChampagneMuted,
                    ),
                  ),
                ),
              ),
            ),

            const SizedBox(width: 24),

            // Track Metadata & Actions
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    'FEATURED RELEASE',
                    style: MidnightVelvetTokens.fontLabelSmall.copyWith(
                      letterSpacing: 1.2,
                      color: MidnightVelvetTokens.desktopChampagneMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    spotlightTrack.title,
                    style: GoogleFonts.inter(
                      fontSize: 24,
                      fontWeight: FontWeight.w700,
                      color: MidnightVelvetTokens.textDisplay,
                      letterSpacing: -0.4,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${spotlightTrack.artist} • Dude Original Motion Picture Soundtrack',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: MidnightVelvetTokens.desktopChampagne,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    children: [
                      InkWell(
                        onTap: () => _playFeaturedSpotlight(localSongs),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 8),
                          decoration: BoxDecoration(
                            color: MidnightVelvetTokens.desktopChampagne,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.play_arrow_rounded,
                                size: 18,
                                color: MidnightVelvetTokens.desktopCanvas,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Play Now',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: MidnightVelvetTokens.desktopCanvas,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      InkWell(
                        onTap: () async {
                          final favNotifier =
                              ref.read(favoritesProvider.notifier);
                          if (isSaved) {
                            await favNotifier.removeFavorite(spotlightTrack.id);
                          } else {
                            await favNotifier.addFavorite(spotlightTrack);
                          }
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context)
                            ..hideCurrentSnackBar()
                            ..showSnackBar(
                              SnackBar(
                                content: Text(
                                  isSaved
                                      ? 'Removed "${spotlightTrack.title}" from Favorites'
                                      : 'Saved "${spotlightTrack.title}" to Favorites',
                                ),
                                duration: const Duration(seconds: 2),
                                behavior: SnackBarBehavior.floating,
                              ),
                            );
                        },
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 8),
                          decoration: BoxDecoration(
                            color: MidnightVelvetTokens.desktopSurfaceElevated,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSaved
                                  ? MidnightVelvetTokens.desktopChampagne
                                  : MidnightVelvetTokens.desktopBorderStrong,
                              width: 1.0,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isSaved
                                    ? Icons.bookmark_added_rounded
                                    : Icons.bookmark_add_outlined,
                                size: 16,
                                color: isSaved
                                    ? MidnightVelvetTokens.desktopChampagne
                                    : MidnightVelvetTokens.textDisplay,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                isSaved ? 'Saved' : 'Save Track',
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: isSaved
                                      ? MidnightVelvetTokens.desktopChampagne
                                      : MidnightVelvetTokens.textDisplay,
                                ),
                              ),
                            ],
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
    );
  }

  // ── Quick Filter Chips Row ────────────────────────────────────────────
  Widget _buildFilterChipsRow() {
    return DesktopFilterBar(
      filters: _filters,
      selected: _selectedFilter,
      onSelected: (filter) => setState(() => _selectedFilter = filter),
    );
  }

  // ── Section 2: Popular Artists Row ────────────────────────────────────
  Widget _buildPopularArtistsRow(
      BuildContext context, List<MediaSong> localSongs) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        const gap = 16.0;
        final cardWidth =
            (((totalWidth - (5 * gap)) / 6) * 1.06).clamp(136.0, 178.0);
        final avatarSize = (cardWidth * 0.72).clamp(96.0, 120.0);

        return SizedBox(
          height: avatarSize + 56,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: _curatedPopularArtists.length,
            separatorBuilder: (_, __) => const SizedBox(width: gap),
            itemBuilder: (context, index) {
              final artist = _curatedPopularArtists[index];
              final isHovered = _hoveredArtistId == artist.id;

              return MouseRegion(
                onEnter: (_) => setState(() => _hoveredArtistId = artist.id),
                onExit: (_) => setState(() {
                  if (_hoveredArtistId == artist.id) _hoveredArtistId = null;
                }),
                child: InkWell(
                  onTap: () => _onArtistSelected(
                      artist.id, artist.name, artist.imageUrl),
                  borderRadius: BorderRadius.circular(16),
                  child: SizedBox(
                    width: cardWidth,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // Circular Avatar with Hover Play Badge
                        SizedBox(
                          width: avatarSize,
                          height: avatarSize,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              // Avatar Container
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                width: avatarSize,
                                height: avatarSize,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: isHovered
                                        ? const Color(0x60E5A96A)
                                        : const Color(0x18FFEBF0),
                                    width: isHovered ? 1.8 : 1.2,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color:
                                          Colors.black.withValues(alpha: 0.45),
                                      blurRadius: 12,
                                      offset: const Offset(0, 4),
                                    ),
                                    if (isHovered)
                                      BoxShadow(
                                        color: const Color(0xFFE5A96A)
                                            .withValues(alpha: 0.25),
                                        blurRadius: 16,
                                        spreadRadius: 1,
                                      ),
                                  ],
                                ),
                                child: ClipOval(
                                  child: MieeArtworkImage(
                                    explicitUrl: artist.imageUrl,
                                    fit: BoxFit.cover,
                                    placeholder: _buildArtistMonogram(
                                        artist.name, avatarSize),
                                    errorWidget: _buildArtistMonogram(
                                        artist.name, avatarSize),
                                  ),
                                ),
                              ),

                              // Tactile Play Badge on Bottom-Right of Avatar
                              Positioned(
                                right: 0,
                                bottom: 0,
                                child: AnimatedScale(
                                  scale: isHovered ? 1.0 : 0.88,
                                  duration: const Duration(milliseconds: 140),
                                  child: Tooltip(
                                    message: 'Play ${artist.name}',
                                    child: Material(
                                      color: Colors.transparent,
                                      child: InkWell(
                                        onTap: () => _playArtistTracks(
                                            artist.name, localSongs),
                                        customBorder: const CircleBorder(),
                                        child: Container(
                                          width: 32,
                                          height: 32,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            gradient: const LinearGradient(
                                              begin: Alignment.topLeft,
                                              end: Alignment.bottomRight,
                                              colors: [
                                                Color(0xFFF2C79A),
                                                Color(0xFFE5A96A),
                                              ],
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: Colors.black
                                                    .withValues(alpha: 0.50),
                                                blurRadius: 8,
                                                offset: const Offset(0, 2),
                                              ),
                                            ],
                                          ),
                                          child: const Center(
                                            child: Icon(
                                              Icons.play_arrow_rounded,
                                              size: 20,
                                              color: Color(0xFF16141B),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 9),

                        // Artist Name
                        Text(
                          artist.name,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: isHovered
                                ? const Color(0xFFF2C79A)
                                : const Color(0xFFECE7E2),
                            letterSpacing: -0.1,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),

                        const SizedBox(height: 2),

                        // Role / Subtitle
                        Text(
                          'Artist',
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w400,
                            color: const Color(0xFF9E9793),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  Widget _buildArtistMonogram(String name, double size) {
    final initials = name
        .trim()
        .split(' ')
        .map((p) => p.isNotEmpty ? p[0] : '')
        .take(2)
        .join();
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF2C2433),
            Color(0xFF18151D),
          ],
        ),
      ),
      child: Center(
        child: Text(
          initials,
          style: GoogleFonts.inter(
            fontSize: size * 0.30,
            fontWeight: FontWeight.w700,
            color: const Color(0xFFF2C79A),
          ),
        ),
      ),
    );
  }

  // ── Continue Listening Deduplication & Resolution ─────────────────────
  List<MusicItem> _resolveContinueListeningItems(
    List<HistoryEntry> history,
    List<MediaSong> localSongs,
  ) {
    final result = <MusicItem>[];
    final seenIds = <String>{};
    final seenTitles = <String>{};

    for (final entry in history) {
      if (result.length >= 6) break;
      try {
        final rawTrack = entry.track.toTrack();
        final normId = rawTrack.id.replaceFirst('youtube_', '').trim();
        final normTitle = _cleanTrackTitle(rawTrack.title).toLowerCase();

        if (seenIds.contains(rawTrack.id) ||
            seenIds.contains(normId) ||
            seenTitles.contains(normTitle)) {
          continue;
        }
        seenIds.add(rawTrack.id);
        seenIds.add(normId);
        seenTitles.add(normTitle);

        String resolvedArtwork = rawTrack.imageUrl;
        if (!rawTrack.isYoutube) {
          final localMatch = localSongs.where((s) {
            if (s.id == rawTrack.id || s.id == normId) return true;
            return _cleanTrackTitle(s.title).toLowerCase() == normTitle;
          }).firstOrNull;

          if (localMatch != null && localMatch.artworkPath.isNotEmpty) {
            resolvedArtwork = localMatch.artworkPath;
          }
        }

        result.add(Track(
          id: rawTrack.id,
          title: _cleanTrackTitle(rawTrack.title),
          artist: rawTrack.artist,
          imageUrl: resolvedArtwork,
          duration: rawTrack.duration,
          filePath: rawTrack.filePath,
        ));
      } catch (_) {}
    }

    if (result.length < 6 && localSongs.isNotEmpty) {
      for (final song in localSongs) {
        if (result.length >= 6) break;
        final normId = song.id.trim();
        final normTitle = _cleanTrackTitle(song.title).toLowerCase();
        if (seenIds.contains(normId) || seenTitles.contains(normTitle)) {
          continue;
        }
        seenIds.add(normId);
        seenTitles.add(normTitle);

        result.add(Track(
          id: normId,
          title: _cleanTrackTitle(song.title),
          artist: song.artist,
          imageUrl: song.artworkPath,
          duration: _formatDurationMs(song.durationMs),
          filePath: song.filePath,
        ));
      }
    }

    return result;
  }

  // ── Top Header (Search Pill, Bell, Avatar) ─────────────────────────────
  Widget _buildTopHeader(BuildContext context, UserProfile? userProfile) {
    return Row(
      children: [
        const Spacer(),

        // Search Field Trigger
        InkWell(
          onTap: widget.onSearchTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 220,
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: MidnightVelvetTokens.desktopSurface,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: MidnightVelvetTokens.desktopBorder,
                width: 1.0,
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.search_rounded,
                  size: 16,
                  color: MidnightVelvetTokens.textMuted,
                ),
                const SizedBox(width: 8),
                Text(
                  'Search',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w400,
                    color: MidnightVelvetTokens.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),

        const SizedBox(width: 14),

        // Audio Output & Studio Status Modal
        IconButton(
          icon: const Icon(Icons.notifications_none_rounded),
          iconSize: 18,
          color: const Color(0xFFA8A29E),
          onPressed: () => StudioAudioOutputModal.show(context),
          tooltip: 'Audio Output & Status',
          constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
          padding: EdgeInsets.zero,
        ),

        const SizedBox(width: 8),

        // Circular User Profile Avatar -> Settings
        InkWell(
          onTap: widget.onProfileTap,
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: const Color(0xFF282330),
              border: Border.all(
                color: const Color(0x26FFEBF0),
                width: 1.0,
              ),
            ),
            child: ClipOval(
              child: (userProfile?.avatarUrl != null &&
                      userProfile!.avatarUrl!.isNotEmpty)
                  ? Image.network(
                      userProfile.avatarUrl!,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          _buildAvatarInitial(userProfile),
                    )
                  : _buildAvatarInitial(userProfile),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAvatarInitial(UserProfile? userProfile) {
    final initial = (userProfile?.displayName.trim().isNotEmpty ?? false)
        ? userProfile!.displayName.trim()[0].toUpperCase()
        : 'R';
    return Center(
      child: Text(
        initial,
        style: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: const Color(0xFFECE7E2),
        ),
      ),
    );
  }

  // ── Section 1: Continue Listening Row ─────────────────────────────────
  Widget _buildContinueListeningRow(
    BuildContext context,
    List<MusicItem> items,
  ) {
    if (items.isEmpty) {
      return _buildContinueEmptyState();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        const gap = 16.0;
        final cardWidth =
            (((totalWidth - (5 * gap)) / 6) * 1.06).clamp(136.0, 178.0);

        return SizedBox(
          height: cardWidth + 54,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(width: gap),
            itemBuilder: (context, index) {
              final item = items[index];
              return _buildContinueListeningCard(
                  context, item, items, index, cardWidth);
            },
          ),
        );
      },
    );
  }

  Widget _buildContinueListeningCard(
    BuildContext context,
    MusicItem item,
    List<MusicItem> queue,
    int index,
    double cardWidth,
  ) {
    return InkWell(
      onTap: () {
        ref.read(playerControllerProvider.notifier).setQueue(
              queue,
              startIndex: index,
              playingFrom: 'Continue Listening',
            );
      },
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: cardWidth,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Square Album Artwork
            Container(
              width: cardWidth,
              height: cardWidth,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: const Color(0x10FFEBF0),
                  width: 1.0,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.40),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: MieeArtworkImage(
                  musicItem: item,
                  fit: BoxFit.cover,
                  placeholder: _buildDarkAbstractPlaceholder(index),
                  errorWidget: _buildDarkAbstractPlaceholder(index),
                ),
              ),
            ),

            const SizedBox(height: 8),

            // Track Title
            Text(
              item.displayTitle,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: const Color(0xFFECE7E2),
                letterSpacing: -0.1,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),

            const SizedBox(height: 2),

            // Artist / Meta Subtitle
            Text(
              item.artist,
              style: GoogleFonts.inter(
                fontSize: 10.5,
                fontWeight: FontWeight.w400,
                color: const Color(0xFF9E9793),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  /// Authentic Midnight Velvet studio sleeve artwork placeholder
  Widget _buildDarkAbstractPlaceholder(int index) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2C2433), Color(0xFF18151D)],
        ),
      ),
      child: const Center(
        child: Icon(
          Icons.album_rounded,
          size: 26,
          color: Color(0x60E5A96A),
        ),
      ),
    );
  }

  Widget _buildContinueEmptyState() {
    return Container(
      height: 140,
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.surfaceCard,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: MidnightVelvetTokens.hairlineRim,
          width: 1.0,
        ),
      ),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.music_note_rounded,
              size: 28,
              color: MidnightVelvetTokens.textMuted,
            ),
            const SizedBox(height: 6),
            Text(
              'No Recent Sessions',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: const Color(0xFFECE7E2),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── Section 3: Daily Mixes Row ────────────────────────────────────────
  Widget _buildDailyMixesRow(
    BuildContext context,
    AsyncValue<dynamic> dailyMixAsync,
    List<MediaSong> localSongs,
  ) {
    final existingMixes = <DailyMix>[];
    if (dailyMixAsync.hasValue && dailyMixAsync.value != null) {
      final snapshot = dailyMixAsync.value;
      if (snapshot.mixes is List<DailyMix>) {
        existingMixes.addAll(snapshot.mixes as List<DailyMix>);
      }
    }

    final fullMixes = _resolveFullDailyMixes(existingMixes, localSongs);

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        const gap = 16.0;
        final cardWidth = ((totalWidth - (5 * gap)) / 6).clamp(128.0, 168.0);
        final cardHeight = cardWidth * 1.30;

        return SizedBox(
          height: cardHeight,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            itemCount: fullMixes.length,
            separatorBuilder: (_, __) => const SizedBox(width: gap),
            itemBuilder: (context, index) {
              final mix = fullMixes[index];
              return _buildDailyMixCard(context, mix, index, cardWidth);
            },
          ),
        );
      },
    );
  }

  List<DailyMix> _resolveFullDailyMixes(
      List<DailyMix> existing, List<MediaSong> localSongs) {
    final mixes = List<DailyMix>.from(existing);

    final curatedDefinitions = [
      (title: 'Daily Mix 1', subtitle: 'Warm Acoustic Rotation'),
      (title: 'Daily Mix 2', subtitle: 'Late Night Session'),
      (title: 'Daily Mix 3', subtitle: 'Modern Score Picks'),
      (title: 'Daily Mix 4', subtitle: 'Miee Studio Rotation'),
      (title: 'Daily Mix 5', subtitle: 'Rhythmic Flow Mix'),
      (title: 'Daily Mix 6', subtitle: 'Evening Focus & Chill'),
    ];

    while (mixes.length < 6) {
      final index = mixes.length;
      final def = curatedDefinitions[index % curatedDefinitions.length];

      final sampleTracks = <Track>[];
      if (localSongs.isNotEmpty) {
        final start = (index * 4) % localSongs.length;
        for (var i = 0; i < math.min(4, localSongs.length); i++) {
          final s = localSongs[(start + i) % localSongs.length];
          sampleTracks.add(Track(
            id: s.id,
            title: _cleanTrackTitle(s.title),
            artist: s.artist,
            imageUrl: s.artworkPath,
            duration: _formatDurationMs(s.durationMs),
            filePath: s.filePath,
          ));
        }
      }

      final derivedSubtitle = sampleTracks.isNotEmpty
          ? sampleTracks.map((t) => t.artist).toSet().take(2).join(' • ')
          : def.subtitle;

      mixes.add(DailyMix(
        id: 'curated_mix_${index + 1}',
        title: def.title,
        subtitle: derivedSubtitle,
        tracks: sampleTracks,
        coverImageUrl: null,
      ));
    }

    return mixes.take(6).toList();
  }

  Widget _buildDailyMixCard(
    BuildContext context,
    DailyMix mix,
    int index,
    double cardWidth,
  ) {
    final artworkWidth = cardWidth - 18;
    final artworkHeight = artworkWidth * 0.92;

    return InkWell(
      onTap: () {
        if (mix.tracks.isNotEmpty) {
          ref.read(playerControllerProvider.notifier).playDailyMix(mix);
          return;
        }
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                'Play a few tracks or scan local folders to populate "${mix.title}".',
              ),
              duration: const Duration(seconds: 2),
              behavior: SnackBarBehavior.floating,
            ),
          );
      },
      borderRadius: BorderRadius.circular(14),
      child: Container(
        width: cardWidth,
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: const Color(0xFF16141B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: const Color(0x14FFEBF0),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.40),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: artworkWidth,
              height: artworkHeight,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: _buildDailyMixArtwork(mix, index),
              ),
            ),

            const SizedBox(height: 7),

            // Mix Title
            Text(
              mix.title,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: const Color(0xFFECE7E2),
                letterSpacing: -0.1,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),

            const SizedBox(height: 1.5),

            // Artist / Subtitle
            Text(
              mix.subtitle,
              style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: FontWeight.w400,
                color: const Color(0xFF9E9793),
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDailyMixArtwork(DailyMix mix, int index) {
    final coverUrl = mix.coverImageUrl;
    if (coverUrl != null && coverUrl.isNotEmpty) {
      return MieeArtworkImage(
        explicitUrl: coverUrl,
        fit: BoxFit.cover,
        placeholder: _buildAbstractMixPlaceholder(index),
        errorWidget: _buildAbstractMixPlaceholder(index),
      );
    }
    if (mix.tracks.isNotEmpty) {
      return MieeArtworkImage(
        musicItem: mix.tracks.first,
        fit: BoxFit.cover,
        placeholder: _buildAbstractMixPlaceholder(index),
        errorWidget: _buildAbstractMixPlaceholder(index),
      );
    }
    return _buildAbstractMixPlaceholder(index);
  }

  /// Authentic Midnight Velvet editorial mix artwork sleeve placeholder
  Widget _buildAbstractMixPlaceholder(int index) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF2C2433), Color(0xFF18151D)],
        ),
      ),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.album_rounded,
              size: 28,
              color: const Color(0xFFE5A96A).withValues(alpha: 0.72),
            ),
            const SizedBox(height: 4),
            Text(
              'MIX 0${(index % 6) + 1}',
              style: GoogleFonts.inter(
                fontSize: 9.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.0,
                color: const Color(0xFFC7A280),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
