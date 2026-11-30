import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/providers.dart';
import '../../../../shared/models/music_item.dart';
import '../../../../shared/widgets/desktop_waveform_scrubber.dart';
import '../../../artwork/presentation/miee_artwork_image.dart';

/// Integrated solid opaque bottom playback bar for Miee Desktop.
/// Reserves its own height (`76px`) in [DesktopShell] so scrollable content
/// never overlaps behind the mini-player.
class DesktopFloatingPlayer extends ConsumerWidget {
  final VoidCallback? onOpenNowSpinning;
  final VoidCallback? onToggleQueue;

  const DesktopFloatingPlayer({
    super.key,
    this.onOpenNowSpinning,
    this.onToggleQueue,
  });

  static const double barHeight = 76.0;

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playbackState = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final currentTrack = playbackState.currentTrack;
    final isLoading = playbackState.status == PlaybackStatus.loading ||
        playbackState.status == PlaybackStatus.buffering;
    final isPlaying = playbackState.status == PlaybackStatus.playing;
    final position = isLoading ? Duration.zero : playbackState.position;
    final duration = isLoading ? Duration.zero : playbackState.duration;
    final hasKnownDuration =
        currentTrack != null && !isLoading && duration.inMilliseconds > 0;

    final totalMs =
        hasKnownDuration ? duration.inMilliseconds.toDouble() : 0.0;
    final progress = hasKnownDuration
        ? (position.inMilliseconds / totalMs).clamp(0.0, 1.0)
        : 0.0;

