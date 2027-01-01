import 'dart:ui';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../app/theme/app_colors.dart';
import '../../../core/audio/playback_state.dart';
import '../../../core/audio/providers.dart';
import '../../../shared/models/music_item.dart';
import '../../../shared/models/track.dart';
import '../../../shared/widgets/waveform_widget.dart';
import '../../artwork/presentation/miee_artwork_image.dart';
import '../../library/providers/library_providers.dart';
import '../providers/lyrics_providers.dart';

/// Approved Cinematic Full-Screen Synchronised Lyrics Screen.
///
/// Shares the exact same [playerControllerProvider] and LRCLIB
/// [lyricsWithDurationProvider] as the Normal Now Playing screen so switching
/// between views never interrupts playback or recreates the player.
///
/// Design constraints enforced:
/// - Original lyrics only (no translation controls or placeholders).
/// - No Lyrics/Queue pill buttons and no bottom navigation dock inside this view.
/// - Reusable [WaveformWidget] replaces the traditional horizontal seek bar.
class ImmersiveLyricsPage extends ConsumerStatefulWidget {
  const ImmersiveLyricsPage({super.key});

  @override
  ConsumerState<ImmersiveLyricsPage> createState() =>
      _ImmersiveLyricsPageState();
}

class _ImmersiveLyricsPageState extends ConsumerState<ImmersiveLyricsPage> {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  int _lastActiveIndex = -1;
  String? _lastTrackId;

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _resetForTrack(String? trackId) {
    if (_lastTrackId == trackId) return;
    _lastTrackId = trackId;
    _lastActiveIndex = -1;
    _lineKeys.clear();
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  void _scrollToActiveLine(int index) {
    if (index < 0 || index == _lastActiveIndex) return;
    _lastActiveIndex = index;
    final key = _lineKeys[index];
    final ctx = key?.currentContext;
    if (ctx == null) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.36,
      duration: const Duration(milliseconds: 620),
      curve: Curves.easeInOutCubic,
    );
  }

