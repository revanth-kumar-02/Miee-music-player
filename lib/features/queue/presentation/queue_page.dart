import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../app/theme/app_colors.dart';
import '../../../app/theme/app_radius.dart';
import '../../../app/theme/app_spacing.dart';
import '../../../app/theme/app_typography.dart';
import '../../../core/audio/playback_experience_config.dart';
import '../../../core/audio/playback_experience_providers.dart';
import '../../../core/audio/playback_state.dart';
import '../../../core/audio/player_controller.dart';
import '../../../core/audio/providers.dart';
import '../../../shared/models/music_item.dart';
import '../../../shared/widgets/widgets.dart';
import '../../artwork/presentation/miee_artwork_image.dart';
import '../../library/providers/cloud_library_providers.dart';
import '../../library/providers/library_providers.dart';
import '../../playlists/presentation/widgets/add_to_playlist_sheet.dart';
import '../../profile/providers/profile_providers.dart';
import '../../recommendations/data/recommendation_service.dart';
import '../../recommendations/domain/radio_models.dart';
import '../../recommendations/presentation/widgets/radio_session_banner.dart';
import '../../recommendations/providers/radio_providers.dart';
import '../../search/domain/search_deduplicator.dart';

/// Miee Playing Queue screen.
/// Observes current playing track and upcoming queue list from [playerControllerProvider].
class QueuePage extends ConsumerWidget {
  const QueuePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final screenSize = MediaQuery.of(context).size;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    final currentTrack =
        ref.watch(playerControllerProvider.select((s) => s.currentTrack));
    final isPlaying = ref.watch(playerControllerProvider
        .select((s) => s.status == PlaybackStatus.playing));
    ref.watch(playerControllerProvider.select((s) => s.queueVersion));
    final queueGenStatus = ref
        .watch(playerControllerProvider.select((s) => s.queueGenerationStatus));
    final queueGenError = ref
        .watch(playerControllerProvider.select((s) => s.queueGenerationError));
    final playbackExp = ref.watch(playbackExperienceProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final queueManager = ref.watch(queueManagerProvider);

    final queueList = queueManager.queue;
    final activeIndex = queueManager.currentIndex;

    // Remaining tracks in queue following the active index
    final upcomingList = activeIndex >= 0 && activeIndex < queueList.length
        ? queueList.sublist(activeIndex + 1)
        : queueList;

    // Real Now Playing background cover URL (null if empty so resolver isn't overridden)
    final coverUrl = (currentTrack != null && currentTrack.imageUrl.isNotEmpty)
        ? currentTrack.imageUrl
        : null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/home');
        }
      },
      child: Scaffold(
        body: Stack(
          children: [
            // 1. Simulated Dimmed Now Playing Backing Layer
            Positioned.fill(
              child: Container(
                color: context.colors.surfaceInput,
                child: Opacity(
                  opacity: 0.4,
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(12.0),
                          child: MieeArtworkImage(
                            musicItem: currentTrack,
                            explicitUrl: coverUrl,
                            width: 256.0,
                            height: 256.0,
                            fit: BoxFit.cover,
                            errorWidget: Container(
                              width: 256.0,
                              height: 256.0,
                              color: context.colors.surfaceInput,
                              child: Icon(
                                Icons.music_note,
                                color: context.colors.textSecondary,
                                size: 64.0,
                              ),
                            ),
                          ),
                        ),
                        AppSpacing.heightLg,
                        Text(
                          currentTrack?.displayTitle ?? 'No Track',
                          style: AppTypography.headlineMedium.copyWith(
                            color: context.colors.textPrimary,
                          ),
                        ),
                        AppSpacing.heightXs,
                        Text(
                          currentTrack?.artist ?? 'Unknown Artist',
                          style: AppTypography.bodyMedium.copyWith(
                            color: context.colors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Dark Dim Overlay with Close Gesture
            Positioned.fill(
              child: GestureDetector(
                onTap: () {
                  if (context.canPop()) {
                    context.pop();
                  } else {
                    context.go('/home');
                  }
                },
                child: Container(
                  color: Colors.black.withOpacity(0.55),
                ),
              ),
            ),

            // 2. Bottom Sheet Modal Container (75% height)
            Align(
              alignment: Alignment.bottomCenter,
              child: Container(
                height: screenSize.height * 0.75,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: context.colors.surfaceCard, // `#ffffff`
                  borderRadius: AppRadius.radiusSheetTop, // 32px top corners
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x14000000), // rgba(0, 0, 0, 0.08)
                      offset: Offset(0, -8),
                      blurRadius: 30,
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: AppRadius.radiusSheetTop,
                  child: Column(
                    children: [
                      const RadioSessionBanner(),
                      // Main Virtualized Scrollable Queue List
                      Expanded(
                        child: ReorderableListView.builder(
                          physics: const BouncingScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(
                            AppSpacing.marginMobile,
                            0,
                            AppSpacing.marginMobile,
                            AppSpacing.md,
                          ),
                          buildDefaultDragHandles: false,
                          header: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // 2.1 Drag Indicator Handle
                              Center(
                                child: Padding(
                                  padding: const EdgeInsets.only(
                                    top: AppSpacing.md,
                                    bottom: AppSpacing.sm,
                                  ),
                                  child: Container(
                                    width: 48.0,
                                    height: 6.0,
                                    decoration: BoxDecoration(
                                      color: context.colors.surfaceInput,
                                      borderRadius: BorderRadius.circular(99.0),
                                    ),
                                  ),
                                ),
                              ),

                              // 2.2 Sheet Title Header
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: AppSpacing.sm,
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Playing Queue',
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTypography.headlineLargeMobile
                                            .copyWith(
                                          color: context.colors.textPrimary,
                                        ),
                                      ),
                                    ),
                                    Tooltip(
                                      message: playbackExp.smartShuffleEnabled
                                          ? 'Smart Shuffle ON — blending recommendations into queue'
                                          : 'Turn on Smart Shuffle to blend similar songs',
                                      child: ActionChip(
                                        avatar: Icon(
                                          Icons.auto_awesome_rounded,
                                          size: 16,
                                          color: playbackExp.smartShuffleEnabled
                                              ? Colors.white
                                              : context.colors.accentCobalt,
                                        ),
                                        label: Text(
                                          'Smart',
                                          style:
                                              AppTypography.labelSmall.copyWith(
                                            color: playbackExp
                                                    .smartShuffleEnabled
                                                ? Colors.white
                                                : context.colors.textPrimary,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        backgroundColor:
                                            playbackExp.smartShuffleEnabled
                                                ? context.colors.accentCobalt
                                                : context.colors.surfaceInput,
                                        side: BorderSide(
                                          color: playbackExp.smartShuffleEnabled
                                              ? context.colors.accentCobalt
                                              : context.colors.borderSubtle,
                                        ),
                                        onPressed: () async {
                                          final expNotifier = ref.read(
                                              playbackExperienceProvider
                                                  .notifier);
                                          if (playbackExp.smartShuffleEnabled) {
                                            await expNotifier
                                                .setSmartShuffleEnabled(false);
                                            return;
                                          }
                                          final active = currentTrack;
                                          if (active == null) {
                                            await expNotifier
                                                .setSmartShuffleEnabled(true);
                                            return;
                                          }
                                          final qList = queueManager.queue;
                                          final curIdx =
                                              queueManager.currentIndex;
                                          final favorites =
                                              ref.read(favoritesProvider);
                                          final savedAlbums = ref
                                              .read(savedAlbumsProvider)
                                              .items;
                                          final followedArtists = ref
                                              .read(followedArtistsProvider)
                                              .items;
                                          final profile = ref
                                              .read(currentUserProfileProvider);
                                          final signals = RadioContextSignals(
                                            likedTrackKeys: {
                                              for (final f in favorites) ...[
                                                RecommendationService
                                                    .normalizeKey(
                                                        f.title, f.artist),
                                                ...RecommendationService
                                                    .extractAllTrackIds(f),
                                              ],
                                            },
                                            savedAlbumKeys: savedAlbums
                                                .map((a) => a.albumKey)
                                                .toSet(),
                                            followedArtistKeys: followedArtists
                                                .map((a) => a.artistKey)
                                                .toSet(),
                                            preferredLanguages:
                                                profile?.preferredLanguages ??
                                                    const [],
                                            alreadyQueuedOrPlayedKeys: {
                                              for (final q in qList)
                                                SearchDeduplicator
                                                    .computeLanguageAgnosticRecordingKey(
                                                        q),
                                            },
                                          );
                                          final res = await ref
                                              .read(radioServiceProvider)
                                              .generateSongRadio(
                                                seedTrack: active,
                                                signals: signals,
                                                limit: 8,
                                              );
                                          final plan =
                                              SmartShufflePlanner.build(
                                            originalQueue: qList,
                                            currentIndex: curIdx,
                                            recommendationPool: res.tracks,
                                            preferredLanguages:
                                                profile?.preferredLanguages ??
                                                    const [],
                                          );
                                          if (plan.insertedCount > 0) {
                                            final recommended = plan.queue
                                                .where((t) => plan
                                                    .recommendedKeys
                                                    .contains(SearchDeduplicator
                                                        .computeLanguageAgnosticRecordingKey(
                                                            t)))
                                                .toList();
                                            for (final rec in recommended) {
                                              await controller
                                                  .addTrackToQueue(rec);
                                            }
                                          }
                                          await expNotifier
                                              .setSmartShuffleEnabled(
                                            true,
                                            recommendedKeys:
                                                plan.recommendedKeys,
                                          );
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    IconButton(
                                      icon: Icon(Icons.close),
                                      color: context.colors.textPrimary,
                                      onPressed: () {
                                        if (context.canPop()) {
                                          context.pop();
                                        } else {
                                          context.go('/home');
                                        }
                                      },
                                      splashRadius: 20.0,
                                    ),
                                  ],
                                ),
                              ),
                              AppSpacing.heightMd,

                              // 2.3 "Now Playing" Spotlight Row
                              if (currentTrack != null) ...[
                                const SectionHeader(
                                  title: 'Now Playing',
                                  isUppercase: true,
                                ),
                                AppSpacing.heightMd,
                                _buildNowPlayingHeader(
                                  context,
                                  currentTrack,
                                  isPlaying,
                                  controller,
                                ),
                                AppSpacing.heightLg,
                              ],

                              // 2.4 "Next Up" Section Header
                              if (upcomingList.isNotEmpty) ...[
                                const SectionHeader(
                                  title: 'Next Up',
                                  isUppercase: true,
                                ),
                                AppSpacing.heightMd,
                              ] else if (currentTrack != null &&
                                  queueGenStatus ==
                                      QueueGenerationStatus.loading) ...[
                                const SectionHeader(
                                  title: 'Next Up',
                                  isUppercase: true,
                                ),
                                AppSpacing.heightMd,
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                      vertical: AppSpacing.md),
                                  child: Row(
                                    children: [
                                      const SizedBox(
                                        width: 16.0,
                                        height: 16.0,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.0,
                                        ),
                                      ),
                                      AppSpacing.widthSm,
                                      Text(
                                        'Finding related tracks...',
                                        style:
                                            AppTypography.bodyMedium.copyWith(
                                          color: context.colors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ] else if (currentTrack != null &&
                                  queueGenStatus ==
                                      QueueGenerationStatus.error) ...[
                                const SectionHeader(
                                  title: 'Next Up',
                                  isUppercase: true,
                                ),
                                AppSpacing.heightMd,
                                Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        queueGenError ??
                                            'Unable to load recommendations',
                                        style:
                                            AppTypography.bodyMedium.copyWith(
                                          color: context.colors.textSecondary,
                                        ),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: () =>
                                          controller.expandQueueIfNeeded(),
                                      child: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              ] else if (currentTrack != null &&
                                  queueGenStatus ==
                                      QueueGenerationStatus.empty) ...[
                                const SectionHeader(
                                  title: 'Next Up',
                                  isUppercase: true,
                                ),
                                AppSpacing.heightSm,
                                Text(
                                  'No additional related tracks found',
                                  style: AppTypography.bodyMedium.copyWith(
                                    color: context.colors.textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                          itemCount: upcomingList.length,
                          onReorder: (oldIndex, newIndex) {
                            final fullOldIndex = activeIndex + 1 + oldIndex;
                            final fullNewIndex = activeIndex + 1 + newIndex;
                            controller.reorderQueue(fullOldIndex, fullNewIndex);
                          },
                          itemBuilder: (context, index) {
                            final track = upcomingList[index];

                            return Padding(
                              key: ValueKey('queue_item_${track.id}_$index'),
                              padding:
                                  const EdgeInsets.only(bottom: AppSpacing.sm),
                              child: Row(
                                children: [
                                  // Drag Indicator handle icon on the left
                                  ReorderableDragStartListener(
                                    index: index,
                                    child: Padding(
                                      padding:
                                          EdgeInsets.symmetric(horizontal: 4.0),
                                      child: Icon(
                                        Icons.drag_indicator,
                                        color: context.colors.textSecondary,
                                        size: 20.0,
                                      ),
                                    ),
                                  ),
                                  AppSpacing.widthSm,
                                  Expanded(
                                    child: SongTile(
                                      musicItem: track,
                                      imageUrl: track.imageUrl.isNotEmpty
                                          ? track.imageUrl
                                          : null,
                                      title: track.title,
                                      artist: track.artist,
                                      duration: track.duration,
                                      isPlaying: false,
                                      onTap: () => controller.skipToQueueItem(
                                          activeIndex + 1 + index),
                                      trailingIcon: Icons.remove_circle_outline,
                                      onMoreTap: () {
                                        final fullIndex =
                                            activeIndex + 1 + index;
                                        controller.removeTrackAt(fullIndex);
                                        ScaffoldMessenger.of(context)
                                            .showSnackBar(
                                          SnackBar(
                                            content: Text(
                                                'Removed "${track.displayTitle}" from queue'),
                                            behavior: SnackBarBehavior.floating,
                                            duration:
                                                const Duration(seconds: 2),
                                          ),
                                        );
                                      },
                                      sourceBadge: _SourceBadge(
                                          isYoutube: track.isYoutube),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),

                      // 3. Dedicated Clear Queue Footer (no overlap with list items)
                      Container(
                        width: double.infinity,
                        decoration: BoxDecoration(
                          color: context.colors.surfaceCard,
                          border: Border(
                            top: BorderSide(
                              color: context.colors.borderSubtle,
                              width: 1.0,
                            ),
                          ),
                        ),
                        padding: EdgeInsets.only(
                          top: AppSpacing.xs,
                          bottom: bottomInset + AppSpacing.sm,
                        ),
                        alignment: Alignment.center,
                        child: TextButton(
                          onPressed: () => controller.clearQueue(),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.xl,
                              vertical: AppSpacing.md,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(99.0),
                            ),
                            foregroundColor: context.colors.textSecondary,
                          ),
                          child: Text(
                            'CLEAR QUEUE',
                            style: AppTypography.labelMedium.copyWith(
                              color: context.colors.textSecondary,
                              fontWeight: FontWeight.bold,
                              letterSpacing: 1.5,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNowPlayingHeader(
    BuildContext context,
    MusicItem currentTrack,
    bool isPlaying,
    PlayerController controller,
  ) {
    return Consumer(
      builder: (context, ref, _) {
        final isLoading = ref.watch(playerControllerProvider.select((s) =>
            s.status == PlaybackStatus.loading ||
            s.status == PlaybackStatus.buffering));

        return Container(
          padding: EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: AppSpacing.sm,
          ),
          decoration: BoxDecoration(
            color: context.colors.backgroundSecondary,
            borderRadius: AppRadius.radiusXl,
          ),
          child: SongTile(
            musicItem: currentTrack,
            imageUrl:
                currentTrack.imageUrl.isNotEmpty ? currentTrack.imageUrl : null,
            title: currentTrack.displayTitle,
            artist: currentTrack.artist,
            duration: currentTrack.duration,
            isPlaying: isPlaying,
            isActive: true,
            isLoading: isLoading,
            onTap: () {
              if (context.canPop()) {
                context.pop();
              } else {
                context.push('/player');
              }
            },
            trailingWidget: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Play / Pause Action Button
                IconButton(
                  icon: isLoading
                      ? SizedBox(
                          width: 20.0,
                          height: 20.0,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            valueColor: AlwaysStoppedAnimation<Color>(
                                context.colors.accentCobalt),
                          ),
                        )
                      : Icon(
                          isPlaying
                              ? Icons.pause_circle_filled_rounded
                              : Icons.play_circle_fill_rounded,
                          color: context.colors.accentCobalt,
                          size: 28.0,
                        ),
                  onPressed:
                      isLoading ? null : () => controller.togglePlayPause(),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 32, minHeight: 32),
                  splashRadius: 20.0,
                  tooltip:
                      isLoading ? 'Loading' : (isPlaying ? 'Pause' : 'Play'),
                ),
                SizedBox(width: 4.0),
                // Next Track Action Button
                IconButton(
                  icon: Icon(
                    Icons.skip_next_rounded,
                    color: context.colors.textSecondary,
                    size: 24.0,
                  ),
                  onPressed: () => controller.next(),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 32, minHeight: 32),
                  splashRadius: 20.0,
                  tooltip: 'Next Track',
                ),
                IconButton(
                  icon: Icon(
                    Icons.radio_rounded,
                    color: context.colors.textSecondary,
                    size: 20.0,
                  ),
                  onPressed: () => ref
                      .read(radioSessionProvider.notifier)
                      .startSongRadio(currentTrack),
                  splashRadius: 20.0,
                  tooltip: 'Start Song Radio',
                ),
                // More Options (Add to playlist sheet)
                IconButton(
                  icon: Icon(
                    Icons.more_horiz,
                    color: context.colors.textSecondary,
                    size: 20.0,
                  ),
                  onPressed: () =>
                      showAddToPlaylistSheet(context, currentTrack),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 28, minHeight: 28),
                  splashRadius: 20.0,
                  tooltip: 'More Options',
                ),
              ],
            ),
            sourceBadge: _SourceBadge(isYoutube: currentTrack.isYoutube),
          ),
        );
      },
    );
  }
}

class _SourceBadge extends StatelessWidget {
  final bool isYoutube;

  const _SourceBadge({required this.isYoutube});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = isYoutube ? 'YouTube' : 'Local';
    final icon = isYoutube ? Icons.language : Icons.phone_android;

    final bgColor = isYoutube
        ? (isDark ? const Color(0xFF5D1D1D) : const Color(0xFFFFEBEE))
        : (isDark ? const Color(0xFF2E3B2E) : const Color(0xFFE8F5E9));

    final textColor = isYoutube
        ? (isDark ? const Color(0xFFFF8A80) : const Color(0xFFC62828))
        : (isDark ? const Color(0xFF81C784) : const Color(0xFF2E7D32));

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 2.0),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(4.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: 10.0,
            color: textColor,
          ),
          const SizedBox(width: 4.0),
          Text(
            label,
            style: AppTypography.labelSmall.copyWith(
              fontSize: 8.0,
              fontWeight: FontWeight.bold,
              color: textColor,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}