    return Container(
      width: double.infinity,
      height: barHeight,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        color: MidnightVelvetTokens.desktopDockBar,
        border: Border(
          top: BorderSide(
            color: MidnightVelvetTokens.desktopBorder,
            width: 1.0,
          ),
        ),
      ),
      child: Row(
        children: [
          // ── 1. Left: Artwork + Track Title & Artist ────────────────
          Expanded(
            flex: 3,
            child: Row(
              children: [
                InkWell(
                  onTap: onOpenNowSpinning,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: MidnightVelvetTokens.desktopSurface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: MidnightVelvetTokens.desktopBorder,
                        width: 1.0,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: currentTrack != null
                          ? MieeArtworkImage(
                              musicItem: currentTrack,
                              fit: BoxFit.cover,
                              placeholder: _buildDefaultDiscArt(),
                              errorWidget: _buildDefaultDiscArt(),
                            )
                          : _buildDefaultDiscArt(),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: InkWell(
                    onTap: onOpenNowSpinning,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            currentTrack?.displayTitle ?? 'No Track Loaded',
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: MidnightVelvetTokens.desktopTextPrimary,
                              letterSpacing: -0.1,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            currentTrack?.artist ?? 'Select a track to play',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w400,
                              color: MidnightVelvetTokens.desktopTextSecondary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(width: 24),

          // ── 2. Center: Inline Timecodes + Centered Pill Waveform ─────
          Expanded(
            flex: 5,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 500),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 38,
                    child: Text(
                      currentTrack == null && !isLoading
                          ? '--:--'
                          : _formatDuration(position),
                      style: MidnightVelvetTokens.fontMonoTimecode.copyWith(
                        fontSize: 11,
                        color: MidnightVelvetTokens.desktopTextSecondary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        void seekAt(double dx) {
                          if (!hasKnownDuration || constraints.maxWidth <= 0) {
                            return;
                          }
                          final ratio =
                              (dx / constraints.maxWidth).clamp(0.0, 1.0);
                          final targetMs = (ratio * totalMs).round();
                          controller.seek(Duration(milliseconds: targetMs));
                        }

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: (d) => seekAt(d.localPosition.dx),
                          onHorizontalDragUpdate: (d) =>
                              seekAt(d.localPosition.dx),
                          child: SizedBox(
                            height: 34,
                            child: KeyedSubtree(
                              key: ValueKey(currentTrack?.id ?? 'idle'),
                              child: _buildWaveform(
                                progress: progress,
                                hasKnownDuration: hasKnownDuration,
                                track: currentTrack,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  SizedBox(
                    width: 38,
                    child: Text(
                      hasKnownDuration ? _formatDuration(duration) : '--:--',
                      textAlign: TextAlign.right,
                      style: MidnightVelvetTokens.fontMonoTimecode.copyWith(
                        fontSize: 11,
                        color: MidnightVelvetTokens.desktopTextSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          const SizedBox(width: 24),

          // ── 3. Right: Shuffle, Transport & Queue ───────────────────
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.shuffle_rounded),
                iconSize: 18,
                tooltip: 'Shuffle',
                color: playbackState.isShuffleEnabled
                    ? MidnightVelvetTokens.desktopChampagne
                    : MidnightVelvetTokens.desktopTextMuted,
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(32, 32),
                ),
                onPressed: () => controller.toggleShuffle(),
              ),
              const SizedBox(width: 4),
              IconButton(
                icon: const Icon(Icons.skip_previous_rounded),
                iconSize: 22,
                tooltip: 'Previous',
                color: MidnightVelvetTokens.desktopTextPrimary,
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(32, 32),
                ),
                onPressed: () => controller.previous(),
              ),
              const SizedBox(width: 6),
              InkWell(
                onTap: () => controller.togglePlayPause(),
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  width: 40,
                  height: 40,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: MidnightVelvetTokens.desktopChampagne,
                  ),
                  child: Center(
                    child: isLoading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.0,
                              color: MidnightVelvetTokens.desktopOnAccent,
                            ),
                          )
                        : Icon(
                            isPlaying
                                ? Icons.pause_rounded
                                : Icons.play_arrow_rounded,
                            size: 22,
                            color: MidnightVelvetTokens.desktopOnAccent,
                          ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                icon: const Icon(Icons.skip_next_rounded),
                iconSize: 22,
                tooltip: 'Next',
                color: MidnightVelvetTokens.desktopTextPrimary,
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(32, 32),
                ),
                onPressed: () => controller.next(),
              ),
              if (onToggleQueue != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  icon: const Icon(Icons.queue_music_rounded),
                  iconSize: 19,
                  tooltip: 'Session Queue',
                  color: MidnightVelvetTokens.desktopTextSecondary,
                  style: IconButton.styleFrom(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(32, 32),
                  ),
                  onPressed: onToggleQueue,
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDefaultDiscArt() {
    return Container(
      color: MidnightVelvetTokens.desktopSurfaceElevated,
      child: const Center(
        child: Icon(
          Icons.music_note_rounded,
          size: 20,
          color: MidnightVelvetTokens.desktopChampagneMuted,
        ),
      ),
    );
  }

  Widget _buildWaveform({
    required double progress,
    required bool hasKnownDuration,
    required MusicItem? track,
  }) {
    const barCount = 56;
    const defaultHeights = [
      0.12, 0.18, 0.24, 0.34, 0.48, 0.62, 0.78, 0.88, 0.82, 0.72,
      0.66, 0.70, 0.74, 0.80, 0.72, 0.58, 0.52, 0.60, 0.68, 0.84,
      0.94, 0.98, 0.90, 0.84, 0.76, 0.74, 0.64, 0.48, 0.44, 0.48,
      0.42, 0.48, 0.58, 0.48, 0.38, 0.28, 0.20, 0.16, 0.22, 0.36,
      0.50, 0.40, 0.26, 0.22, 0.16, 0.24, 0.32, 0.44, 0.36, 0.28,
      0.22, 0.18, 0.24, 0.30, 0.20, 0.14,
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        if (totalWidth <= 8) return const SizedBox.shrink();
        final effectiveBarCount = math.min(
          barCount,
          math.max(18, (totalWidth / 5.5).floor()),
        );
        final barWidth = (totalWidth / effectiveBarCount * 0.56).clamp(2.0, 3.0);
        final rawHeights = track != null
            ? DiscreteWaveformScrubber.ratiosForTrack(
                track.id,
                title: track.title,
                artist: track.artist,
                count: effectiveBarCount,
              )
            : defaultHeights;
        final effectiveProgress = hasKnownDuration ? progress.clamp(0.0, 1.0) : 0.0;

        // Smooth 3-tap average + gentle floor so bars never spike erratically.
        final smoothHeights = List<double>.generate(effectiveBarCount, (i) {
          final prev = rawHeights[(i - 1).clamp(0, rawHeights.length - 1)];
          final curr = rawHeights[i % rawHeights.length];
          final next = rawHeights[(i + 1).clamp(0, rawHeights.length - 1)];
          final avg = (prev + curr * 2 + next) / 4.0;
          return (0.26 + avg * 0.62).clamp(0.26, 0.92);
        });

        return Stack(
          alignment: Alignment.bottomLeft,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: List.generate(effectiveBarCount, (i) {
                final barProgress = i / effectiveBarCount;
                final isPlayed =
                    effectiveProgress > 0.0 && barProgress <= effectiveProgress;
                final barHeight = 4.0 + (smoothHeights[i] * 24.0);

                return Container(
                  width: barWidth,
                  height: barHeight,
                  decoration: BoxDecoration(
                    color: isPlayed
                        ? MidnightVelvetTokens.desktopChampagne
                        : const Color(0xFFD1D5DB),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(2.0),
                    ),
                  ),
                );
              }),
            ),
            if (hasKnownDuration)
              Positioned(
                left: (effectiveProgress * (totalWidth - 2.0)).clamp(
                  0.0,
                  math.max(0.0, totalWidth - 2.0),
                ),
                child: Container(
                  width: 2.0,
                  height: 30.0,
                  decoration: BoxDecoration(
                    color: MidnightVelvetTokens.desktopTextPrimary,
                    borderRadius: BorderRadius.circular(1.0),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
