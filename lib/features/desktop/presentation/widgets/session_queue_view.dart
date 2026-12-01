import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/theme/midnight_velvet_tokens.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/player_controller.dart';
import '../../../../core/audio/providers.dart';
import '../../../../features/artwork/presentation/miee_artwork_image.dart';
import '../../../../features/library/providers/library_providers.dart';
import '../../../../features/lyrics/domain/lyrics_model.dart';
import '../../../../features/lyrics/providers/lyrics_providers.dart';
import '../../../../shared/models/music_item.dart';
import 'desktop_components.dart';

enum QueueViewTab {
  upNext,
  recent,
  lyrics,
}

/// Solid Midnight Velvet right-hand drawer/panel showing Up Next queue,
/// Recent playback history, and Lyrics for the active track.
class SessionQueueView extends ConsumerStatefulWidget {
  final VoidCallback? onClose;
  final bool isCompact;

  const SessionQueueView({
    super.key,
    this.onClose,
    this.isCompact = false,
  });

  @override
  ConsumerState<SessionQueueView> createState() => _SessionQueueViewState();
}

class _SessionQueueViewState extends ConsumerState<SessionQueueView> {
  QueueViewTab _activeTab = QueueViewTab.upNext;
  int? _hoveredQueueIndex;
  int? _hoveredRecentIndex;

  final ScrollController _queueScrollController = ScrollController();
  final ScrollController _recentScrollController = ScrollController();
  final ScrollController _lyricsScrollController = ScrollController();

