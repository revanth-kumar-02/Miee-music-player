import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../../app/theme/app_colors.dart';
import '../../../../app/theme/app_spacing.dart';
import '../../../../app/theme/app_typography.dart';
import '../../../../core/audio/playback_state.dart';
import '../../../../core/audio/providers.dart';
import '../../../../shared/models/music_item.dart';
import '../../data/lyrics_repository.dart';
import '../../domain/lyrics_model.dart';
import '../../providers/lyrics_providers.dart';

class LyricsOverlay extends ConsumerStatefulWidget {
  final MusicItem track;
  final VoidCallback onClose;

  const LyricsOverlay({
    super.key,
    required this.track,
    required this.onClose,
  });

  @override
  ConsumerState<LyricsOverlay> createState() => _LyricsOverlayState();
}

class _LyricsOverlayState extends ConsumerState<LyricsOverlay>
    with SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _lineKeys = {};
  int _currentLineIndex = -1;
  String? _lastTrackId;
  LyricsData? _cachedLyricsData;
  List<LyricsTimelineEntry> _cachedTimeline = const [];

  // Bounded interpolation state (never acts as source of truth; synced to PlayerController)
  late final Ticker _interpTicker;
  final ValueNotifier<Duration> _interpolatedPos = ValueNotifier(Duration.zero);
  Duration _lastEnginePos = Duration.zero;
  DateTime _lastEnginePosAt = DateTime.now();
  bool _isActivelyPlaying = false;
  DateTime? _lastUserScrollAt;
  bool _showOffsetControls = false;

  String _formatOffset(Duration offset) {
    final ms = offset.inMilliseconds;
    if (ms == 0) return '0.0s';
    final sign = ms > 0 ? '+' : '';
    if (ms.abs() >= 1000 && ms % 100 == 0) {
      return '$sign${(ms / 1000.0).toStringAsFixed(1)}s';
    }
    return '$sign${ms}ms';
  }

  @override
  void initState() {
    super.initState();
    _interpTicker = createTicker(_onTick);
  }

  void _onTick(Duration _) {
    if (!_isActivelyPlaying) return;
    final elapsedMs =
        DateTime.now().difference(_lastEnginePosAt).inMilliseconds;
    // Bound interpolation strictly to <= 250ms ahead of last real audio engine update
    final boundedMs = elapsedMs.clamp(0, 250);
    _interpolatedPos.value = _lastEnginePos + Duration(milliseconds: boundedMs);
  }

  void _syncEnginePosition(Duration enginePos, bool isActivelyPlaying) {
    if (enginePos != _lastEnginePos) {
      _lastEnginePos = enginePos;
      _lastEnginePosAt = DateTime.now();
      _interpolatedPos.value = enginePos;
    }
    _isActivelyPlaying = isActivelyPlaying;
    if (isActivelyPlaying && !_interpTicker.isActive) {
      _interpTicker.start();
    } else if (!isActivelyPlaying && _interpTicker.isActive) {
      _interpTicker.stop();
      _interpolatedPos.value = _lastEnginePos;
    }
  }

  @override
  void dispose() {
    _interpTicker.dispose();
    _interpolatedPos.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToActiveLine(int index) {
    if (!_scrollController.hasClients || index < 0) return;
    if (_lastUserScrollAt != null &&
        DateTime.now().difference(_lastUserScrollAt!) <
            const Duration(seconds: 3)) {
      return;
    }

    final key = _lineKeys[index];
    if (key?.currentContext != null) {
      Scrollable.ensureVisible(
        key!.currentContext!,
        alignment: 0.42,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOutCubic,
      );
    } else {
      final viewportHeight = _scrollController.position.viewportDimension;
      final targetOffset = (index * 68.0) - (viewportHeight * 0.42);
      _scrollController.animateTo(
        targetOffset.clamp(0.0, _scrollController.position.maxScrollExtent),
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeInOutCubic,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final freshKey = _lineKeys[index];
        if (freshKey?.currentContext != null) {
          Scrollable.ensureVisible(
            freshKey!.currentContext!,
            alignment: 0.42,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeTrack =
        ref.watch(playerControllerProvider.select((s) => s.currentTrack)) ??
            widget.track;

    // Reset line tracking if the song changed so stale state is never retained
    if (_lastTrackId != activeTrack.id) {
      _lastTrackId = activeTrack.id;
      _currentLineIndex = -1;
      _cachedLyricsData = null;
      _cachedTimeline = const [];
      _lineKeys.clear();
      _lastUserScrollAt = null;
      _lastEnginePos = Duration.zero;
      _lastEnginePosAt = DateTime.now();
      _isActivelyPlaying = false;
      if (_interpTicker.isActive) {
        _interpTicker.stop();
      }
      _interpolatedPos.value = Duration.zero;
    }

    final currentPosition =
        ref.watch(playerControllerProvider.select((s) => s.position));
    final actualDuration =
        ref.watch(playerControllerProvider.select((s) => s.duration));
    final playbackStatus =
        ref.watch(playerControllerProvider.select((s) => s.status));
    final isBuffering = playbackStatus == PlaybackStatus.buffering ||
        playbackStatus == PlaybackStatus.loading;
    final isActivelyPlaying =
        playbackStatus == PlaybackStatus.playing && !isBuffering;

    // Only treat player duration as authoritative once loaded (>0s).
    // When provisional (no loaded duration yet), use `lyricsProvider(activeTrack)`
    // so provisional lookups and existing `lyricsProvider` overrides both work.
    final loadedDurSecs =
        actualDuration.inSeconds > 0 ? actualDuration.inSeconds : null;
    final lyricsAsync = loadedDurSecs == null
        ? ref.watch(lyricsProvider(activeTrack))
        : ref.watch(
            lyricsWithDurationProvider(
              LyricsLookupKey(
                track: activeTrack,
                actualDurationSeconds: loadedDurSecs,
              ),
            ),
          );

    return lyricsAsync.when(
      data: (lyricsData) {
        if (lyricsData.isEmpty) {
          _syncEnginePosition(currentPosition, false);
          return _buildEmptyState('No lyrics available for this song.');
        }

        final isSynced = lyricsData.isSynced;
        final ytVideoId = activeTrack.id.startsWith('youtube_')
            ? activeTrack.id.replaceFirst('youtube_', '')
            : null;
        final offsetKey = LyricsSyncOffsetStore.buildKey(
          trackId: activeTrack.id,
          youtubeVideoId: ytVideoId,
          lrclibId: lyricsData.lrclibId,
        );
        final lyricsOffset = ref.watch(lyricsOffsetProvider(offsetKey));
        final playbackCtx = LyricsPlaybackContext(
          trackId: activeTrack.id,
          youtubeVideoId: ytVideoId,
          actualDuration:
              loadedDurSecs != null ? Duration(seconds: loadedDurSecs) : null,
          playbackPosition: currentPosition,
          lyricsOffset: lyricsOffset,
        );
        final effectivePosition = playbackCtx.effectiveLyricsPosition;

        if (!identical(_cachedLyricsData, lyricsData)) {
          _cachedLyricsData = lyricsData;
          _cachedTimeline = lyricsData.buildTimeline();
        }
        final timeline = _cachedTimeline;
        int activeIndex = -1;

        if (isSynced && timeline.isNotEmpty) {
          activeIndex = LyricsData.findActiveTimelineIndex(
            timeline,
            effectivePosition,
          );

          if (activeIndex != _currentLineIndex) {
            _currentLineIndex = activeIndex;
            if (activeIndex >= 0) {
              final targetTrackId = activeTrack.id;
              final targetIndex = activeIndex;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted ||
                    _lastTrackId != targetTrackId ||
                    _currentLineIndex != targetIndex) {
                  return;
                }
                _scrollToActiveLine(targetIndex);
              });
            }
          }
        }

        final needsHighFreqInterp = isSynced &&
            isActivelyPlaying &&
            activeIndex >= 0 &&
            activeIndex < timeline.length &&
            ((timeline[activeIndex].isLine &&
                    timeline[activeIndex].line!.hasWordTimestamps) ||
                timeline[activeIndex].isSegment);
        _syncEnginePosition(effectivePosition, needsHighFreqInterp);

        return ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28.0)),
          child: Container(
            color: context.colors.backgroundPrimary,
            child: Column(
              children: [
                // Top drag pill
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    margin: EdgeInsets.only(top: 10.0, bottom: 4.0),
                    decoration: BoxDecoration(
                      color: context.colors.borderSubtle,
                      borderRadius: BorderRadius.circular(2.0),
                    ),
                  ),
                ),

                // Header
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppSpacing.marginMobile,
                    vertical: AppSpacing.xs,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'LYRICS',
                        style: AppTypography.labelSmall.copyWith(
                          fontWeight: FontWeight.bold,
                          letterSpacing: 2.0,
                          color: context.colors.textSecondary,
                        ),
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isSynced)
                            TextButton.icon(
                              onPressed: () {
                                setState(() {
                                  _showOffsetControls = !_showOffsetControls;
                                });
                              },
                              icon: Icon(
                                Icons.tune_rounded,
                                size: 15,
                                color: lyricsOffset != Duration.zero ||
                                        lyricsData.needsSyncReview
                                    ? context.colors.accentCobalt
                                    : context.colors.textSecondary,
                              ),
                              label: Text(
                                lyricsOffset != Duration.zero
                                    ? _formatOffset(lyricsOffset)
                                    : 'Sync',
                                style: AppTypography.labelSmall.copyWith(
                                  color: lyricsOffset != Duration.zero ||
                                          lyricsData.needsSyncReview
                                      ? context.colors.accentCobalt
                                      : context.colors.textSecondary,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8.0),
                              ),
                            ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            color: context.colors.textPrimary,
                            onPressed: widget.onClose,
                            splashRadius: 20.0,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Subtle duration-mismatch review badge (never fabricates offset)
                if (isSynced && lyricsData.needsSyncReview)
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: context.colors.accentSubtleBg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.schedule_rounded,
                            size: 13,
                            color: context.colors.accentTint,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            lyricsData.durationMismatch != null
                                ? 'Duration differs by ${lyricsData.durationMismatch!.inSeconds}s · tap Sync to adjust'
                                : 'Timing may differ · tap Sync to adjust',
                            style: AppTypography.labelSmall.copyWith(
                              color: context.colors.accentTint,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Compact manual offset adjustment bar (positive = lyrics later)
                if (isSynced && _showOffsetControls)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 6),
                      decoration: BoxDecoration(
                        color: context.colors.surfaceInput,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: context.colors.borderLight),
                      ),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _offsetBtn(
                              context,
                              label: '-0.5s',
                              onTap: () => ref
                                  .read(lyricsOffsetProvider(offsetKey).notifier)
                                  .adjustBy(const Duration(milliseconds: -500)),
                            ),
                            _offsetBtn(
                              context,
                              label: '-0.1s',
                              onTap: () => ref
                                  .read(lyricsOffsetProvider(offsetKey).notifier)
                                  .adjustBy(const Duration(milliseconds: -100)),
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 8),
                              child: Text(
                                _formatOffset(lyricsOffset),
                                style: AppTypography.labelSmall.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: context.colors.textPrimary,
                                ),
                              ),
                            ),
                            _offsetBtn(
                              context,
                              label: '+0.1s',
                              onTap: () => ref
                                  .read(lyricsOffsetProvider(offsetKey).notifier)
                                  .adjustBy(const Duration(milliseconds: 100)),
                            ),
                            _offsetBtn(
                              context,
                              label: '+0.5s',
                              onTap: () => ref
                                  .read(lyricsOffsetProvider(offsetKey).notifier)
                                  .adjustBy(const Duration(milliseconds: 500)),
                            ),
                            if (lyricsOffset != Duration.zero)
                              TextButton(
                                onPressed: () => ref
                                    .read(
                                        lyricsOffsetProvider(offsetKey).notifier)
                                    .reset(),
                                style: TextButton.styleFrom(
                                  visualDensity: VisualDensity.compact,
                                  padding:
                                      const EdgeInsets.symmetric(horizontal: 8),
                                ),
                                child: const Text('Reset'),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),

                // Unsynchronized indicator badge if timing is unavailable
                if (!isSynced)
                  Padding(
                    padding: EdgeInsets.only(bottom: AppSpacing.xs),
                    child: Container(
                      padding:
                          EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color:
                            context.colors.textPrimary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.info_outline,
                            size: 13,
                            color: context.colors.textSecondary,
                          ),
                          SizedBox(width: 5),
                          Text(
                            'Unsynchronized lyrics',
                            style: AppTypography.labelSmall.copyWith(
                              color: context.colors.textSecondary,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Lyrics & Instrumental Timeline List View
                Expanded(
                  child: NotificationListener<UserScrollNotification>(
                    onNotification: (notification) {
                      if (notification.direction.name != 'idle') {
                        _lastUserScrollAt = DateTime.now();
                      }
                      return false;
                    },
                    child: ListView.builder(
                      controller: _scrollController,
                      cacheExtent: 4000.0,
                      padding: EdgeInsets.only(
                        top: 16.0,
                        bottom: MediaQuery.of(context).padding.bottom + 80.0,
                      ),
                      itemCount: timeline.length,
                      itemBuilder: (context, index) {
                        final entry = timeline[index];
                        final isActive = isSynced && index == activeIndex;
                        final itemKey =
                            _lineKeys.putIfAbsent(index, () => GlobalKey());

                        if (entry.isSegment) {
                          return _buildInstrumentalItem(
                            context,
                            key: itemKey,
                            segment: entry.segment!,
                            isActive: isActive,
                            isSynced: isSynced,
                          );
                        }

                        final line = entry.line!;
                        return GestureDetector(
                          key: itemKey,
                          behavior: HitTestBehavior.opaque,
                          onTap: isSynced
                              ? () {
                                  HapticFeedback.lightImpact();
                                  _lastUserScrollAt = null;
                                  final targetPos = line.time + lyricsOffset;
                                  ref
                                      .read(playerControllerProvider.notifier)
                                      .seek(targetPos.isNegative
                                          ? Duration.zero
                                          : targetPos);
                                }
                              : null,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: 52.0),
                            alignment: Alignment.center,
                            margin: const EdgeInsets.symmetric(
                              horizontal: 20.0,
                              vertical: 3.0,
                            ),
                            padding: EdgeInsets.symmetric(
                              horizontal: 16.0,
                              vertical: isActive ? 14.0 : 10.0,
                            ),
                            child: isActive &&
                                    isSynced &&
                                    line.hasWordTimestamps
                                ? ValueListenableBuilder<Duration>(
                                    valueListenable: _interpolatedPos,
                                    builder: (context, pos, _) {
                                      return _buildWordHighlightedLine(
                                        context,
                                        line: line,
                                        position: pos,
                                      );
                                    },
                                  )
                                : AnimatedDefaultTextStyle(
                                    duration: const Duration(milliseconds: 220),
                                    style: isSynced
                                        ? (isActive
                                            ? AppTypography.headlineMedium
                                                .copyWith(
                                                color:
                                                    context.colors.accentCobalt,
                                                fontWeight: FontWeight.bold,
                                                height: 1.45,
                                              )
                                            : AppTypography.bodyLarge.copyWith(
                                                color: context
                                                    .colors.textPrimary
                                                    .withValues(alpha: 0.40),
                                                fontWeight: FontWeight.w500,
                                                height: 1.4,
                                              ))
                                        : AppTypography.bodyLarge.copyWith(
                                            color: context.colors.textPrimary
                                                .withValues(alpha: 0.85),
                                            fontWeight: FontWeight.w500,
                                            height: 1.4,
                                          ),
                                    textAlign: TextAlign.center,
                                    child: Text(
                                      line.text,
                                      textAlign: TextAlign.center,
                                      softWrap: true,
                                    ),
                                  ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
      loading: () => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28.0),
          child: Container(
            width: double.infinity,
            constraints: const BoxConstraints(maxWidth: 360),
            decoration: BoxDecoration(
              color: const Color(0xFF1A1B20),
              borderRadius: BorderRadius.circular(24.0),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.12),
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.40),
                  blurRadius: 32,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            padding:
                const EdgeInsets.symmetric(horizontal: 24.0, vertical: 28.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 32,
                  height: 32,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    valueColor:
                        AlwaysStoppedAnimation<Color>(Color(0xFFE5C396)),
                  ),
                ),
                const SizedBox(height: 18.0),
                Text(
                  'Searching lyrics...',
                  style: GoogleFonts.geist(
                    fontSize: 15.0,
                    fontWeight: FontWeight.w500,
                    color: const Color(0xFFF6F6F4),
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
      error: (err, _) => _buildErrorState(err),
    );
  }

  Widget _buildEmptyState(String message) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28.0),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 360),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1B20),
            borderRadius: BorderRadius.circular(24.0),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.12),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.40),
                blurRadius: 32,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 28.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Champagne accent icon container
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: const Color(0xFFE5C396).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFFE5C396).withValues(alpha: 0.30),
                    width: 1.0,
                  ),
                ),
                child: const Icon(
                  Icons.lyrics_outlined,
                  size: 28.0,
                  color: Color(0xFFE5C396),
                ),
              ),
              const SizedBox(height: 18.0),
              // Heading
              Text(
                'No lyrics available for this song',
                style: GoogleFonts.geist(
                  fontSize: 17.0,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFF6F6F4),
                  letterSpacing: -0.2,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8.0),
              // Description
              Text(
                'We checked multiple title variants and providers.',
                style: GoogleFonts.geist(
                  fontSize: 13.0,
                  fontWeight: FontWeight.w400,
                  color: const Color(0xFFA1A1AA),
                  height: 1.4,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24.0),
              // Back to Player button
              SizedBox(
                width: double.infinity,
                height: 44,
                child: FilledButton(
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    widget.onClose();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF272930),
                    foregroundColor: const Color(0xFFF6F6F4),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14.0),
                      side: BorderSide(
                        color: Colors.white.withValues(alpha: 0.10),
                        width: 1.0,
                      ),
                    ),
                    elevation: 0,
                  ),
                  child: Text(
                    'Back to Player',
                    style: GoogleFonts.geist(
                      fontSize: 14.0,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFFF6F6F4),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorState(Object err) {
    final isNetwork = err.toString().toLowerCase().contains('socket') ||
        err.toString().toLowerCase().contains('connect') ||
        err.toString().toLowerCase().contains('timeout') ||
        err.toString().toLowerCase().contains('network');

    final title = isNetwork
        ? 'Network Connection Issue'
        : 'Lyrics Service Temporarily Unavailable';
    final subtitle = isNetwork
        ? 'Please check your internet connection and try again.'
        : 'Could not connect to the lyrics service right now.';

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28.0),
        child: Container(
          width: double.infinity,
          constraints: const BoxConstraints(maxWidth: 360),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1B20),
            borderRadius: BorderRadius.circular(24.0),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.12),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.40),
                blurRadius: 32,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 28.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  color: const Color(0xFFE5C396).withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: const Color(0xFFE5C396).withValues(alpha: 0.30),
                    width: 1.0,
                  ),
                ),
                child: Icon(
                  isNetwork
                      ? Icons.wifi_off_outlined
                      : Icons.cloud_off_outlined,
                  size: 28.0,
                  color: const Color(0xFFE5C396),
                ),
              ),
              const SizedBox(height: 18.0),
              Text(
                title,
                style: GoogleFonts.geist(
                  fontSize: 17.0,
                  fontWeight: FontWeight.w600,
                  color: const Color(0xFFF6F6F4),
                  letterSpacing: -0.2,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 8.0),
              Text(
                subtitle,
                style: GoogleFonts.geist(
                  fontSize: 13.0,
                  fontWeight: FontWeight.w400,
                  color: const Color(0xFFA1A1AA),
                  height: 1.4,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24.0),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: OutlinedButton(
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          final active =
                              ref.read(playerControllerProvider).currentTrack ??
                                  widget.track;
                          ref.invalidate(lyricsProvider(active));
                        },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFF6F6F4),
                          side: BorderSide(
                            color: Colors.white.withValues(alpha: 0.15),
                            width: 1.0,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14.0),
                          ),
                        ),
                        child: Text(
                          'Retry',
                          style: GoogleFonts.geist(
                            fontSize: 14.0,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFFF6F6F4),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12.0),
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: FilledButton(
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          widget.onClose();
                        },
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFF272930),
                          foregroundColor: const Color(0xFFF6F6F4),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14.0),
                            side: BorderSide(
                              color: Colors.white.withValues(alpha: 0.10),
                              width: 1.0,
                            ),
                          ),
                          elevation: 0,
                        ),
                        child: Text(
                          'Back to Player',
                          style: GoogleFonts.geist(
                            fontSize: 14.0,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFFF6F6F4),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWordHighlightedLine(
    BuildContext context, {
    required LyricLine line,
    required Duration position,
  }) {
    final c = context.colors;
    final activeStyle = AppTypography.headlineMedium.copyWith(
      color: c.accentCobalt,
      fontWeight: FontWeight.bold,
      height: 1.45,
    );
    final upcomingStyle = AppTypography.headlineMedium.copyWith(
      color: c.textPrimary.withValues(alpha: 0.45),
      fontWeight: FontWeight.w600,
      height: 1.45,
    );

    final spans = <TextSpan>[];
    for (int i = 0; i < line.words.length; i++) {
      final w = line.words[i];
      final isSung = position >= w.startTime;
      spans.add(
        TextSpan(
          text: i == 0 ? w.text : ' ${w.text}',
          style: isSung ? activeStyle : upcomingStyle,
        ),
      );
    }

    return RichText(
      textAlign: TextAlign.center,
      text: TextSpan(children: spans),
    );
  }

  Widget _buildInstrumentalItem(
    BuildContext context, {
    required GlobalKey key,
    required InstrumentalSegment segment,
    required bool isActive,
    required bool isSynced,
  }) {
    final c = context.colors;
    final isLowConf = segment.confidence == SyncConfidence.low;
    return GestureDetector(
      key: key,
      behavior: HitTestBehavior.opaque,
      onTap: isSynced
          ? () {
              HapticFeedback.lightImpact();
              _lastUserScrollAt = null;
              ref
                  .read(playerControllerProvider.notifier)
                  .seek(segment.startTime);
            }
          : null,
      child: Semantics(
        label: segment.displayLabel,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14.0),
          child: Center(
            child: ValueListenableBuilder<Duration>(
              valueListenable: _interpolatedPos,
              builder: (context, pos, _) {
                final progress = (isActive && segment.duration > Duration.zero)
                    ? ((pos - segment.startTime).inMilliseconds /
                            segment.duration.inMilliseconds)
                        .clamp(0.0, 1.0)
                    : 0.0;
                final baseAlpha = isLowConf ? 0.35 : 0.5;
                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (int i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(width: 8.0),
                      Builder(builder: (_) {
                        final lit = isActive && progress >= (i / 3.0);
                        return AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          width: isActive ? (lit ? 9.0 : 7.0) : 6.0,
                          height: isActive ? (lit ? 9.0 : 7.0) : 6.0,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isActive
                                ? (lit
                                    ? c.accentCobalt
                                    : c.accentCobalt.withValues(alpha: 0.30))
                                : c.textSecondary.withValues(alpha: baseAlpha),
                          ),
                        );
                      }),
                    ],
                    const SizedBox(width: 8.0),
                    Icon(
                      Icons.music_note_rounded,
                      size: isActive ? 17.0 : 15.0,
                      color: isActive
                          ? c.accentCobalt
                          : c.textSecondary.withValues(alpha: baseAlpha),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _offsetBtn(
    BuildContext context, {
    required String label,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          minimumSize: const Size(44, 30),
          side: BorderSide(color: context.colors.borderSubtle),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
        ),
        child: Text(
          label,
          style: AppTypography.labelSmall.copyWith(
            color: context.colors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}