  void _returnToPlayer() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/player');
    }
  }

  String _formatDuration(Duration duration) {
    if (duration <= Duration.zero) return '0:00';
    final totalSeconds = duration.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final currentTrack =
        ref.watch(playerControllerProvider.select((s) => s.currentTrack));
    final isPlaying = ref.watch(playerControllerProvider
        .select((s) => s.status == PlaybackStatus.playing));
    final isBuffering = ref.watch(playerControllerProvider
        .select((s) => s.status == PlaybackStatus.loading));
    final position =
        ref.watch(playerControllerProvider.select((s) => s.position));
    final duration =
        ref.watch(playerControllerProvider.select((s) => s.duration));
    final isShuffle =
        ref.watch(playerControllerProvider.select((s) => s.isShuffleEnabled));
    final repeatMode =
        ref.watch(playerControllerProvider.select((s) => s.repeatMode));
    final favorites = ref.watch(favoritesProvider);
    final controller = ref.read(playerControllerProvider.notifier);

    _resetForTrack(currentTrack?.id);

    final isLiked =
        currentTrack != null && favorites.any((f) => f.id == currentTrack.id);
    final cobalt = context.colors.accentCobalt;
    final hasDuration = duration > Duration.zero;
    final progress = hasDuration
        ? (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0)
        : 0.0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _returnToPlayer();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0D14),
        body: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Cinematic Blurred Album Artwork Background
            if (currentTrack != null && currentTrack.imageUrl.isNotEmpty)
              ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 38, sigmaY: 38),
                child: MieeArtworkImage(
                  musicItem: currentTrack,
                  explicitUrl: currentTrack.imageUrl,
                  fit: BoxFit.cover,
                ),
              )
            else
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFF132247),
                      Color(0xFF0A0D14),
                      Color(0xFF07090F),
                    ],
                  ),
                ),
              ),

            // Contrast-preserving dark cobalt scrim
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.56),
                    const Color(0xFF091020).withValues(alpha: 0.78),
                    Colors.black.withValues(alpha: 0.90),
                  ],
                ),
              ),
            ),

            // 2. Main Foreground Column
            SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // A. Top Header: Back • Miee Branding • Options
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Back to Now Playing',
                          icon: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: Colors.white,
                            size: 30,
                          ),
                          onPressed: _returnToPlayer,
                        ),
                        const Spacer(),
                        Text(
                          'miee.',
                          style: GoogleFonts.plusJakartaSans(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.5,
                            color: Colors.white,
                          ),
                        ),
                        const Spacer(),
                        PopupMenuButton<String>(
                          icon: const Icon(
                            Icons.more_horiz_rounded,
                            color: Colors.white,
                          ),
                          tooltip: 'Lyrics options',
                          onSelected: (value) {
                            if (value == 'retry' && currentTrack != null) {
                              final key = LyricsLookupKey(
                                track: currentTrack,
                                actualDurationSeconds:
                                    hasDuration ? duration.inSeconds : null,
                              );
                              ref.invalidate(lyricsWithDurationProvider(key));
                            } else if (value == 'close') {
                              _returnToPlayer();
                            }
                          },
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                              value: 'retry',
                              child: Text('Refresh lyrics'),
                            ),
                            PopupMenuItem(
                              value: 'close',
                              child: Text('Back to Now Playing'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // B. Compact Song Info Header
                  if (currentTrack != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 16, 12),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: MieeArtworkImage(
                              musicItem: currentTrack,
                              explicitUrl: currentTrack.imageUrl.isNotEmpty
                                  ? currentTrack.imageUrl
                                  : null,
                              width: 48,
                              height: 48,
                              fit: BoxFit.cover,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  currentTrack.displayTitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  currentTrack.displayArtist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.plusJakartaSans(
                                    fontSize: 13,
                                    color: Colors.white.withValues(alpha: 0.72),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: isLiked ? 'Unlike song' : 'Like song',
                            icon: Icon(
                              isLiked
                                  ? Icons.favorite_rounded
                                  : Icons.favorite_border_rounded,
                              color: isLiked ? cobalt : Colors.white70,
                            ),
                            onPressed: () {
                              final favNotifier =
                                  ref.read(favoritesProvider.notifier);
                              if (isLiked) {
                                favNotifier.removeFavorite(currentTrack.id);
                              } else {
                                final trackObj = currentTrack is Track
                                    ? currentTrack
                                    : Track(
                                        id: currentTrack.id,
                                        title: currentTrack.title,
                                        artist: currentTrack.artist,
                                        imageUrl: currentTrack.imageUrl,
                                        duration: currentTrack.duration,
                                        filePath: currentTrack.filePath,
                                      );
                                favNotifier.addFavorite(trackObj);
                              }
                            },
                          ),
                        ],
                      ),
                    ),

                  // C. Original Lyrics Viewport (No Translations)
                  Expanded(
                    child: currentTrack == null
                        ? const Center(
                            child: Text(
                              'No track playing',
                              style: TextStyle(color: Colors.white70),
                            ),
                          )
                        : _buildLyricsBody(
                            track: currentTrack,
                            position: position,
                            duration: duration,
                            isPlaying: isPlaying && !isBuffering,
                            activeColor: cobalt,
                          ),
                  ),

                  // D. Waveform Progress & Timestamps (NO horizontal Slider)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                    child: Column(
                      children: [
                        WaveformWidget(
                          isPlaying: isPlaying,
                          isBuffering: isBuffering,
                          position: position,
                          duration: hasDuration ? duration : null,
                          activeProgress: progress,
                          trackKey: currentTrack?.id,
                          height: 44,
                          barCount: 46,
                          activeColor: cobalt,
                          inactiveColor: Colors.white.withValues(alpha: 0.28),
                          onScrub: hasDuration
                              ? (ratio) {
                                  final targetMs =
                                      (duration.inMilliseconds * ratio).round();
                                  controller.seek(
                                    Duration(
                                      milliseconds: targetMs.clamp(
                                        0,
                                        duration.inMilliseconds,
                                      ),
                                    ),
                                  );
                                }
                              : null,
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _formatDuration(position),
                              style: GoogleFonts.geist(
                                fontSize: 12,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                            Text(
                              hasDuration ? _formatDuration(duration) : '--:--',
                              style: GoogleFonts.geist(
                                fontSize: 12,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),

                  // E. Playback Controls Below Waveform
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                      children: [
                        IconButton(
                          tooltip: 'Shuffle',
                          icon: Icon(
                            Icons.shuffle_rounded,
                            color: isShuffle ? cobalt : Colors.white70,
                          ),
                          onPressed: controller.toggleShuffle,
                        ),
                        IconButton(
                          tooltip: 'Previous track',
                          icon: const Icon(
                            Icons.skip_previous_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                          onPressed: controller.previous,
                        ),
                        Container(
                          width: 62,
                          height: 62,
                          decoration: BoxDecoration(
                            color: cobalt,
                            shape: BoxShape.circle,
                          ),
                          child: IconButton(
                            tooltip: isPlaying ? 'Pause' : 'Play',
                            icon: Icon(
                              isPlaying
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              color: Colors.white,
                              size: 34,
                            ),
                            onPressed: controller.togglePlayPause,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Next track',
                          icon: const Icon(
                            Icons.skip_next_rounded,
                            color: Colors.white,
                            size: 32,
                          ),
                          onPressed: controller.next,
                        ),
                        IconButton(
                          tooltip: 'Repeat',
                          icon: Icon(
                            repeatMode == RepeatMode.one
                                ? Icons.repeat_one_rounded
                                : Icons.repeat_rounded,
                            color: repeatMode == RepeatMode.off
                                ? Colors.white70
                                : cobalt,
                          ),
                          onPressed: controller.toggleRepeatMode,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLyricsBody({
    required MusicItem track,
    required Duration position,
    required Duration duration,
    required bool isPlaying,
    required Color activeColor,
  }) {
    final lookupKey = LyricsLookupKey(
      track: track,
      actualDurationSeconds:
          duration > Duration.zero ? duration.inSeconds : null,
    );
    final asyncLyrics = ref.watch(lyricsWithDurationProvider(lookupKey));

    return asyncLyrics.when(
      loading: () => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: activeColor, strokeWidth: 2.4),
            const SizedBox(height: 14),
            Text(
              'Loading lyrics...',
              style: GoogleFonts.plusJakartaSans(
                color: Colors.white70,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
      error: (_, __) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.cloud_off_rounded,
                color: Colors.white54,
                size: 40,
              ),
              const SizedBox(height: 12),
              Text(
                'Unable to load lyrics right now.',
                textAlign: TextAlign.center,
                style: GoogleFonts.plusJakartaSans(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white30),
                ),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Retry'),
                onPressed: () {
                  ref.read(lyricsRepositoryProvider).clearCache();
                  ref.invalidate(lyricsWithDurationProvider(lookupKey));
                },
              ),
            ],
          ),
        ),
      ),
      data: (lyrics) {
        if (lyrics.lines.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.lyrics_outlined,
                    color: Colors.white54,
                    size: 40,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No verified lyrics available for this song.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.plusJakartaSans(
                      color: Colors.white70,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: Colors.white),
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Try again'),
                    onPressed: () {
                      ref.read(lyricsRepositoryProvider).clearCache();
                      ref.invalidate(lyricsWithDurationProvider(lookupKey));
                    },
                  ),
                ],
              ),
            ),
          );
        }

        final activeIndex =
            lyrics.isSynced ? lyrics.findActiveLineIndex(position) : -1;
        final activeInstrumental = (lyrics.isSynced && activeIndex < 0)
            ? lyrics.findActiveVerifiedInstrumentalSegment(position)
            : null;
        if (lyrics.isSynced && activeIndex >= 0) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scrollToActiveLine(activeIndex);
          });
        }

        return Stack(
          alignment: Alignment.center,
          children: [
            AnimatedOpacity(
              opacity: activeInstrumental != null ? 0.45 : 1.0,
              duration: const Duration(milliseconds: 360),
              curve: Curves.easeInOutCubic,
              child: ListView.builder(
                controller: _scrollController,
                physics: const BouncingScrollPhysics(),
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
                itemCount: lyrics.lines.length,
                itemBuilder: (context, index) {
                  final line = lyrics.lines[index];
                  final isActive = lyrics.isSynced && index == activeIndex;
                  final isPast = lyrics.isSynced &&
                      activeIndex >= 0 &&
                      index < activeIndex;
                  final lineKey = _lineKeys.putIfAbsent(index, GlobalKey.new);

                  final Color textColor;
                  final double fontSize;
                  final FontWeight fontWeight;
                  if (!lyrics.isSynced) {
                    textColor = Colors.white.withValues(alpha: 0.88);
                    fontSize = 20;
                    fontWeight = FontWeight.w500;
                  } else if (isActive) {
                    textColor = activeColor;
                    fontSize = 28;
                    fontWeight = FontWeight.w800;
                  } else if (isPast) {
                    textColor = Colors.white.withValues(alpha: 0.42);
                    fontSize = 22;
                    fontWeight = FontWeight.w600;
                  } else {
                    textColor = Colors.white.withValues(alpha: 0.68);
                    fontSize = 22;
                    fontWeight = FontWeight.w600;
                  }

                  return Container(
                    key: lineKey,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: GestureDetector(
                      onTap: lyrics.isSynced
                          ? () => ref
                              .read(playerControllerProvider.notifier)
                              .seek(line.time)
                          : null,
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 420),
                        curve: Curves.easeInOutCubic,
                        style: GoogleFonts.plusJakartaSans(
                          fontSize: fontSize,
                          fontWeight: fontWeight,
                          height: 1.32,
                          color: textColor,
                        ),
                        child: Text(line.text),
                      ),
                    ),
                  );
                },
              ),
            ),
            IgnorePointer(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 380),
                switchInCurve: Curves.easeInOutCubic,
                switchOutCurve: Curves.easeInOutCubic,
                child: activeInstrumental != null
                    ? _AnimatedInstrumentalNote(
                        key: ValueKey(
                          '${track.id}|${activeInstrumental.startTime.inMilliseconds}',
                        ),
                        color: activeColor,
                        isPlaying: isPlaying,
                      )
                    : const SizedBox.shrink(key: ValueKey('no_inst')),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Restrained, pulsing musical note (♪) rendered inside the lyrics viewport