  @override
  void dispose() {
    _queueScrollController.dispose();
    _recentScrollController.dispose();
    _lyricsScrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final queueManager = ref.watch(queueManagerProvider);
    final playbackSlice = ref.watch(
      playerControllerProvider.select(
        (s) => (s.status, s.currentTrack, s.queueVersion),
      ),
    );
    final isPlaying = playbackSlice.$1 == PlaybackStatus.playing;
    final currentTrack = playbackSlice.$2;
    final queue = queueManager.queue;
    final activeIndex = queueManager.currentIndex;
    final controller = ref.read(playerControllerProvider.notifier);

    return Container(
      decoration: const BoxDecoration(
        color: MidnightVelvetTokens.surfaceSidebar,
        border: Border(
          left: BorderSide(
            color: MidnightVelvetTokens.borderSubtle,
            width: 1.0,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildHeaderBar(queue.length, controller),
          const Divider(
            height: 1,
            thickness: 1,
            color: MidnightVelvetTokens.borderSubtle,
          ),
          Expanded(
            child: switch (_activeTab) {
              QueueViewTab.upNext =>
                _buildQueueList(queue, activeIndex, isPlaying, controller),
              QueueViewTab.recent => _buildRecentList(controller),
              QueueViewTab.lyrics => _buildLyricsTab(currentTrack),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderBar(int queueCount, PlayerController controller) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _QueueTabButton(
                    label: 'Up Next ($queueCount)',
                    isSelected: _activeTab == QueueViewTab.upNext,
                    onTap: () =>
                        setState(() => _activeTab = QueueViewTab.upNext),
                  ),
                  const SizedBox(width: 6),
                  _QueueTabButton(
                    label: 'Recent',
                    isSelected: _activeTab == QueueViewTab.recent,
                    onTap: () =>
                        setState(() => _activeTab = QueueViewTab.recent),
                  ),
                  const SizedBox(width: 6),
                  _QueueTabButton(
                    label: 'Lyrics',
                    isSelected: _activeTab == QueueViewTab.lyrics,
                    onTap: () =>
                        setState(() => _activeTab = QueueViewTab.lyrics),
                  ),
                ],
              ),
            ),
          ),
          if (_activeTab == QueueViewTab.upNext && queueCount > 0) ...[
            const SizedBox(width: 4),
            IconButton(
              onPressed: () => controller.clearQueue(),
              tooltip: 'Clear Queue',
              icon: const Icon(
                Icons.clear_all_rounded,
                size: 18,
                color: MidnightVelvetTokens.textSecondary,
              ),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.zero,
                minimumSize: const Size(28, 28),
              ),
            ),
          ],
          if (widget.onClose != null) ...[
            const SizedBox(width: 2),
            IconButton(
              onPressed: widget.onClose,
              tooltip: 'Close Panel (Esc)',
              icon: const Icon(
                Icons.close_rounded,
                size: 18,
                color: MidnightVelvetTokens.textSecondary,
              ),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.zero,
                minimumSize: const Size(28, 28),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildQueueList(
    List<MusicItem> queue,
    int activeIndex,
    bool isPlaying,
    PlayerController controller,
  ) {
    if (queue.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: DesktopStateBox(
            icon: Icons.queue_music_rounded,
            title: 'Queue is empty',
            subtitle: 'Play a track or album to build your listening queue.',
          ),
        ),
      );
    }

    return Scrollbar(
      controller: _queueScrollController,
      child: ReorderableListView.builder(
        scrollController: _queueScrollController,
        buildDefaultDragHandles: false,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
        itemCount: queue.length,
        onReorderItem: (oldIndex, newIndex) {
          final rawNewIndex = newIndex > oldIndex ? newIndex + 1 : newIndex;
          controller.reorderQueue(oldIndex, rawNewIndex);
        },
        itemBuilder: (context, index) {
          final track = queue[index];
          final isActive = index == activeIndex;
          final isHovered = _hoveredQueueIndex == index;

          return MouseRegion(
            key: ValueKey('queue_track_${track.id}_$index'),
            cursor: SystemMouseCursors.click,
            onEnter: (_) => setState(() => _hoveredQueueIndex = index),
            onExit: (_) {
              if (_hoveredQueueIndex == index) {
                setState(() => _hoveredQueueIndex = null);
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (isActive) {
                  controller.togglePlayPause();
                } else {
                  controller.skipToQueueItem(index);
                }
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 110),
                curve: Curves.easeOutCubic,
                margin: const EdgeInsets.symmetric(vertical: 2),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                constraints: const BoxConstraints(minHeight: 52),
                decoration: BoxDecoration(
                  color: isActive
                      ? MidnightVelvetTokens.velvetCrimsonTint
                      : isHovered
                          ? MidnightVelvetTokens.surfaceElevated
                          : Colors.transparent,
                  borderRadius:
                      BorderRadius.circular(MidnightVelvetTokens.radiusSm),
                  border: Border.all(
                    color: isActive
                        ? MidnightVelvetTokens.borderStrong
                        : Colors.transparent,
                    width: 1.0,
                  ),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Center(
                        child: isActive && isPlaying
                            ? const Icon(
                                Icons.graphic_eq_rounded,
                                size: 15,
                                color: MidnightVelvetTokens.warmChampagne,
                              )
                            : Text(
                                (index + 1).toString().padLeft(2, '0'),
                                style: MidnightVelvetTokens.monoTime.copyWith(
                                  fontSize: 11,
                                  color: isActive
                                      ? MidnightVelvetTokens.warmChampagne
                                      : MidnightVelvetTokens.textMuted,
                                ),
                              ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    _QueueArtwork(track: track),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            track.displayTitle,
                            style: MidnightVelvetTokens.cardTitle.copyWith(
                              fontSize: 13,
                              color: isActive
                                  ? MidnightVelvetTokens.warmChampagne
                                  : MidnightVelvetTokens.textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  track.artist,
                                  style: MidnightVelvetTokens.bodySmall.copyWith(
                                    fontSize: 11.5,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 6),
                              _SourceBadge(isYoutube: track.isYoutube),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    SizedBox(
                      width: 34,
                      child: Text(
                        track.duration.isNotEmpty ? track.duration : '--:--',
                        style: MidnightVelvetTokens.monoTime.copyWith(
                          fontSize: 11,
                          color: MidnightVelvetTokens.textMuted,
                        ),
                        textAlign: TextAlign.right,
                      ),
                    ),
                    const SizedBox(width: 2),
                    IconButton(
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 15,
                        color: MidnightVelvetTokens.textMuted,
                      ),
                      tooltip: 'Remove from Queue',
                      onPressed: () => controller.removeTrackAt(index),
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(24, 24),
                      ),
                    ),
                    ReorderableDragStartListener(
                      index: index,
                      child: const Padding(
                        padding: EdgeInsets.only(left: 2),
                        child: Icon(
                          Icons.drag_indicator_rounded,
                          size: 17,
                          color: MidnightVelvetTokens.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildRecentList(PlayerController controller) {
    final recentAsync = ref.watch(recentlyPlayedProvider);

    return recentAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: DesktopStateBox(
            isLoading: true,
            title: 'Loading recent tracks...',
          ),
        ),
      ),
      error: (_, __) => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: DesktopStateBox(
            isError: true,
            icon: Icons.error_outline_rounded,
            title: 'Unable to load history',
            subtitle: 'Recent playback entries could not be read.',
          ),
        ),
      ),
      data: (history) {
        if (history.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(
              child: DesktopStateBox(
                icon: Icons.history_rounded,
                title: 'No recent tracks',
                subtitle: 'Tracks played during this session will appear here.',
              ),
            ),
          );
        }

        return Scrollbar(
          controller: _recentScrollController,
          child: ListView.builder(
            controller: _recentScrollController,
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
            itemCount: history.length,
            itemBuilder: (context, index) {
              final entry = history[index];
              final track = entry.track.toTrack();
              final isHovered = _hoveredRecentIndex == index;

              return MouseRegion(
                cursor: SystemMouseCursors.click,
                onEnter: (_) => setState(() => _hoveredRecentIndex = index),
                onExit: (_) {
                  if (_hoveredRecentIndex == index) {
                    setState(() => _hoveredRecentIndex = null);
                  }
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => controller.playTrack(track),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 110),
                    curve: Curves.easeOutCubic,
                    margin: const EdgeInsets.symmetric(vertical: 2),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    constraints: const BoxConstraints(minHeight: 52),
                    decoration: BoxDecoration(
                      color: isHovered
                          ? MidnightVelvetTokens.surfaceElevated
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(
                        MidnightVelvetTokens.radiusSm,
                      ),
                    ),
                    child: Row(
                      children: [
                        _QueueArtwork(track: track),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                track.displayTitle,
                                style: MidnightVelvetTokens.cardTitle.copyWith(
                                  fontSize: 13,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      track.artist,
                                      style: MidnightVelvetTokens.bodySmall
                                          .copyWith(fontSize: 11.5),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  _SourceBadge(isYoutube: track.isYoutube),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton(
                          icon: const Icon(
                            Icons.play_arrow_rounded,
                            size: 19,
                            color: MidnightVelvetTokens.textSecondary,
                          ),
                          tooltip: 'Play Now',
                          onPressed: () => controller.playTrack(track),
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(26, 26),
                          ),
                        ),
                        const SizedBox(width: 2),
                        IconButton(
                          icon: const Icon(
                            Icons.add_to_queue_rounded,
                            size: 17,
                            color: MidnightVelvetTokens.warmChampagne,
                          ),
                          tooltip: 'Add to Queue',
                          onPressed: () => controller.addTrackToQueue(track),
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            padding: EdgeInsets.zero,
                            minimumSize: const Size(26, 26),
                          ),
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

  Widget _buildLyricsTab(MusicItem? currentTrack) {
    if (currentTrack == null) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: DesktopStateBox(
            icon: Icons.lyrics_outlined,
            title: 'No track playing',
            subtitle: 'Play a track to view lyrics.',
          ),
        ),
      );
    }

    final lyricsAsync = ref.watch(lyricsProvider(currentTrack));

    return lyricsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: DesktopStateBox(
            isLoading: true,
            title: 'Loading lyrics...',
          ),
        ),
      ),
      error: (_, __) => const Padding(
        padding: EdgeInsets.all(16),
        child: Center(
          child: DesktopStateBox(
            isError: true,
            icon: Icons.error_outline_rounded,
            title: 'Unable to load lyrics',
            subtitle: 'Check your connection or try another track.',
          ),
        ),
      ),
      data: (LyricsData lyrics) {
        if (lyrics.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(16),
            child: Center(
              child: DesktopStateBox(
                icon: Icons.lyrics_outlined,
                title: 'Lyrics unavailable',
                subtitle: 'No synchronized or plain lyrics found.',
              ),
            ),
          );
        }

        final currentPos = ref.watch(
          playerControllerProvider.select((s) => s.position),
        );

        return Scrollbar(
          controller: _lyricsScrollController,
          child: ListView.builder(
            controller: _lyricsScrollController,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            itemCount: lyrics.lines.length,
            itemBuilder: (context, index) {
              final line = lyrics.lines[index];
              final isCurrent = lyrics.isSynced &&
                  (index < lyrics.lines.length - 1
                      ? (currentPos >= line.time &&
                          currentPos < lyrics.lines[index + 1].time)
                      : currentPos >= line.time);

              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (lyrics.isSynced)
                      Container(
                        width: 3,
                        height: 18,
                        margin: const EdgeInsets.only(top: 2, right: 10),
                        decoration: BoxDecoration(
                          color: isCurrent
                              ? MidnightVelvetTokens.warmChampagne
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(
                            MidnightVelvetTokens.radiusXs,
                          ),
                        ),
                      ),
                    Expanded(
                      child: Text(
                        line.text,
                        style: MidnightVelvetTokens.bodyMedium.copyWith(
                          fontSize: isCurrent ? 14.5 : 13,
                          fontWeight:
                              isCurrent ? FontWeight.w600 : FontWeight.w400,
                          color: !lyrics.isSynced
                              ? MidnightVelvetTokens.textPrimary
                              : isCurrent
                                  ? MidnightVelvetTokens.textPrimary
                                  : MidnightVelvetTokens.textMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _QueueTabButton extends StatefulWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _QueueTabButton({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  State<_QueueTabButton> createState() => _QueueTabButtonState();
}

class _QueueTabButtonState extends State<_QueueTabButton> {
  bool _hovered = false;
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _pressed
        ? MidnightVelvetTokens.surfaceActive
        : widget.isSelected || _hovered
            ? MidnightVelvetTokens.surfaceElevated
            : Colors.transparent;

    final borderColor = _focused
        ? MidnightVelvetTokens.borderFocus
        : widget.isSelected
            ? MidnightVelvetTokens.borderStrong
            : Colors.transparent;

    return FocusableActionDetector(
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
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
            border: Border.all(
              color: borderColor,
              width: _focused ? 2.0 : 1.0,
            ),
          ),
          child: Text(
            widget.label,
            style: MidnightVelvetTokens.bodySmall.copyWith(
              fontWeight: widget.isSelected ? FontWeight.w600 : FontWeight.w500,
              color: widget.isSelected || _hovered
                  ? MidnightVelvetTokens.textPrimary
                  : MidnightVelvetTokens.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _QueueArtwork extends StatelessWidget {
  final MusicItem track;

  const _QueueArtwork({required this.track});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.artworkFallbackBg,
        borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusSm),
        border: Border.all(
          color: MidnightVelvetTokens.borderSubtle,
          width: 1.0,
        ),
      ),
      child: ClipRRect(
        borderRadius:
            BorderRadius.circular(MidnightVelvetTokens.radiusSm - 1),
        child: AspectRatio(
          aspectRatio: 1.0,
          child: MieeArtworkImage(
            musicItem: track,
            width: 40,
            height: 40,
            fit: BoxFit.cover,
          ),
        ),
      ),
    );
  }
}

class _SourceBadge extends StatelessWidget {
  final bool isYoutube;

  const _SourceBadge({required this.isYoutube});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: MidnightVelvetTokens.surfaceRecessed,
        borderRadius: BorderRadius.circular(MidnightVelvetTokens.radiusXs),
        border: Border.all(
          color: MidnightVelvetTokens.borderSubtle,
          width: 1.0,
        ),
      ),
      child: Text(
        isYoutube ? 'STREAM' : 'LOCAL',
        style: MidnightVelvetTokens.monoBadge.copyWith(
          fontSize: 9,
          color: isYoutube
              ? MidnightVelvetTokens.warmChampagne
              : MidnightVelvetTokens.statusSuccess,
        ),
      ),
    );
  }
}
