import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/providers.dart';
import '../../../../shared/models/music_item.dart';
import '../../../../shared/models/track.dart';
import '../../../../shared/widgets/desktop_waveform_scrubber.dart';
import '../../../artwork/presentation/miee_artwork_image.dart';
import '../../../connect/presentation/connect_sheet.dart';
import '../../../connect/providers/connect_providers.dart';
import '../../../library/providers/library_providers.dart';
import '../../../sleep_timer/presentation/sleep_timer_sheet.dart';
import '../../../sleep_timer/providers/sleep_timer_provider.dart';
import '../../../youtube/domain/youtube_model.dart';

/// Integrated solid opaque bottom playback bar for Miee Desktop (`80px` docked).
/// Reserves its own height in [DesktopShell] so scrollable content never
/// overlaps behind the player bar.
class DesktopFloatingPlayer extends ConsumerStatefulWidget {
  final VoidCallback? onOpenNowSpinning;
  final VoidCallback? onToggleQueue;
  final bool isQueueOpen;
  final String? currentPath;

  const DesktopFloatingPlayer({
    super.key,
    this.onOpenNowSpinning,
    this.onToggleQueue,
    this.isQueueOpen = false,
    this.currentPath,
  });

  static const double barHeight = 80.0;

  @override
  ConsumerState<DesktopFloatingPlayer> createState() =>
      _DesktopFloatingPlayerState();
}