/// strictly during verified instrumental intro/interlude/outro segments.
class _AnimatedInstrumentalNote extends StatefulWidget {
  final Color color;
  final bool isPlaying;

  const _AnimatedInstrumentalNote({
    super.key,
    required this.color,
    required this.isPlaying,
  });

  @override
  State<_AnimatedInstrumentalNote> createState() =>
      _AnimatedInstrumentalNoteState();
}

class _AnimatedInstrumentalNoteState extends State<_AnimatedInstrumentalNote>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;
  late final Animation<double> _opacity;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _opacity = Tween<double>(begin: 0.45, end: 0.92).animate(
      CurvedAnimation(parent: _pulse, curve: Curves.easeInOut),
    );
    _scale = Tween<double>(begin: 0.94, end: 1.06).animate(
      CurvedAnimation(parent: _pulse, curve: Curves.easeInOut),
    );
    if (widget.isPlaying) {
      _pulse.repeat(reverse: true);
    } else {
      _pulse.value = 0.5;
    }
  }

  @override
  void didUpdateWidget(_AnimatedInstrumentalNote oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_pulse.isAnimating) {
      _pulse.repeat(reverse: true);
    } else if (!widget.isPlaying && _pulse.isAnimating) {
      _pulse.stop();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _opacity,
      child: ScaleTransition(
        scale: _scale,
        child: Text(
          '♪',
          style: TextStyle(
            fontSize: 44,
            fontWeight: FontWeight.w700,
            color: widget.color,
          ),
        ),
      ),
    );
  }
}
