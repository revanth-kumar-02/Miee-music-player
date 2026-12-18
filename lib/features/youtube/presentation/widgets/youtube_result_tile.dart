import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_radius.dart';
import '../../../../app/theme/app_spacing.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/providers.dart';
import '../../../artwork/presentation/miee_artwork_image.dart';
import '../../domain/song_language_classifier.dart';
import '../../domain/youtube_model.dart';
import 'youtube_options_menu.dart';

/// Renders a single YouTube search result item with image thumbnails, duration,
/// channel title, view count, and options.
class YouTubeResultTile extends ConsumerWidget {
  final YouTubeVideo video;
  final VoidCallback? onTap;

  const YouTubeResultTile({
    super.key,
    required this.video,
    this.onTap,
  });

  void _showOptions(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: context.colors.surfaceElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24.0)),
      ),
      builder: (_) => YouTubeOptionsMenu(video: video),
    );
  }

  void _handleTap(WidgetRef ref) {
    final isLoading = ref.read(
      playerControllerProvider.select((s) =>
          s.loadingTrackId != null &&
          isSameTrackId(s.loadingTrackId, video.id)),
    );
    if (isLoading) return;

    if (onTap != null) {
      onTap!();
    } else {
      final track = video.toTrack();
      ref.read(playerControllerProvider.notifier).selectTrack(
            track,
            [track],
            playingFrom: 'YouTube Search',
          );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentTrackId = ref.watch(
      playerControllerProvider.select((s) => s.currentTrack?.id),
    );
    final isCurrentTrack =
        currentTrackId != null && isSameTrackId(currentTrackId, video.id);
    final isPlaying = isCurrentTrack &&
        ref.watch(
          playerControllerProvider
              .select((s) => s.status == PlaybackStatus.playing),
        );
    final isTrackLoading = ref.watch(
      playerControllerProvider.select((s) =>
          s.loadingTrackId != null &&
          isSameTrackId(s.loadingTrackId, video.id)),
    );
    final versionInfo = video.resolvedVersionInfo;
    final languageClassification =
        SongLanguageClassifier.classifyVideoDetailed(video);
    final String? displayLanguage = languageClassification.hasSupporting
        ? languageClassification.language
        : (versionInfo.hasSupportingLanguage
            ? versionInfo.expectedLanguage
            : null);
    final bool isLanguageKnown =
        languageClassification.isKnown || versionInfo.isLanguageKnown;
    final String? versionLabel =
        versionInfo.hasReliableVersionLabel ? versionInfo.versionLabel : null;

    final c = context.colors;

    return Semantics(
      label:
          'YouTube video: ${video.displayTitle} by ${video.channelTitle}, duration ${video.duration}',
      button: true,
      child: InkWell(
        onTap: isTrackLoading ? null : () => _handleTap(ref),
        borderRadius: BorderRadius.circular(10.0),
        child: Container(
          constraints: const BoxConstraints(minHeight: 72.0),
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10.0),
            color: isCurrentTrack
                ? c.accentPrimary.withValues(alpha: 0.12)
                : Colors.transparent,
          ),
          child: Row(
            children: [
              // 1. Thumbnail with Duration Overlay & Playing Indicator
              Stack(
                alignment: Alignment.center,
                children: [
                  MieeArtworkImage(
                    musicItem: video,
                    explicitUrl: video.imageUrl,
                    width: 80.0,
                    height: 56.0,
                    borderRadius: AppRadius.radiusMd,
                    fit: BoxFit.cover,
                    errorWidget: Container(
                      width: 80.0,
                      height: 56.0,
                      color: c.surfaceInput,
                      child: Icon(Icons.music_note, color: c.textPrimary),
                    ),
                  ),
                  if (isPlaying)
                    Container(
                      width: 80.0,
                      height: 56.0,
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: AppRadius.radiusMd,
                      ),
                      child: Center(
                        child: Icon(
                          Icons.equalizer_rounded,
                          color: c.accentTint,
                          size: 24.0,
                        ),
                      ),
                    ),
                  Positioned(
                    bottom: 3.0,
                    right: 4.0,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5.0, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.78),
                        borderRadius: BorderRadius.circular(4.0),
                      ),
                      child: Text(
                        video.duration,
                        style: AppTypography.labelSmall.copyWith(
                          color: Colors.white,
                          fontSize: 10.0,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              AppSpacing.widthMd,

              // 2. Metadata details (Title, Channel, Views)
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      video.displayTitle,
                      style: AppTypography.bodyMedium.copyWith(
                        color: isCurrentTrack ? c.accentTint : c.textPrimary,
                        fontWeight:
                            isCurrentTrack ? FontWeight.w700 : FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 3.0),
                    Row(
                      children: [
                        if (displayLanguage != null) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6.0,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: isLanguageKnown
                                  ? c.accentSubtleBg
                                  : c.surfaceInput,
                              borderRadius: BorderRadius.circular(4.0),
                              border: isLanguageKnown
                                  ? null
                                  : Border.all(
                                      color: c.borderSubtle,
                                      width: 0.8,
                                    ),
                            ),
                            child: Text(
                              displayLanguage,
                              style: AppTypography.labelSmall.copyWith(
                                color: isLanguageKnown
                                    ? c.accentTint
                                    : c.textSecondary,
                                fontSize: 10.0,
                                fontWeight: isLanguageKnown
                                    ? FontWeight.w700
                                    : FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6.0),
                        ],
                        if (versionLabel != null) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6.0,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: c.surfaceInput,
                              borderRadius: BorderRadius.circular(4.0),
                              border: Border.all(
                                color: c.borderSubtle,
                                width: 0.8,
                              ),
                            ),
                            child: Text(
                              versionLabel,
                              style: AppTypography.labelSmall.copyWith(
                                color: c.textSecondary,
                                fontSize: 10.0,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6.0),
                        ],
                        Expanded(
                          child: Text(
                            '${video.channelTitle}${video.viewCount.isNotEmpty ? ' · ${video.viewCount}' : ''}',
                            style: AppTypography.labelSmall.copyWith(
                              color: c.textSecondary,
                              fontSize: 11.5,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // 3. Clear Play Action Button
              IconButton(
                icon: isTrackLoading
                    ? SizedBox(
                        width: 22.0,
                        height: 22.0,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.2,
                          valueColor:
                              AlwaysStoppedAnimation<Color>(c.accentTint),
                        ),
                      )
                    : Icon(
                        isPlaying
                            ? Icons.pause_circle_filled_rounded
                            : Icons.play_circle_fill_rounded,
                        color: isCurrentTrack
                            ? c.accentTint
                            : c.textSecondary.withValues(alpha: 0.6),
                        size: 28.0,
                      ),
                onPressed: isTrackLoading
                    ? null
                    : () {
                        if (isCurrentTrack) {
                          if (isPlaying) {
                            ref.read(playerControllerProvider.notifier).pause();
                          } else {
                            ref.read(playerControllerProvider.notifier).play();
                          }
                        } else {
                          _handleTap(ref);
                        }
                      },
                splashRadius: 20.0,
                tooltip:
                    isTrackLoading ? 'Loading' : (isPlaying ? 'Pause' : 'Play'),
              ),

              // 4. Options Menu trigger
              IconButton(
                icon: const Icon(Icons.more_vert, size: 20.0),
                color: c.textSecondary,
                onPressed: () => _showOptions(context),
                splashRadius: 20.0,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