class _DesktopFloatingPlayerState
    extends ConsumerState<DesktopFloatingPlayer> {
  double _lastNonZeroVolume = 0.85;

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds < 0 ? 0 : duration.inSeconds;
    final minutes = totalSeconds ~/ 60;
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  Track _toTrack(MusicItem item) {
    if (item is YouTubeVideo) return item.toTrack();
    if (item is Track) return item;
    return Track(
      id: item.id,
      title: item.title,
      artist: item.artist,
      imageUrl: item.imageUrl,
      duration: item.duration,
      filePath: item.filePath,
      albumName: item.album,
    );
  }

  @override
  Widget build(BuildContext context) {
    final playbackState = ref.watch(playerControllerProvider);
    final controller = ref.read(playerControllerProvider.notifier);
    final favorites = ref.watch(favoritesProvider);
    final sleepState = ref.watch(sleepTimerProvider);
    final connectState = ref.watch(connectControllerProvider);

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

    final isFavorited = currentTrack != null &&
        favorites.any((f) => isSameTrackId(f.id, currentTrack.id));

    final volume = playbackState.volume.clamp(0.0, 1.0);
    if (volume > 0.01) {
      _lastNonZeroVolume = volume;
    }

    final isNowPlayingRoute = widget.currentPath == '/now-playing';

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompactBar = constraints.maxWidth < 940;
        final horizontalPad = isCompactBar ? 12.0 : 20.0;
        final zoneGap = isCompactBar ? 12.0 : 20.0;

        return Container(
          width: double.infinity,
          height: DesktopFloatingPlayer.barHeight,
          padding: EdgeInsets.symmetric(horizontal: horizontalPad),
          decoration: const BoxDecoration(
            color: MidnightVelvetTokens.surfacePrimary,
            border: Border(
              top: BorderSide(
                color: MidnightVelvetTokens.borderSubtle,
                width: 1.0,
              ),
            ),
          ),
          child: Row(
            children: [
              // ── 1. Left: 52x52 Artwork, Track Metadata & Favorite ──────
              Expanded(
                flex: 3,
                child: Row(
                  children: [
                    _PlayerArtworkButton(
                      track: currentTrack,
                      onTap: widget.onOpenNowSpinning,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: InkWell(
                        onTap: widget.onOpenNowSpinning,
                        borderRadius: BorderRadius.circular(
                          MidnightVelvetTokens.radiusSm,
                        ),
                        hoverColor: MidnightVelvetTokens.surfaceElevated,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                            vertical: 4,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                currentTrack?.displayTitle ?? 'No Track Loaded',
                                style: MidnightVelvetTokens.cardTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                currentTrack?.artist ??
                                    'Select a track to play',
                                style: MidnightVelvetTokens.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    _PlayerIconButton(
                      icon: isFavorited
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      iconSize: 18,
                      tooltip: currentTrack == null
                          ? 'Favorite'
                          : isFavorited
                              ? 'Remove from Favorites'
                              : 'Add to Favorites',
                      color: currentTrack == null
                          ? MidnightVelvetTokens.textDisabled
                          : isFavorited
                              ? MidnightVelvetTokens.velvetCrimson
                              : MidnightVelvetTokens.textMuted,
                      onPressed: currentTrack == null
                          ? null
                          : () {
                              final favNotifier =
                                  ref.read(favoritesProvider.notifier);
                              if (isFavorited) {
                                favNotifier.removeFavorite(currentTrack.id);
                              } else {
                                favNotifier.addFavorite(_toTrack(currentTrack));
                              }
                            },
                    ),
                  ],
                ),
              ),

              SizedBox(width: zoneGap),

              // ── 2. Center: Transport Row + Waveform Scrubber ───────────
              Expanded(
                flex: 5,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _PlayerIconButton(
                              icon: Icons.shuffle_rounded,
                              iconSize: 17,
                              tooltip: playbackState.isShuffleEnabled
                                  ? 'Shuffle On'
                                  : 'Shuffle Off',
                              color: playbackState.isShuffleEnabled
                                  ? MidnightVelvetTokens.warmChampagne
                                  : MidnightVelvetTokens.textMuted,
                              onPressed: () => controller.toggleShuffle(),
                            ),
                            const SizedBox(width: 6),
                            _PlayerIconButton(
                              icon: Icons.skip_previous_rounded,
                              iconSize: 22,
                              tooltip: 'Previous',
                              color: MidnightVelvetTokens.textPrimary,
                              onPressed: () => controller.previous(),
                            ),
                            const SizedBox(width: 8),
                            _PlayPauseButton(
                              isPlaying: isPlaying,
                              isLoading: isLoading,
                              onTap: () => controller.togglePlayPause(),
                            ),
                            const SizedBox(width: 8),
                            _PlayerIconButton(
                              icon: Icons.skip_next_rounded,
                              iconSize: 22,
                              tooltip: 'Next',
                              color: MidnightVelvetTokens.textPrimary,
                              onPressed: () => controller.next(),
                            ),
                            const SizedBox(width: 6),
                            _PlayerIconButton(
                              icon: playbackState.repeatMode == RepeatMode.one
                                  ? Icons.repeat_one_rounded
                                  : Icons.repeat_rounded,
                              iconSize: 17,
                              tooltip: _repeatTooltip(playbackState.repeatMode),
                              color: playbackState.repeatMode != RepeatMode.off
                                  ? MidnightVelvetTokens.warmChampagne
                                  : MidnightVelvetTokens.textMuted,
                              onPressed: () => controller.toggleRepeatMode(),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            SizedBox(
                              width: 36,
                              child: Text(
                                currentTrack == null && !isLoading
                                    ? '--:--'
                                    : _formatDuration(position),
                                style: MidnightVelvetTokens.monoTime.copyWith(
                                  fontSize: 11,
                                  color: MidnightVelvetTokens.textSecondary,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: LayoutBuilder(
                                builder: (context, scrubberConstraints) {
                                  final w = scrubberConstraints.maxWidth;
                                  if (w < 44) {
                                    return const SizedBox(height: 22);
                                  }
                                  final barCount =
                                      (w / 5.5).floor().clamp(16, 60);
                                  final ratios =
                                      DiscreteWaveformScrubber.ratiosForTrack(
                                    currentTrack?.id ?? '__idle__',
                                    title: currentTrack?.title ?? 'idle',
                                    artist: currentTrack?.artist ?? 'idle',
                                    count: barCount,
                                  );

                                  return KeyedSubtree(
                                    key: ValueKey(currentTrack?.id ?? 'idle'),
                                    child: DiscreteWaveformScrubber(
                                      progress: progress,
                                      isPlaying: isPlaying,
                                      height: 22.0,
                                      barWidth: 2.5,
                                      barSpacing: 2.0,
                                      playedColor:
                                          MidnightVelvetTokens.warmChampagne,
                                      unplayedColor: const Color(0xFF2D2936),
                                      trackKey: currentTrack?.id ?? 'idle',
                                      customRatios: ratios,
                                      onSeek: (fraction) {
                                        if (!hasKnownDuration) return;
                                        final targetMs =
                                            (fraction.clamp(0.0, 1.0) *
                                                    totalMs)
                                                .round();
                                        controller.seek(
                                          Duration(milliseconds: targetMs),
                                        );
                                      },
                                    ),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 36,
                              child: Text(
                                hasKnownDuration
                                    ? _formatDuration(duration)
                                    : '--:--',
                                textAlign: TextAlign.right,
                                style: MidnightVelvetTokens.monoTime.copyWith(
                                  fontSize: 11,
                                  color: MidnightVelvetTokens.textSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              SizedBox(width: zoneGap),

              // ── 3. Right: Lyrics, Queue, Sleep Timer, Connect, Volume ──
              Expanded(
                flex: 3,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _PlayerIconButton(
                        icon: isNowPlayingRoute
                            ? Icons.lyrics_rounded
                            : Icons.lyrics_outlined,
                        iconSize: 18,
                        tooltip: isNowPlayingRoute
                            ? 'Close Now Playing'
                            : 'Now Playing & Lyrics',
                        isActive: isNowPlayingRoute,
                        color: isNowPlayingRoute
                            ? MidnightVelvetTokens.warmChampagne
                            : MidnightVelvetTokens.textSecondary,
                        onPressed: widget.onOpenNowSpinning,
                      ),
                      const SizedBox(width: 2),
                      _PlayerIconButton(
                        icon: Icons.queue_music_rounded,
                        iconSize: 18,
                        tooltip: widget.isQueueOpen
                            ? 'Hide Queue (Esc)'
                            : 'Show Queue',
                        isActive: widget.isQueueOpen,
                        color: widget.isQueueOpen
                            ? MidnightVelvetTokens.warmChampagne
                            : MidnightVelvetTokens.textSecondary,
                        onPressed: widget.onToggleQueue,
                      ),
                      const SizedBox(width: 2),
                      _PlayerIconButton(
                        icon: sleepState.isActive
                            ? Icons.bedtime_rounded
                            : Icons.bedtime_outlined,
                        iconSize: 18,
                        tooltip: sleepState.isActive
                            ? (sleepState.isEndOfTrack
                                ? 'Sleep Timer: End of track'
                                : 'Sleep Timer: ${sleepState.formattedRemainingTime}')
                            : 'Sleep Timer',
                        isActive: sleepState.isActive,
                        color: sleepState.isActive
                            ? MidnightVelvetTokens.warmChampagne
                            : MidnightVelvetTokens.textSecondary,
                        onPressed: () => SleepTimerSheet.show(context),
                      ),
                      const SizedBox(width: 2),
                      _PlayerIconButton(
                        icon: connectState.isRemote
                            ? Icons.cast_connected_rounded
                            : Icons.speaker_group_outlined,
                        iconSize: 18,
                        tooltip: connectState.isRemote
                            ? 'Audio Output / Connect — ${connectState.activeDevice.name}'
                            : 'Audio Output / Connect',
                        isActive: connectState.isRemote,
                        color: connectState.isRemote
                            ? MidnightVelvetTokens.warmChampagne
                            : MidnightVelvetTokens.textSecondary,
                        onPressed: () => ConnectSheet.show(context),
                      ),
                      const SizedBox(width: 2),
                      _PlayerIconButton(
                        icon: volume <= 0.001
                            ? Icons.volume_off_rounded
                            : volume < 0.5
                                ? Icons.volume_down_rounded
                                : Icons.volume_up_rounded,
                        iconSize: 18,
                        tooltip: volume <= 0.001 ? 'Unmute' : 'Mute',
                        color: volume <= 0.001
                            ? MidnightVelvetTokens.textMuted
                            : MidnightVelvetTokens.textSecondary,
                        onPressed: () {
                          if (volume <= 0.001) {
                            controller.setVolume(
                              _lastNonZeroVolume.clamp(0.1, 1.0),
                            );
                          } else {
                            controller.setVolume(0.0);
                          }
                        },
                      ),
                      if (!isCompactBar) ...[
                        const SizedBox(width: 4),
                        SizedBox(
                          width: 78,
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 3.0,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 5.5,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 11.0,
                              ),
                              activeTrackColor:
                                  MidnightVelvetTokens.warmChampagne,
                              inactiveTrackColor:
                                  MidnightVelvetTokens.surfaceRecessed,
                              thumbColor: MidnightVelvetTokens.textPrimary,
                              overlayColor: MidnightVelvetTokens.surfaceActive,
                            ),
                            child: Slider(
                              value: volume,
                              min: 0.0,
                              max: 1.0,
                              onChanged: (v) => controller.setVolume(v),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String _repeatTooltip(RepeatMode mode) {
    switch (mode) {
      case RepeatMode.off:
        return 'Repeat Off';
      case RepeatMode.all:
        return 'Repeat All';
      case RepeatMode.one:
        return 'Repeat One';
    }
  }
}

class _PlayerArtworkButton extends StatefulWidget {
  final MusicItem? track;
  final VoidCallback? onTap;

  const _PlayerArtworkButton({
    required this.track,
    required this.onTap,
  });

  @override
  State<_PlayerArtworkButton> createState() => _PlayerArtworkButtonState();
}

class _PlayerArtworkButtonState extends State<_PlayerArtworkButton> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      enabled: widget.onTap != null,
      onShowHoverHighlight: (v) => setState(() => _hovered = v),
      onShowFocusHighlight: (v) => setState(() => _focused = v),
      mouseCursor: widget.onTap != null
          ? SystemMouseCursors.click
          : MouseCursor.defer,
      shortcuts: const <ShortcutActivator, Intent>{
        SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
        SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onTap?.call();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: MidnightVelvetTokens.artworkFallbackBg,
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
            border: Border.all(
              color: _focused
                  ? MidnightVelvetTokens.borderFocus
                  : _hovered
                      ? MidnightVelvetTokens.borderStrong
                      : MidnightVelvetTokens.borderSubtle,
              width: _focused ? 2.0 : 1.0,
            ),
          ),
          child: ClipRRect(
            borderRadius:
                BorderRadius.circular(MidnightVelvetTokens.radiusSm - 1),
            child: AspectRatio(
              aspectRatio: 1.0,
              child: widget.track != null
                  ? MieeArtworkImage(
                      musicItem: widget.track,
                      width: 52,
                      height: 52,
                      fit: BoxFit.cover,
                    )
                  : const Center(
                      child: Icon(
                        Icons.music_note_rounded,
                        size: 20,
                        color: MidnightVelvetTokens.textMuted,
                      ),
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayPauseButton extends StatefulWidget {
  final bool isPlaying;
  final bool isLoading;
  final VoidCallback onTap;

  const _PlayPauseButton({
    required this.isPlaying,
    required this.isLoading,
    required this.onTap,
  });

  @override
  State<_PlayPauseButton> createState() => _PlayPauseButtonState();
}

class _PlayPauseButtonState extends State<_PlayPauseButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _pressed
        ? MidnightVelvetTokens.velvetCrimsonPressed
        : _hovered
            ? MidnightVelvetTokens.velvetCrimsonHover
            : MidnightVelvetTokens.velvetCrimson;

    return Tooltip(
      message: widget.isPlaying ? 'Pause (Space)' : 'Play (Space)',
      child: FocusableActionDetector(
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        mouseCursor: SystemMouseCursors.click,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapCancel: () => setState(() => _pressed = false),
          onTapUp: (_) => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: Duration(milliseconds: _pressed ? 75 : 110),
            curve: Curves.easeOutCubic,
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: bgColor,
              border: _focused
                  ? Border.all(
                      color: MidnightVelvetTokens.borderFocus,
                      width: 2.0,
                    )
                  : null,
            ),
            child: Center(
              child: widget.isLoading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.0,
                        color: MidnightVelvetTokens.onAccent,
                      ),
                    )
                  : Icon(
                      widget.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 20,
                      color: MidnightVelvetTokens.onAccent,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerIconButton extends StatefulWidget {
  final IconData icon;
  final double iconSize;
  final String tooltip;
  final Color color;
  final bool isActive;
  final VoidCallback? onPressed;

  const _PlayerIconButton({
    required this.icon,
    required this.iconSize,
    required this.tooltip,
    required this.color,
    this.isActive = false,
    this.onPressed,
  });

  @override
  State<_PlayerIconButton> createState() => _PlayerIconButtonState();
}

class _PlayerIconButtonState extends State<_PlayerIconButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onPressed != null;
    final bgColor = _pressed
        ? MidnightVelvetTokens.surfaceActive
        : widget.isActive || _hovered
            ? MidnightVelvetTokens.surfaceElevated
            : Colors.transparent;

    return Tooltip(
      message: widget.tooltip,
      waitDuration: const Duration(milliseconds: 350),
      child: FocusableActionDetector(
        enabled: enabled,
        onShowHoverHighlight: (v) => setState(() => _hovered = v),
        onShowFocusHighlight: (v) => setState(() => _focused = v),
        mouseCursor:
            enabled ? SystemMouseCursors.click : MouseCursor.defer,
        shortcuts: const <ShortcutActivator, Intent>{
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onPressed?.call();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown:
              enabled ? (_) => setState(() => _pressed = true) : null,
          onTapCancel: () => setState(() => _pressed = false),
          onTapUp: (_) => setState(() => _pressed = false),
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: Duration(milliseconds: _pressed ? 75 : 110),
            curve: Curves.easeOutCubic,
            width: 28,
            height: 28,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
              border: Border.all(
                color: _focused
                    ? MidnightVelvetTokens.borderFocus
                    : Colors.transparent,
                width: _focused ? 2.0 : 1.0,
              ),
            ),
            child: Center(
              child: Icon(
                widget.icon,
                size: widget.iconSize,
                color: widget.color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
