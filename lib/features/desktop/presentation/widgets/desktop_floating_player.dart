import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/providers.dart';
import '../../../artwork/presentation/miee_artwork_image.dart';

/// The floating, pill-shaped music player positioned near the bottom centre
/// of the application, strictly reproducing the First Reference Image.
///
/// Features:
/// - Smoked-glass acrylic pill with soft border and shadow (Width: ~670px, Height: 64px)
/// - Circular album artwork on the left + track title & artist
/// - Subtle shuffle control
/// - Central warm amber/rose gradient waveform + progress scrubber with amber playhead dot + dual timecodes
/// - Tactile Previous, circular Play/Pause, and Next controls
class DesktopFloatingPlayer extends ConsumerWidget {
  final VoidCallback? onOpenNowSpinning;
  final VoidCallback? onToggleQueue;

  const DesktopFloatingPlayer({
    super.key,
    this.onOpenNowSpinning,
    this.onToggleQueue,
  });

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
    final isPlaying = playbackState.status == PlaybackStatus.playing;
    final position = playbackState.position;
    final duration = playbackState.duration;

    final totalMs = duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0;
    final progress = (position.inMilliseconds / totalMs).clamp(0.0, 1.0);

    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 785),
      child: Container(
        height: 82,
        decoration: BoxDecoration(
        color: const Color(0xD916141B), // Softer smoked dark velvet glass
        borderRadius: BorderRadius.circular(18), // Sized up rounded rectangle container
        border: Border.all(
          color: const Color(0x1AFFEBF0),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.55),
            blurRadius: 28,
            offset: const Offset(0, 10),
            spreadRadius: 1,
          ),
          BoxShadow(
            color: MidnightVelvetTokens.primaryEmber.withValues(alpha: 0.08),
            blurRadius: 24,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: MidnightVelvetTokens.glassBlurSigma,
            sigmaY: MidnightVelvetTokens.glassBlurSigma,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
            child: Row(
              children: [
                // ── 1. Square Album Art & Track Meta (Left) ─────────────
                GestureDetector(
                  onTap: onOpenNowSpinning,
                  child: Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: const Color(0x26FFEBF0),
                        width: 1.0,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: MidnightVelvetTokens.primaryEmber.withValues(alpha: 0.25),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(11),
                      child: (currentTrack != null && currentTrack.effectiveArtworkUrl.isNotEmpty)
                          ? MieeArtworkImage(
                              explicitUrl: currentTrack.effectiveArtworkUrl,
                              fit: BoxFit.cover,
                              placeholder: _buildDefaultDiscArt(),
                              errorWidget: _buildDefaultDiscArt(),
                            )
                          : _buildDefaultDiscArt(),
                    ),
                  ),
                ),

                const SizedBox(width: 12),

                // Track Title & Artist + Shuffle underneath
                Flexible(
                  flex: 2,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 76, maxWidth: 135),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          currentTrack?.displayTitle ?? 'Mieeemile',
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFFECE7E2),
                            letterSpacing: -0.1,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 1),
                        Text(
                          currentTrack?.artist ?? 'Rose·Smber',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w400,
                            color: const Color(0xFF9E9793),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 2),
                        GestureDetector(
                          onTap: () => controller.toggleShuffle(),
                          child: Icon(
                            Icons.shuffle_rounded,
                            size: 13,
                            color: playbackState.isShuffleEnabled
                                ? MidnightVelvetTokens.primaryEmber
                                : const Color(0xFF6B656F),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(width: 6),

                // ── 2. Central Waveform & Dual Timecodes (Center) ───────
                Expanded(
                  flex: 4,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 350),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Soft Light-Shade Glowing Waveform
                          LayoutBuilder(
                            builder: (context, constraints) {
                              return GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTapDown: (details) {
                                  final ratio = (details.localPosition.dx / constraints.maxWidth).clamp(0.0, 1.0);
                                  final targetMs = (ratio * totalMs).round();
                                  controller.seek(Duration(milliseconds: targetMs));
                                },
                                child: Container(
                                  height: 36,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(4),
                                    gradient: RadialGradient(
                                      center: const Alignment(0.0, 0.4),
                                      radius: 1.2,
                                      colors: [
                                        const Color(0xFFE5A66E).withValues(alpha: 0.08),
                                        const Color(0xFFD47F78).withValues(alpha: 0.05),
                                        Colors.transparent,
                                      ],
                                      stops: const [0.0, 0.55, 1.0],
                                    ),
                                  ),
                                  child: _buildGradientWaveform(progress, isPlaying),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 5),

                          // Dual Timecodes (Playback line removed)
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                _formatDuration(position),
                                style: MidnightVelvetTokens.fontMonoTimecode.copyWith(
                                  fontSize: 10,
                                  color: const Color(0xFF78716C),
                                ),
                              ),
                              Text(
                                duration.inSeconds > 0 ? _formatDuration(duration) : '4:38',
                                style: MidnightVelvetTokens.fontMonoTimecode.copyWith(
                                  fontSize: 10,
                                  color: const Color(0xFF78716C),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 12),

                    // ── 3. Transport Controls (Right) ───────────────────────
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Skip Previous
                        IconButton(
                          icon: const Icon(Icons.skip_previous_rounded),
                          iconSize: 22,
                          color: const Color(0xFFECE7E2),
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(30, 30),
                          ),
                          onPressed: () => controller.previous(),
                        ),

                        const SizedBox(width: 6),

                        // Circular Play/Pause Button
                        InkWell(
                          onTap: () => controller.togglePlayPause(),
                          borderRadius: BorderRadius.circular(22),
                          child: Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: const Color(0xFF28222E),
                              border: Border.all(
                                color: const Color(0x26FFEBF0),
                                width: 1.0,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: isPlaying
                                      ? MidnightVelvetTokens.glowEmberLow
                                      : Colors.transparent,
                                  blurRadius: 10,
                                  spreadRadius: 1,
                                ),
                              ],
                            ),
                            child: Center(
                              child: Icon(
                                isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                size: 24,
                                color: const Color(0xFFECE7E2),
                              ),
                            ),
                          ),
                        ),

                        const SizedBox(width: 6),

                        // Skip Next
                        IconButton(
                          icon: const Icon(Icons.skip_next_rounded),
                          iconSize: 22,
                          color: const Color(0xFFECE7E2),
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(30, 30),
                          ),
                          onPressed: () => controller.next(),
                        ),

                        if (onToggleQueue != null) ...[
                          const SizedBox(width: 2),
                          IconButton(
                            icon: const Icon(Icons.queue_music_rounded),
                            iconSize: 15,
                            color: const Color(0xFF5A5460),
                            tooltip: 'Session Queue',
                            style: IconButton.styleFrom(
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(26, 26),
                            ),
                            onPressed: onToggleQueue,
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
  }

  Widget _buildDefaultDiscArt() {
    return Image.asset(
      'assets/images/player_cover_disc.png',
      fit: BoxFit.cover,
      errorBuilder: (_, __, ___) => Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF5A2A32), Color(0xFF2C1418), Color(0xFF140A0D)],
          ),
        ),
        child: Center(
          child: Container(
            width: 16,
            height: 16,
            decoration: const BoxDecoration(
              color: Color(0xFFE5A96A),
              shape: BoxShape.circle,
            ),
            child: const Center(
              child: Icon(
                Icons.music_note_rounded,
                size: 10,
                color: Colors.black,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGradientWaveform(double progress, bool isPlaying) {
    const barCount = 52;
    // Exact 52-bar spectrum heights reverse-engineered directly from reference pixels
    const heights = [
      0.05, 0.08, 0.18, 0.24, 0.33, 0.48, 0.63, 0.78, 0.89, 0.85,
      0.78, 0.67, 0.70, 0.70, 0.70, 0.74, 0.81, 0.74, 0.59, 0.52,
      0.59, 0.67, 0.70, 0.85, 0.96, 1.00, 0.93, 0.93, 0.89, 0.78,
      0.78, 0.78, 0.67, 0.48, 0.44, 0.48, 0.41, 0.44, 0.48, 0.59,
      0.48, 0.41, 0.30, 0.22, 0.15, 0.19, 0.37, 0.52, 0.41, 0.26,
      0.26, 0.15,
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        final totalWidth = constraints.maxWidth;
        if (totalWidth <= 8) return const SizedBox.shrink();
        final effectiveBarCount = math.min(
          barCount,
          math.max(12, (totalWidth / 5.5).floor()),
        );
        final barWidth = (totalWidth / effectiveBarCount * 0.52).clamp(1.6, 3.6);

        // At 0:00 or start, illuminate the entire waveform with radiant reference colors
        final effectiveProgress = progress <= 0.02 ? 1.0 : progress;

        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.end, // Bottom-aligned baseline matching reference
          children: List.generate(effectiveBarCount, (i) {
            final t = effectiveBarCount > 1 ? i / (effectiveBarCount - 1) : 0.0;
            final barProgress = i / effectiveBarCount;
            final isPlayed = barProgress <= effectiveProgress;
            final normalizedHeight = heights[i % heights.length];
            final barHeight = math.max(3.5, 3.5 + (normalizedHeight * 31.0));

            // Soft velvety studio champagne amber to dusty rose / wine ember
            final Color color;
            if (t < 0.48) {
              // Soft warm champagne gold
              color = Color.lerp(
                const Color(0xFFF2C79A), // soft warm champagne
                const Color(0xFFE5A66E), // warm amber gold
                t / 0.48,
              )!;
            } else if (t > 0.52) {
              // Soft dusty coral rose to deep warm wine ember
              color = Color.lerp(
                const Color(0xFFD47F78), // soft dusty coral rose
                const Color(0xFF94474B), // deep velvety wine ember
                (t - 0.52) / 0.48,
              )!;
            } else {
              // Smooth midpoint transition
              color = Color.lerp(
                const Color(0xFFE5A66E),
                const Color(0xFFD47F78),
                (t - 0.48) / 0.04,
              )!;
            }

            return Container(
              width: barWidth,
              height: barHeight,
              decoration: BoxDecoration(
                color: isPlayed ? color : color.withValues(alpha: 0.65),
                borderRadius: const BorderRadius.vertical(top: Radius.circular(1.2)),
                boxShadow: [
                  BoxShadow(
                    color: color.withValues(alpha: isPlayed ? 0.35 : 0.16),
                    blurRadius: 4,
                    spreadRadius: 0,
                  ),
                ],
              ),
            );
          }),
        );
      },
    );
  }
}
