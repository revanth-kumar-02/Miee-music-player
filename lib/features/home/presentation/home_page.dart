import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../app/theme/app_colors.dart';
import '../../notifications/presentation/widgets/notification_sheet.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../core/audio/playback_state.dart';
import '../../../core/audio/providers.dart';
import '../../../core/storage/adapters/history_entry.dart';
import '../../history/domain/listening_event.dart';
import '../../media/domain/models.dart';
import '../../media/providers/media_providers.dart';
import '../../../shared/models/music_item.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/widgets.dart';
import '../../../shared/widgets/waveform_widget.dart';
import '../../recommendations/providers/recommendation_providers.dart';
import '../../recommendations/data/recommendation_service.dart';
import '../../youtube/domain/music_result_classifier.dart';
import '../../playlists/domain/playlist_model.dart';
import '../../playlists/providers/playlist_providers.dart';
import '../../playlists/presentation/widgets/create_playlist_dialog.dart';
import '../../library/providers/library_providers.dart';
import '../../rooms/providers/room_providers.dart';
import 'widgets/artist_rotation_section.dart';
import 'widgets/daily_mixes_section.dart';
import '../../artwork/presentation/miee_artwork_image.dart';

/// Recreated Miee Home Screen matching the reference design:
/// - Vanilla Cream primary canvas
/// - Editorial hero banner: "Music for a calmer you.", "Play now" button in Dusty Rose
/// - Carousel indicators and pagination arrows
/// - "Made for you" section with genuine playlists, liked songs, and discovery cards
/// - Seamless integration of personalized recommendations and local spotlight
class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  @override
  Widget build(BuildContext context) {
    final localSongs = ref.watch(songsProvider);
    final localAlbums = ref.watch(albumsProvider);
    final recsAsync = ref.watch(recommendationSectionsProvider);
    final currentTrack =
        ref.watch(playerControllerProvider.select((s) => s.currentTrack));
    final playlists = ref.watch(allPlaylistsProvider);
    final favorites = ref.watch(favoritesProvider);
    final recentlyPlayedAsync = ref.watch(recentlyPlayedProvider);
    final queueManager = ref.watch(queueManagerProvider);

    final recentEntries = recentlyPlayedAsync.valueOrNull ?? [];
    final cloudHistory = recsAsync.valueOrNull?.recentlyPlayed ?? [];

    final recentlyPlayedTracks = _resolveRecentlyPlayedTracks(
      recentEntries: recentEntries,
      cloudHistory: cloudHistory,
      localSongs: localSongs,
      limit: 10,
    );

    final continueTrack = _resolveContinueListeningTrack(
      recentEntries: recentEntries,
      cloudHistory: cloudHistory,
      localSongs: localSongs,
    );
    final continueQueue = continueTrack != null
        ? _resolveContinueListeningQueue(
            targetTrack: continueTrack,
            recentEntries: recentEntries,
            localSongs: localSongs,
            activeQueue: queueManager.queue,
          )
        : <MusicItem>[];

    final hour = DateTime.now().hour;
    final greetingPrefix = hour < 12
        ? 'GOOD MORNING'
        : (hour < 17 ? 'GOOD AFTERNOON' : 'GOOD EVENING');

    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 960;

    return Scaffold(
      backgroundColor: context.colors.backgroundPrimary,
      appBar: isDesktop
          ? null
          : MieeBrandHeader(
              showProfileAvatar: true,
              onNotificationTap: () => NotificationSheet.show(context),
            ),
      body: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: isDesktop ? 28.0 : AppSpacing.marginMobile,
          vertical: 12.0,
        ),
        physics: const BouncingScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ── 1. Editorial Hero Banner ────────────────────────────────────
            _buildEditorialHeroBanner(
                context, greetingPrefix, recsAsync, localSongs),

            const SizedBox(height: 24),

            // ── 2. Continue Listening Shelf (Reference Screen 1) ───────────
            _buildContinueListeningShelf(
              context: context,
              continueTrack: continueTrack,
              continueQueue: continueQueue,
              recentlyPlayedTracks: recentlyPlayedTracks,
              recsAsync: recsAsync,
              localSongs: localSongs,
            ),

            const SizedBox(height: 28),

            // ── 3. Daily Mixes Section (Vinyl Record Motif) ─────────────────
            const DailyMixesSection(),

            const SizedBox(height: 32),

            // ── 4. "Made for you" Section ───────────────────────────────────
            _buildMadeForYouSection(
                context, playlists, favorites, recsAsync.valueOrNull),

            const SizedBox(height: 28),

            // ── 4.5 Listen Together Banner ──────────────────────────────────
            _buildListenTogetherBanner(context),

            const SizedBox(height: 32),

            // ── 5. Recently Played (Instant Local Data - Never Blocks) ───────
            if (recentlyPlayedTracks.isNotEmpty) ...[
              _buildRecentlyPlayedList(
                context,
                recentlyPlayedTracks,
                currentTrack,
              ),
              const SizedBox(height: 32),
            ],

            // ── 6. Personalized Cloud Recommendations ───────────────────────
            recsAsync.when(
              data: (sections) => _buildPersonalizedShelves(
                context,
                sections,
                currentTrack,
              ),
              loading: () => const SizedBox.shrink(),
              error: (e, _) => _buildDiscoveryErrorBanner(context, e),
            ),

            // ── 5. Local Music Spotlight (if present) ───────────────────────
            if (localSongs.isNotEmpty) ...[
              _buildSectionTitle('Local Tracks'),
              const SizedBox(height: 14),
              _buildLocalTracksList(localAlbums, localSongs),
              const SizedBox(height: 32),
            ],

            if (localAlbums.isNotEmpty) ...[
              _buildSectionTitle('Local Albums'),
              const SizedBox(height: 14),
              _buildAlbumsGrid(context, localAlbums, localSongs),
              const SizedBox(height: 32),
            ],

            SizedBox(
                height: isDesktop
                    ? 32.0
                    : 120.0 + MediaQuery.of(context).padding.bottom),
          ],
        ),
      ),
    );
  }

  Widget _buildListenTogetherBanner(BuildContext context) {
    final activeRoom = ref.watch(activeRoomProvider);

    if (activeRoom != null) {
      return InkWell(
        onTap: () => context.push('/rooms/active'),
        borderRadius: BorderRadius.circular(16),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            color: context.colors.textPrimary,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: context.colors.textPrimary.withOpacity(0.25),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: context.colors.accentTint.withOpacity(0.2),
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.groups_rounded,
                    color: context.colors.accentTint, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: const BoxDecoration(
                            color: Colors.greenAccent,
                            shape: BoxShape.circle,
                          ),
                        ),
                        SizedBox(width: 6),
                        Text(
                          'LISTENING TOGETHER • ${activeRoom.joinCode}',
                          style: GoogleFonts.geist(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 1.2,
                            color: context.colors.accentTint,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: 2),
                    Text(
                      activeRoom.name,
                      style: GoogleFonts.playfairDisplay(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: context.colors.backgroundPrimary,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(Icons.arrow_forward_ios_rounded,
                  color: context.colors.backgroundPrimary, size: 14),
            ],
          ),
        ),
      );
    }

    return InkWell(
      onTap: () => context.push('/rooms'),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: context.colors.surfaceCard,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.colors.borderSubtle),
          boxShadow: [
            BoxShadow(
              color: context.colors.textPrimary.withOpacity(0.04),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              padding: EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: context.colors.accentTint.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(Icons.groups_outlined,
                  color: context.colors.accentTint, size: 22),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Listen Together',
                    style: GoogleFonts.playfairDisplay(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: context.colors.textPrimary,
                    ),
                  ),
                  SizedBox(height: 2),
                  Text(
                    'Host or join private rooms with up to 5 friends',
                    style: GoogleFonts.geist(
                      fontSize: 11,
                      color: context.colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Container(
              padding: EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: context.colors.textPrimary,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                'Join',
                style: GoogleFonts.geist(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: context.colors.backgroundPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ── EDITORIAL HERO BANNER ──────────────────────────────────────────────────

  Widget _buildEditorialHeroBanner(
    BuildContext context,
    String greeting,
    AsyncValue<RecommendationSections> recsAsync,
    List<MediaSong> localSongs,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isNarrow = constraints.maxWidth < 600;

        return Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(
            horizontal: isNarrow ? 20 : 28,
            vertical: isNarrow ? 22 : 26,
          ),
          decoration: BoxDecoration(
            color: context.colors.surfaceCard,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: context.colors.surfaceInput.withValues(alpha: 0.7),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: context.colors.textPrimary.withValues(alpha: 0.04),
                blurRadius: 18,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Left: Asymmetrical Headline with "focus." in Electric Cobalt
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    RichText(
                      text: TextSpan(
                        children: [
                          TextSpan(
                            text: 'Music for\n',
                            style: GoogleFonts.geist(
                              fontSize: isNarrow ? 26 : 30,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              height: 1.15,
                              color: context.colors.textPrimary,
                            ),
                          ),
                          TextSpan(
                            text: 'your ',
                            style: GoogleFonts.geist(
                              fontSize: isNarrow ? 26 : 30,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              height: 1.15,
                              color: context.colors.textPrimary,
                            ),
                          ),
                          TextSpan(
                            text: 'focus.',
                            style: GoogleFonts.geist(
                              fontSize: isNarrow ? 26 : 30,
                              fontWeight: FontWeight.w800,
                              letterSpacing: -0.6,
                              height: 1.15,
                              color: context.colors.accentCobalt,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(width: 16),

              // Right: Rounded artwork tile with overlapping circular Electric Cobalt play button
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: isNarrow ? 110 : 124,
                    height: isNarrow ? 110 : 124,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF2563EB),
                          Color(0xFF1D4ED8),
                          Color(0xFF0F172A),
                        ],
                      ),
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(22),
                            child: Image.asset(
                              'assets/images/banner_discover.png',
                              fit: BoxFit.cover,
                              alignment: Alignment.center,
                              errorBuilder: (_, __, ___) => const Center(
                                child: Icon(
                                  Icons.headphones_rounded,
                                  size: 52,
                                  color: Colors.white70,
                                ),
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(22),
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: 0.35),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Floating circular Electric Cobalt play button overlapping bottom-left
                  Positioned(
                    left: -12,
                    bottom: -12,
                    child: Material(
                      color: context.colors.accentCobalt,
                      shape: const CircleBorder(),
                      elevation: 4,
                      shadowColor:
                          context.colors.accentCobalt.withValues(alpha: 0.4),
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () {
                          recsAsync.whenData((sections) {
                            final targetTrack = sections.featuredTrack ??
                                sections.popularTracks.firstOrNull ??
                                sections.fromYourArtists.firstOrNull ??
                                sections.discoverMore.firstOrNull;
                            final queue = sections.popularTracks.isNotEmpty
                                ? sections.popularTracks
                                : (sections.fromYourArtists.isNotEmpty
                                    ? sections.fromYourArtists
                                    : sections.discoverMore);

                            if (targetTrack != null) {
                              ref
                                  .read(playerControllerProvider.notifier)
                                  .selectTrack(
                                    targetTrack,
                                    queue,
                                    playingFrom: 'Featured Music',
                                  );
                            } else if (localSongs.isNotEmpty) {
                              ref
                                  .read(playerControllerProvider.notifier)
                                  .selectTrack(
                                    localSongs.first,
                                    localSongs,
                                    playingFrom: 'Local Music',
                                  );
                            } else {
                              context.go('/search');
                            }
                          });
                        },
                        child: const SizedBox(
                          width: 44,
                          height: 44,
                          child: Icon(
                            Icons.play_arrow_rounded,
                            size: 26,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  // ── CONTINUE LISTENING SHELF (Reference Screen 1) ─────────────────────────

  Widget _buildContinueListeningShelf({
    required BuildContext context,
    required MusicItem? continueTrack,
    required List<MusicItem> continueQueue,
    required List<Track> recentlyPlayedTracks,
    required AsyncValue<RecommendationSections> recsAsync,
    required List<MediaSong> localSongs,
  }) {
    final currentPlayingTrack =
        ref.watch(playerControllerProvider.select((s) => s.currentTrack));
    final isPlaying = ref.watch(playerControllerProvider
        .select((s) => s.status == PlaybackStatus.playing));
    final position =
        ref.watch(playerControllerProvider.select((s) => s.position));
    final duration =
        ref.watch(playerControllerProvider.select((s) => s.duration));

    // Resolve featured active song for the Cobalt Card
    final featuredSong = continueTrack ??
        (recentlyPlayedTracks.isNotEmpty ? recentlyPlayedTracks.first : null) ??
        (localSongs.isNotEmpty ? localSongs.first : null) ??
        recsAsync.valueOrNull?.popularTracks.firstOrNull ??
        recsAsync.valueOrNull?.featuredTrack;

    final isThisTrackPlaying = isPlaying &&
        currentPlayingTrack != null &&
        featuredSong != null &&
        isSameTrackId(currentPlayingTrack.id, featuredSong.id);

    final activeProgress = (duration.inMilliseconds > 0 && isThisTrackPlaying)
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : (featuredSong != null ? 0.35 : 0.0);

    // Candidates for adjacent cards
    final adjacentCandidates = <MusicItem>[];
    for (final t in recentlyPlayedTracks) {
      if (featuredSong != null && isSameTrackId(t.id, featuredSong.id))
        continue;
      adjacentCandidates.add(t);
    }
    if (adjacentCandidates.length < 3 && recsAsync.valueOrNull != null) {
      for (final t in recsAsync.valueOrNull!.popularTracks) {
        if (adjacentCandidates.length >= 4) break;
        if (featuredSong != null && isSameTrackId(t.id, featuredSong.id))
          continue;
        if (!adjacentCandidates.any((c) => isSameTrackId(c.id, t.id))) {
          adjacentCandidates.add(t);
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Section Header
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                'Continue Listening',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.geist(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: context.colors.textPrimary,
                  letterSpacing: -0.3,
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => context.go('/search'),
              child: Row(
                children: [
                  Text(
                    'See All',
                    style: GoogleFonts.geist(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: context.colors.textSecondary,
                    ),
                  ),
                  SizedBox(width: 2),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: context.colors.textSecondary,
                  ),
                ],
              ),
            ),
          ],
        ),

        const SizedBox(height: 12),

        // Horizontal Shelf
        SizedBox(
          height: 88,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            children: [
              // 1. Featured Active Electric Cobalt Card with Live Mini Waveform
              if (featuredSong != null)
                GestureDetector(
                  onTap: () {
                    if (isThisTrackPlaying) {
                      ref.read(playerControllerProvider.notifier).pause();
                    } else if (currentPlayingTrack != null &&
                        isSameTrackId(
                            currentPlayingTrack.id, featuredSong.id)) {
                      ref.read(playerControllerProvider.notifier).play();
                    } else {
                      ref.read(playerControllerProvider.notifier).selectTrack(
                            featuredSong,
                            continueQueue.isNotEmpty
                                ? continueQueue
                                : [featuredSong, ...adjacentCandidates],
                            playingFrom: 'Continue Listening',
                          );
                    }
                  },
                  child: Container(
                    width: 178,
                    height: 88,
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: context.colors.accentCobalt,
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: [
                        BoxShadow(
                          color: context.colors.accentCobalt
                              .withValues(alpha: 0.3),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // Row with Play button & Song/Artist
                        Row(
                          children: [
                            Container(
                              width: 32,
                              height: 32,
                              decoration: const BoxDecoration(
                                color: Colors.white,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                isThisTrackPlaying
                                    ? Icons.pause_rounded
                                    : Icons.play_arrow_rounded,
                                color: context.colors.accentCobalt,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    featuredSong.displayTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.geist(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    featuredSong.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.geist(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white70,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),

                        // Live Mini Waveform
                        WaveformWidget(
                          key: ValueKey(featuredSong.id),
                          height: 16,
                          barCount: 22,
                          isPlaying: isThisTrackPlaying,
                          activeProgress: activeProgress,
                          customHeights: WaveformWidget.heightsForTrack(
                            featuredSong.id,
                            title: featuredSong.title,
                            artist: featuredSong.artist,
                          ),
                          activeColor: Colors.white,
                          inactiveColor: Colors.white.withValues(alpha: 0.35),
                          onScrub: (val) {
                            if (duration.inMilliseconds > 0 &&
                                isThisTrackPlaying) {
                              ref.read(playerControllerProvider.notifier).seek(
                                    Duration(
                                        milliseconds:
                                            (val * duration.inMilliseconds)
                                                .round()),
                                  );
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                ),

              // 2. Adjacent Track Tiles
              for (final track in adjacentCandidates) ...[
                const SizedBox(width: 10),
                GestureDetector(
                  onTap: () {
                    ref.read(playerControllerProvider.notifier).selectTrack(
                          track,
                          [track, ...adjacentCandidates],
                          playingFrom: 'Continue Listening',
                        );
                  },
                  child: Container(
                    width: 84,
                    height: 88,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      color: context.colors.surfaceInput,
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          MieeArtworkImage(
                            musicItem: track,
                            explicitUrl: track.imageUrl,
                            width: 84,
                            height: 88,
                            borderRadius: BorderRadius.circular(16),
                            fit: BoxFit.cover,
                          ),
                          // Subtle gradient sheen
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: 0.45),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            bottom: 6,
                            left: 6,
                            right: 6,
                            child: Text(
                              track.displayTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.geist(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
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
          ),
        ),
      ],
    );
  }

  // ── "MADE FOR YOU" SECTION ─────────────────────────────────────────────────

  Widget _buildMadeForYouSection(
    BuildContext context,
    List<PlaylistModel> playlists,
    List<Track> favorites,
    RecommendationSections? recs,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Section Header Row
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                'Made for you',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.playfairDisplay(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: context.colors.textPrimary,
                ),
              ),
            ),
            const SizedBox(width: 8),
            InkWell(
              onTap: () => context.go('/playlists'),
              child: Row(
                children: [
                  Text(
                    'See all',
                    style: GoogleFonts.geist(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: context.colors.textSecondary,
                    ),
                  ),
                  SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: context.colors.textSecondary,
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Horizontal Grid of Artwork Cards (Liked Songs, User Playlists, Discover Tracks, New Playlist)
        SizedBox(
          height: 215,
          child: ListView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            children: [
              // 1. Liked Songs Card
              _buildCustomMadeForYouCard(
                title: 'Liked Songs',
                subtitle:
                    '${favorites.length} ${favorites.length == 1 ? 'song' : 'songs'}',
                artwork: Container(
                  width: 154,
                  height: 154,
                  decoration: BoxDecoration(
                    color: context.colors.accentTint,
                    borderRadius: BorderRadius.circular(14),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        context.colors.accentTint,
                        const Color(0xFFC77987),
                      ],
                    ),
                  ),
                  child: Center(
                    child: Icon(
                      Icons.favorite_rounded,
                      size: 52,
                      color: context.colors.surfaceCard,
                    ),
                  ),
                ),
                onTap: () {
                  try {
                    context.push('/liked-songs');
                  } catch (_) {
                    context.go('/liked-songs');
                  }
                },
              ),
              const SizedBox(width: 16),

              // 2. Real User Playlists
              for (final playlist in playlists) ...[
                _buildCustomMadeForYouCard(
                  title: playlist.name,
                  subtitle:
                      '${playlist.songCount} ${playlist.songCount == 1 ? 'song' : 'songs'}',
                  artwork: Container(
                    width: 154,
                    height: 154,
                    decoration: BoxDecoration(
                      color: context.colors.surfaceInput,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: context.colors.borderSubtle,
                        width: 1.0,
                      ),
                    ),
                    child: (playlist.effectiveCoverUrl != null &&
                            playlist.effectiveCoverUrl!.isNotEmpty)
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child:
                                _buildCoverImage(playlist.effectiveCoverUrl!),
                          )
                        : Center(
                            child: Icon(
                              Icons.queue_music_rounded,
                              size: 44,
                              color: context.colors.textPrimary,
                            ),
                          ),
                  ),
                  onTap: () =>
                      context.push('/playlist/${playlist.id}', extra: playlist),
                ),
                const SizedBox(width: 16),
              ],

              // 3. Recommended Tracks from Discover More (filtered for music eligibility)
              if (recs != null && recs.discoverMore.isNotEmpty) ...[
                for (final track in recs.discoverMore
                    .where((t) =>
                        MusicResultClassifier.evaluateRecommendationEligibility(
                          title: t is Track ? (t.rawTitle ?? t.title) : t.title,
                          artist:
                              t is Track ? (t.rawArtist ?? t.artist) : t.artist,
                          album: t.album,
                          duration: t.duration,
                        ).eligible)
                    .take(4)) ...[
                  _buildCustomMadeForYouCard(
                    title: track.title,
                    subtitle: track.artist,
                    artwork: Container(
                      width: 154,
                      height: 154,
                      decoration: BoxDecoration(
                        color: context.colors.surfaceInput,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: context.colors.borderSubtle,
                          width: 1.0,
                        ),
                      ),
                      child: MieeArtworkImage(
                        musicItem: track,
                        explicitUrl: track.imageUrl,
                        borderRadius: BorderRadius.circular(14),
                        fit: BoxFit.cover,
                        errorWidget: Center(
                          child: Icon(
                            Icons.music_note_rounded,
                            size: 44,
                            color: context.colors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                    onTap: () {
                      ref.read(playerControllerProvider.notifier).selectTrack(
                            track,
                            recs.discoverMore,
                            playingFrom: 'Discover',
                          );
                    },
                  ),
                  const SizedBox(width: 16),
                ],
              ],

              // 4. Create Playlist Action Card
              _buildCustomMadeForYouCard(
                title: 'Create Playlist',
                subtitle: 'Add custom mix',
                artwork: Container(
                  width: 154,
                  height: 154,
                  decoration: BoxDecoration(
                    color: context.colors.borderSubtle.withOpacity(0.6),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: context.colors.textSecondary.withOpacity(0.3),
                      width: 1.5,
                    ),
                  ),
                  child: Center(
                    child: Icon(
                      Icons.add_rounded,
                      size: 48,
                      color: context.colors.textPrimary,
                    ),
                  ),
                ),
                onTap: () => showCreatePlaylistDialog(context),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildCustomMadeForYouCard({
    required String title,
    required String subtitle,
    required Widget artwork,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 154,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            artwork,
            const SizedBox(height: 8),

            // Card Title
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.geist(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: context.colors.textPrimary,
              ),
            ),
            const SizedBox(height: 2),

            // Card Subtitle
            Text(
              subtitle,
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
    );
  }

  // ── PERSONALIZED SHELVES (Riverpod Recommendation Sections) ────────────────

  Widget _buildPersonalizedShelves(
    BuildContext context,
    RecommendationSections sections,
    MusicItem? currentTrack,
  ) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth >= 960;
    final trendingList = sections.trendingTracks.isNotEmpty
        ? sections.trendingTracks
        : sections.popularTracks;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── 1. Trending Now (Official Top Charts) ────────────────────────────
        if (trendingList.isNotEmpty) ...[
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              _buildSectionTitle('Trending Now'),
              Text(
                '${trendingList.length} tracks',
                style: GoogleFonts.geist(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: context.colors.textSecondary,
                ),
              ),
            ],
          ),
          SizedBox(height: 6),
          Text(
            'Official top charts and popular releases',
            style: GoogleFonts.geist(
              fontSize: 13,
              color: context.colors.textSecondary,
            ),
          ),
          const SizedBox(height: 14),

          // Responsive grid/row of trending song cards
          if (isDesktop) ...[
            Wrap(
              spacing: 16,
              runSpacing: 14,
              children: [
                for (int i = 0; i < trendingList.length; i++)
                  _buildPopularTrackCard(
                    context,
                    trendingList[i],
                    currentTrack?.id == trendingList[i].id,
                    trendingList,
                    width: (screenWidth - 56 - 32) / 3,
                    rankIndex: i + 1,
                  ),
              ],
            ),
          ] else ...[
            SizedBox(
              height: 84,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                itemCount: trendingList.length,
                separatorBuilder: (_, __) => const SizedBox(width: 14),
                itemBuilder: (context, index) {
                  final track = trendingList[index];
                  return _buildPopularTrackCard(
                    context,
                    track,
                    currentTrack?.id == track.id,
                    trendingList,
                    width: 270,
                    rankIndex: index + 1,
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 36),
        ],

        // ── 1.5 Recent Releases (Distinguished by Release Date) ──────────────
        if (sections.recentReleases.isNotEmpty) ...[
          _buildSectionTitle('Recent Releases'),
          SizedBox(height: 6),
          Text(
            'Freshly released singles and songs',
            style: GoogleFonts.geist(
              fontSize: 13,
              color: context.colors.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 200,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: sections.recentReleases.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (context, index) {
                final track = sections.recentReleases[index];
                return _buildRecentReleaseCard(
                  context,
                  track,
                  currentTrack?.id == track.id,
                  sections.recentReleases,
                );
              },
            ),
          ),
          const SizedBox(height: 36),
        ],

        // ── 2. Artists to Explore ────────────────────────────────────────────
        if (sections.relatedArtists.isNotEmpty) ...[
          _buildSectionTitle('Artists to Explore'),
          SizedBox(height: 6),
          Text(
            'Verified artists across genres and languages',
            style: GoogleFonts.geist(
              fontSize: 13,
              color: context.colors.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 125,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: sections.relatedArtists.length,
              separatorBuilder: (_, __) => const SizedBox(width: 18),
              itemBuilder: (context, index) {
                final artist = sections.relatedArtists[index];
                return GestureDetector(
                  onTap: () =>
                      context.push('/artist/${artist.id}', extra: artist),
                  child: Column(
                    children: [
                      Container(
                        padding: EdgeInsets.all(2.5),
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: context.colors.accentTint.withOpacity(0.5),
                            width: 1.5,
                          ),
                        ),
                        child: CircleAvatar(
                          radius: 36,
                          backgroundColor: context.colors.surfaceInput,
                          backgroundImage: artist.hasValidImage
                              ? NetworkImage(artist.imageUrl)
                              : null,
                          child: !artist.hasValidImage
                              ? Text(
                                  artist.name.isNotEmpty
                                      ? artist.name[0].toUpperCase()
                                      : 'A',
                                  style: GoogleFonts.geist(
                                    fontWeight: FontWeight.bold,
                                    color: context.colors.textPrimary,
                                  ),
                                )
                              : null,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: 84,
                        child: Text(
                          artist.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.geist(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: context.colors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 36),
        ],

        // ── 3. From Your Artists (Cross-Platform Dynamic Rotation) ──────────
        if (sections.favoriteArtists.isNotEmpty ||
            sections.fromYourArtists.isNotEmpty) ...[
          ArtistRotationSection(
            artists: sections.favoriteArtists,
            initialTracks: sections.fromYourArtists,
          ),
        ],

        // ── 4. Discover More ─────────────────────────────────────────────────
        if (sections.discoverMore.isNotEmpty) ...[
          _buildSectionTitle('Discover More'),
          SizedBox(height: 6),
          Text(
            'Handpicked individual tracks for your session',
            style: GoogleFonts.geist(
              fontSize: 13,
              color: context.colors.textSecondary,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 200,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              itemCount: sections.discoverMore.length,
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (context, index) {
                final track = sections.discoverMore[index];
                final isPlaying = currentTrack?.id == track.id;

                return GestureDetector(
                  onTap: () {
                    ref.read(playerControllerProvider.notifier).selectTrack(
                        track, sections.discoverMore,
                        playingFrom: 'Discover More');
                  },
                  child: SizedBox(
                    width: 144,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Stack(
                          children: [
                            MieeArtworkImage(
                              musicItem: track,
                              explicitUrl: track.imageUrl,
                              width: 144,
                              height: 144,
                              borderRadius: BorderRadius.circular(14),
                              fit: BoxFit.cover,
                              errorWidget: Container(
                                width: 144,
                                height: 144,
                                color: context.colors.surfaceInput,
                                child: Icon(Icons.music_note,
                                    color: context.colors.textPrimary),
                              ),
                            ),
                            if (isPlaying)
                              Positioned(
                                right: 8,
                                bottom: 8,
                                child: Container(
                                  padding: EdgeInsets.all(6),
                                  decoration: BoxDecoration(
                                    color: context.colors.accentTint,
                                    shape: BoxShape.circle,
                                  ),
                                  child: Icon(
                                    Icons.equalizer_rounded,
                                    color: context.colors.surfaceCard,
                                    size: 16,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          track.displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.geist(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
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
                            fontSize: 11,
                            color: context.colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 36),
        ],
      ],
    );
  }

  Widget _buildRecentReleaseCard(
    BuildContext context,
    MusicItem track,
    bool isPlaying,
    List<MusicItem> queue,
  ) {
    return Consumer(
      builder: (context, ref, _) {
        final isTrackLoading = ref.watch(
          playerControllerProvider.select((s) =>
              s.loadingTrackId != null &&
              isSameTrackId(s.loadingTrackId, track.id)),
        );

        return GestureDetector(
          onTap: isTrackLoading
              ? null
              : () {
                  ref.read(playerControllerProvider.notifier).selectTrack(
                        track,
                        queue,
                        playingFrom: 'Recent Releases',
                      );
                },
          child: SizedBox(
            width: 144,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Stack(
                  children: [
                    MieeArtworkImage(
                      musicItem: track,
                      explicitUrl: track.imageUrl,
                      width: 144,
                      height: 144,
                      borderRadius: BorderRadius.circular(14),
                      fit: BoxFit.cover,
                      errorWidget: Container(
                        width: 144,
                        height: 144,
                        color: context.colors.surfaceInput,
                        child: Icon(Icons.music_note,
                            color: context.colors.textPrimary),
                      ),
                    ),
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Container(
                        padding:
                            EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                        decoration: BoxDecoration(
                          color: context.colors.textPrimary.withOpacity(0.75),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'NEW',
                          style: GoogleFonts.geist(
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: context.colors.surfaceCard,
                          ),
                        ),
                      ),
                    ),
                    if (isPlaying)
                      Positioned(
                        right: 8,
                        bottom: 8,
                        child: Container(
                          padding: EdgeInsets.all(6),
                          decoration: BoxDecoration(
                            color: context.colors.accentTint,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            Icons.equalizer_rounded,
                            color: context.colors.surfaceCard,
                            size: 16,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  track.displayTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.geist(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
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
                    fontSize: 11,
                    color: context.colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPopularTrackCard(
    BuildContext context,
    MusicItem track,
    bool isPlaying,
    List<MusicItem> queue, {
    required double width,
    int? rankIndex,
  }) {
    return Consumer(
      builder: (context, ref, _) {
        final isTrackLoading = ref.watch(
          playerControllerProvider.select((s) =>
              s.loadingTrackId != null &&
              isSameTrackId(s.loadingTrackId, track.id)),
        );

        return InkWell(
          onTap: isTrackLoading
              ? null
              : () {
                  ref.read(playerControllerProvider.notifier).selectTrack(
                        track,
                        queue,
                        playingFrom: 'Trending Now',
                      );
                },
          borderRadius: BorderRadius.circular(14),
          child: Container(
            width: width,
            padding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: context.colors.surfaceCard,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: (isPlaying || isTrackLoading)
                    ? context.colors.accentTint
                    : context.colors.borderSubtle,
                width: (isPlaying || isTrackLoading) ? 1.5 : 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: context.colors.textPrimary.withOpacity(0.04),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              children: [
                if (rankIndex != null) ...[
                  SizedBox(
                    width: 20,
                    child: Text(
                      '$rankIndex',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.geist(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: (isPlaying || isTrackLoading)
                            ? context.colors.accentTint
                            : context.colors.textSecondary.withOpacity(0.8),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                MieeArtworkImage(
                  musicItem: track,
                  explicitUrl: track.imageUrl,
                  width: 52,
                  height: 52,
                  borderRadius: BorderRadius.circular(10),
                  fit: BoxFit.cover,
                  errorWidget: Container(
                    width: 52,
                    height: 52,
                    color: context.colors.surfaceInput,
                    child: Icon(
                      Icons.music_note_rounded,
                      color: context.colors.textPrimary,
                      size: 24,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        track.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.geist(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: (isPlaying || isTrackLoading)
                              ? context.colors.accentTint
                              : context.colors.textPrimary,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        track.artist,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.geist(
                          fontSize: 11,
                          color: context.colors.textSecondary,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        track.duration,
                        style: GoogleFonts.geist(
                          fontSize: 10,
                          color: context.colors.textSecondary.withOpacity(0.8),
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: (isPlaying || isTrackLoading)
                        ? context.colors.accentTint
                        : context.colors.surfaceInput.withOpacity(0.4),
                    shape: BoxShape.circle,
                  ),
                  child: isTrackLoading
                      ? Center(
                          child: SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.0,
                              valueColor: AlwaysStoppedAnimation<Color>(
                                  context.colors.surfaceCard),
                            ),
                          ),
                        )
                      : Icon(
                          isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          size: 20,
                          color: isPlaying
                              ? context.colors.surfaceCard
                              : context.colors.textPrimary,
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildDiscoveryErrorBanner(BuildContext context, Object error) {
    return Container(
      margin: EdgeInsets.symmetric(vertical: 24),
      padding: EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.colors.surfaceCard,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.colors.surfaceInput),
        boxShadow: [
          BoxShadow(
            color: context.colors.textPrimary.withOpacity(0.04),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: context.colors.surfaceInput.withOpacity(0.5),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.music_off_rounded,
              color: context.colors.textPrimary,
              size: 26,
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Music Discovery Offline or Unavailable',
                  style: GoogleFonts.geist(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: context.colors.textPrimary,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  'Could not fetch online recommendations. Check your connection or retry.',
                  style: GoogleFonts.geist(
                    fontSize: 12,
                    color: context.colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          ElevatedButton.icon(
            onPressed: () {
              ref.invalidate(recommendationSectionsProvider);
            },
            icon: Icon(Icons.refresh_rounded, size: 16),
            label: Text('Retry'),
            style: ElevatedButton.styleFrom(
              backgroundColor: context.colors.accentTint,
              foregroundColor: context.colors.surfaceCard,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            ),
          ),
        ],
      ),
    );
  }

  // ── LOCAL SPOTLIGHT HELPERS ────────────────────────────────────────────────

  Widget _buildSectionTitle(String title) {
    return Text(
      title,
      style: GoogleFonts.playfairDisplay(
        fontSize: 20,
        fontWeight: FontWeight.bold,
        color: context.colors.textPrimary,
      ),
    );
  }

  MusicItem? _resolveContinueListeningTrack({
    required List<HistoryEntry> recentEntries,
    required List<ListeningEvent> cloudHistory,
    required List<MediaSong> localSongs,
  }) {
    try {
      // 1. Check local Hive recently played entries (sorted newest first)
      if (recentEntries.isNotEmpty) {
        final sorted = List<HistoryEntry>.from(recentEntries)
          ..sort((a, b) => b.playedAt.compareTo(a.playedAt));

        for (final entry in sorted) {
          try {
            final newest = entry.track.toTrack();
            if (!newest.isYoutube) {
              final localMatch = localSongs.where((s) {
                if (s.id == newest.id) return true;
                if (s.filePath.isNotEmpty && s.filePath == newest.filePath)
                  return true;
                return s.id == newest.id.replaceFirst('youtube_', '');
              }).firstOrNull;
              if (localMatch != null) return localMatch;
            }
            return newest;
          } catch (_) {}
        }
      }

      // 2. Check cloud listening history
      if (cloudHistory.isNotEmpty) {
        final sortedCloud = List<ListeningEvent>.from(cloudHistory)
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

        for (final event in sortedCloud) {
          try {
            final localMatch = localSongs.where((s) {
              if (s.id == event.trackId) return true;
              return s.id == event.trackId.replaceFirst('youtube_', '');
            }).firstOrNull;
            if (localMatch != null) return localMatch;

            final m = event.durationSec ~/ 60;
            final s = event.durationSec % 60;
            final resolvedArt =
                (event.imageUrl != null && event.imageUrl!.isNotEmpty)
                    ? event.imageUrl!
                    : '';

            return Track(
              id: event.trackId.startsWith('youtube_')
                  ? event.trackId
                  : 'youtube_${event.trackId}',
              title: event.title,
              artist: event.artist,
              imageUrl: resolvedArt,
              duration: '$m:${s.toString().padLeft(2, '0')}',
            );
          } catch (_) {}
        }
      }
    } catch (_) {}

    // 3. Fallback to first available local track
    return localSongs.firstOrNull;
  }

  /// Resolves the unified Recently Played track list with correct cover artwork,
  /// newest-first ordering, and stable deduplication across online and local libraries.
  List<Track> _resolveRecentlyPlayedTracks({
    required List<HistoryEntry> recentEntries,
    required List<ListeningEvent> cloudHistory,
    required List<MediaSong> localSongs,
    int limit = 10,
  }) {
    final resolved = <Track>[];
    final seenTrackIds = <String>{};

    try {
      // 1. Process local Hive recently played entries (reactive, immediate, offline-ready)
      if (recentEntries.isNotEmpty) {
        final sorted = List<HistoryEntry>.from(recentEntries)
          ..sort((a, b) => b.playedAt.compareTo(a.playedAt));

        for (final entry in sorted) {
          if (resolved.length >= limit) break;
          try {
            final rawTrack = entry.track.toTrack();
            final normId = rawTrack.id.replaceFirst('youtube_', '');
            if (seenTrackIds.contains(rawTrack.id) ||
                seenTrackIds.contains(normId)) {
              continue;
            }
            seenTrackIds.add(rawTrack.id);
            seenTrackIds.add(normId);

            String resolvedImageUrl = rawTrack.imageUrl;

            if (!rawTrack.isYoutube) {
              final localMatch = localSongs.where((s) {
                if (s.id == rawTrack.id || s.id == normId) return true;
                if (s.filePath.isNotEmpty && s.filePath == rawTrack.filePath)
                  return true;
                return s.title.trim().toLowerCase() ==
                        rawTrack.title.trim().toLowerCase() &&
                    s.artist.trim().toLowerCase() ==
                        rawTrack.artist.trim().toLowerCase();
              }).firstOrNull;

              if (localMatch != null && localMatch.artworkPath.isNotEmpty) {
                resolvedImageUrl = localMatch.artworkPath;
              }
            }

            resolved.add(Track(
              id: rawTrack.id,
              title: rawTrack.title,
              artist: rawTrack.artist,
              imageUrl: resolvedImageUrl,
              duration: rawTrack.duration,
              filePath: rawTrack.filePath,
            ));
          } catch (_) {}
        }
      }

      // 2. Process cloud listening history if we haven't reached the limit
      if (resolved.length < limit && cloudHistory.isNotEmpty) {
        final sortedCloud = List<ListeningEvent>.from(cloudHistory)
          ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

        for (final event in sortedCloud) {
          if (resolved.length >= limit) break;
          try {
            final normId = event.trackId.replaceFirst('youtube_', '');
            if (seenTrackIds.contains(event.trackId) ||
                seenTrackIds.contains(normId)) {
              continue;
            }
            seenTrackIds.add(event.trackId);
            seenTrackIds.add(normId);

            final isYoutube = event.source == 'youtube' ||
                event.trackId.startsWith('youtube_');
            String resolvedImageUrl = event.imageUrl ?? '';

            if (!isYoutube) {
              final localMatch = localSongs.where((s) {
                if (s.id == event.trackId || s.id == normId) return true;
                return s.title.trim().toLowerCase() ==
                        event.title.trim().toLowerCase() &&
                    s.artist.trim().toLowerCase() ==
                        event.artist.trim().toLowerCase();
              }).firstOrNull;
              if (localMatch != null && localMatch.artworkPath.isNotEmpty) {
                resolvedImageUrl = localMatch.artworkPath;
              }
            }

            final m = event.durationSec ~/ 60;
            final s = event.durationSec % 60;
            final dur = '$m:${s.toString().padLeft(2, '0')}';

            resolved.add(Track(
              id: isYoutube && !event.trackId.startsWith('youtube_')
                  ? 'youtube_${event.trackId}'
                  : event.trackId,
              title: event.title,
              artist: event.artist,
              imageUrl: resolvedImageUrl,
              duration: dur,
            ));
          } catch (_) {}
        }
      }
    } catch (_) {}

    return resolved;
  }

  Widget _buildRecentlyPlayedList(
    BuildContext context,
    List<Track> recentlyPlayedTracks,
    MusicItem? currentTrack,
  ) {
    return Column(
      key: const ValueKey('recently_played_section'),
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle('Recently Played'),
        const SizedBox(height: 14),
        ListView.separated(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemCount: recentlyPlayedTracks.take(5).length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, index) {
            final track = recentlyPlayedTracks[index];
            return Consumer(
              builder: (context, ref, _) {
                final isTrackLoading = ref.watch(
                  playerControllerProvider.select((s) =>
                      s.loadingTrackId != null &&
                      isSameTrackId(s.loadingTrackId, track.id)),
                );
                return SongTile(
                  musicItem: track,
                  title: track.title,
                  artist: track.artist,
                  duration: track.duration,
                  imageUrl: track.imageUrl,
                  isPlaying: currentTrack?.id == track.id,
                  isLoading: isTrackLoading,
                  onTap: isTrackLoading
                      ? null
                      : () {
                          ref
                              .read(playerControllerProvider.notifier)
                              .selectTrack(track, recentlyPlayedTracks,
                                  playingFrom: 'Recently Played');
                        },
                );
              },
            );
          },
        ),
        const SizedBox(height: 36),
      ],
    );
  }

  List<MusicItem> _resolveContinueListeningQueue({
    required MusicItem targetTrack,
    required List<HistoryEntry> recentEntries,
    required List<MediaSong> localSongs,
    required List<MusicItem> activeQueue,
  }) {
    final normTargetId = targetTrack.id.replaceFirst('youtube_', '');

    // 1. If active player queue contains this track, preserve active queue!
    final activeIndex = activeQueue.indexWhere((t) =>
        t.id == targetTrack.id ||
        t.id.replaceFirst('youtube_', '') == normTargetId);
    if (activeIndex >= 0) {
      return activeQueue;
    }

    // 2. If target is in localSongs, use localSongs queue
    final localIndex = localSongs
        .indexWhere((s) => s.id == targetTrack.id || s.id == normTargetId);
    if (localIndex >= 0) {
      return localSongs;
    }

    // 3. If recent entries exist, use the recent history queue
    if (recentEntries.isNotEmpty) {
      final list = <MusicItem>[];
      for (final e in recentEntries) {
        try {
          list.add(e.track.toTrack());
        } catch (_) {}
      }
      if (list.isNotEmpty) return list;
    }

    // 4. Standalone track
    return [targetTrack];
  }

  Widget _buildLocalTracksList(List<MediaAlbum> albums, List<MediaSong> songs) {
    final activeTrackId =
        ref.watch(playerControllerProvider.select((s) => s.currentTrack?.id));
    return ListView.separated(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: songs.take(4).length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, index) {
        final song = songs[index];
        final isSongPlaying = activeTrackId == song.id;
        return SongTile(
          title: song.title,
          artist: song.artist,
          duration: song.duration,
          imageUrl: song.artworkPath,
          isPlaying: isSongPlaying,
          onTap: () {
            ref.read(playerControllerProvider.notifier).selectTrack(
                  song,
                  songs,
                  playingFrom: 'Device Tracks',
                );
          },
        );
      },
    );
  }

  Widget _buildAlbumsGrid(
      BuildContext context, List<MediaAlbum> albums, List<MediaSong> songs) {
    return SizedBox(
      height: 180,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        itemCount: albums.length,
        separatorBuilder: (_, __) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          final album = albums[index];
          return GestureDetector(
            onTap: () => context.push('/album/${album.id}', extra: album),
            child: SizedBox(
              width: 130,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: album.artworkPath.isNotEmpty
                        ? Image.file(
                            File(album.artworkPath.startsWith('file://')
                                ? Uri.parse(album.artworkPath).toFilePath()
                                : album.artworkPath),
                            width: 130,
                            height: 130,
                            fit: BoxFit.cover,
                            cacheWidth: 260,
                            cacheHeight: 260,
                            errorBuilder: (_, __, ___) => Container(
                              width: 130,
                              height: 130,
                              color: context.colors.surfaceInput,
                              child: Icon(
                                Icons.album_rounded,
                                color: context.colors.textPrimary,
                              ),
                            ),
                          )
                        : Container(
                            width: 130,
                            height: 130,
                            color: context.colors.surfaceInput,
                            child: Icon(
                              Icons.album_rounded,
                              color: context.colors.textPrimary,
                            ),
                          ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    album.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.geist(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: context.colors.textPrimary,
                    ),
                  ),
                  Text(
                    album.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.geist(
                      fontSize: 11,
                      color: context.colors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildCoverImage(String rawUrl) {
    if (rawUrl.trim().isEmpty) {
      return Center(
        child: Icon(
          Icons.queue_music_rounded,
          size: 44,
          color: context.colors.textPrimary,
        ),
      );
    }
    if (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) {
      return MieeArtworkImage(
        explicitUrl: rawUrl,
        fit: BoxFit.cover,
        borderRadius: BorderRadius.zero,
        errorWidget: Center(
          child: Icon(
            Icons.queue_music_rounded,
            size: 44,
            color: context.colors.textPrimary,
          ),
        ),
      );
    }
    if (rawUrl.startsWith('assets/')) {
      return Image.asset(
        rawUrl,
        fit: BoxFit.cover,
        cacheWidth: 300,
        cacheHeight: 300,
        errorBuilder: (_, __, ___) => Center(
          child: Icon(
            Icons.queue_music_rounded,
            size: 44,
            color: context.colors.textPrimary,
          ),
        ),
      );
    }
    try {
      final normalizedPath = rawUrl.startsWith('file://')
          ? (Uri.tryParse(rawUrl)?.toFilePath() ??
              rawUrl.replaceFirst('file://', ''))
          : rawUrl;
      return Image.file(
        File(normalizedPath),
        fit: BoxFit.cover,
        cacheWidth: 300,
        cacheHeight: 300,
        errorBuilder: (_, __, ___) => Center(
          child: Icon(
            Icons.queue_music_rounded,
            size: 44,
            color: context.colors.textPrimary,
          ),
        ),
      );
    } catch (_) {
      return Center(
        child: Icon(
          Icons.queue_music_rounded,
          size: 44,
          color: context.colors.textPrimary,
        ),
      );
    }
  }
}
