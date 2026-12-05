import 'dart:math' as math;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import '../../app/theme/app_colors.dart';

/// Reusable Nordic Cobalt Waveform Widget.
///
/// Renders vertical amplitude bars representing audio playback.
/// Supports smooth playback progress coloring, interactive tap/drag scrubbing,
/// and subtle live oscillation when audio is playing.
class WaveformWidget extends StatefulWidget {
  /// Generates a deterministic per-track amplitude bar curve so every recording
  /// renders a distinct waveform silhouette across switches without extra I/O.
  static List<double> heightsForTrack(
    String? trackId, {
    String? title,
    String? artist,
    int count = 48,
  }) {
    final seedInput =
        '${trackId ?? ''}|${(title ?? '').trim().toLowerCase()}|${(artist ?? '').trim().toLowerCase()}';
    if (seedInput == '||') {
      return _WaveformWidgetState._defaultHeights;
    }
    var hash = 0x811c9dc5;
    for (var i = 0; i < seedInput.length; i++) {
      hash ^= seedInput.codeUnitAt(i);
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    final rng = math.Random(hash);
    final phaseA = rng.nextDouble() * math.pi * 2;
    final phaseB = rng.nextDouble() * math.pi * 2;
    final freqA = 0.22 + rng.nextDouble() * 0.16;
    final freqB = 0.55 + rng.nextDouble() * 0.25;

    return List<double>.generate(count, (i) {
      final env = math.sin((i / math.max(1, count - 1)) * math.pi);
      final wave = 0.5 +
          0.28 * math.sin(i * freqA + phaseA) +
          0.22 * math.cos(i * freqB + phaseB);
      final jitter = (rng.nextDouble() - 0.5) * 0.24;
      final norm = ((wave * (0.55 + 0.45 * env)) + jitter).clamp(0.08, 1.0);
      return 8.0 + norm * 58.0;
    });
  }
  /// Whether audio is actively playing.
  final bool isPlaying;

  /// Playback progress fraction from 0.0 to 1.0 (used as fallback when
  /// [position] and [duration] are not provided).
  final double activeProgress;

  /// Actual audio player position, used to anchor smooth interpolation.
  final Duration? position;

  /// Actual audio track duration, used to compute progress from [position].
  final Duration? duration;

  /// Whether the player is currently buffering (freezes progress interpolation).
  final bool isBuffering;

  /// Unique track identifier to reset drag/interpolation state on track change.
  final String? trackKey;

  /// Callback when user taps or drags across the waveform to seek.
  final ValueChanged<double>? onScrub;

  /// Active track / played region color. Defaults to [AppColors.electricCobalt].
  final Color? activeColor;

  /// Inactive track / unplayed region color. Defaults to [AppColors.paleConcrete].
  final Color? inactiveColor;

  /// Total height of the waveform. Defaults to 40.0.
  final double height;

  /// Number of vertical amplitude bars to render. Defaults to 46.
  final int barCount;

  /// Custom bar heights sequence if provided.
  final List<double>? customHeights;

  const WaveformWidget({
    super.key,
    required this.isPlaying,
    required this.activeProgress,
    this.position,
    this.duration,
    this.isBuffering = false,
    this.trackKey,
    this.onScrub,
    this.activeColor,
    this.inactiveColor,
    this.height = 40.0,
    this.barCount = 46,
    this.customHeights,
  });

  @override
  State<WaveformWidget> createState() => _WaveformWidgetState();
}

class _WaveformWidgetState extends State<WaveformWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController;
  late final ValueNotifier<double> _progressNotifier;
  late final Listenable _repaintListenable;
  final Stopwatch _stopwatch = Stopwatch();
  double? _dragFraction;

  @visibleForTesting
  AnimationController get animationController => _animationController;

  // Curated deterministic 48-bar amplitude curve matching the Nordic Cobalt Now Playing reference
  static const List<double> _defaultHeights = [
    10.0, 14.0, 18.0, 12.0, 24.0, 32.0, 28.0, 40.0,
    48.0, 36.0, 22.0, 38.0, 52.0, 60.0, 44.0, 30.0,
    50.0, 64.0, 42.0, 26.0, 38.0, 48.0, 56.0, 34.0,
    22.0, 42.0, 58.0, 68.0, 52.0, 38.0, 24.0, 36.0,
    44.0, 30.0, 18.0, 28.0, 36.0, 24.0, 16.0, 22.0,
    18.0, 14.0, 20.0, 16.0, 12.0, 10.0, 8.0, 6.0,
  ];

  bool get _shouldAnimate =>
      widget.isPlaying &&
      !widget.isBuffering &&
      _dragFraction == null;

  bool get _shouldInterpolateProgress =>
      _shouldAnimate && (widget.duration?.inMilliseconds ?? 0) > 0;

  double _computeAnchoredProgress() {
    if (_dragFraction != null) {
      return _dragFraction!.clamp(0.0, 1.0);
    }
    final durationMs = widget.duration?.inMilliseconds ?? 0;
    final pos = widget.position;
    if (durationMs > 0 && pos != null) {
      final elapsedMs =
          _shouldInterpolateProgress ? _stopwatch.elapsedMilliseconds : 0;
      return ((pos.inMilliseconds + elapsedMs) / durationMs).clamp(0.0, 1.0);
    }
    return widget.activeProgress.clamp(0.0, 1.0);
  }

  void _onTick() {
    _progressNotifier.value = _computeAnchoredProgress();
  }

  void _syncTicker() {
    if (_shouldInterpolateProgress) {
      if (!_stopwatch.isRunning) {
        _stopwatch.start();
      }
    } else {
      if (_stopwatch.isRunning) {
        _stopwatch.stop();
      }
    }

    if (_shouldAnimate) {
      if (!_animationController.isAnimating) {
        _animationController.repeat();
      }
    } else {
      if (_animationController.isAnimating) {
        _animationController.stop();
      }
    }
    _progressNotifier.value = _computeAnchoredProgress();
  }

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..addListener(_onTick);
    _progressNotifier = ValueNotifier<double>(_computeAnchoredProgress());
    _repaintListenable =
        Listenable.merge([_progressNotifier, _animationController]);
    _syncTicker();
  }

  @override
  void didUpdateWidget(WaveformWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trackKey != oldWidget.trackKey) {
      _dragFraction = null;
      _stopwatch.reset();
    } else if (widget.position != oldWidget.position ||
        widget.duration != oldWidget.duration) {
      _stopwatch.reset();
    }
    _syncTicker();
  }

  @override
  void dispose() {
    _stopwatch.stop();
    _animationController.removeListener(_onTick);
    _animationController.dispose();
    _progressNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorActive = widget.activeColor ?? AppColors.electricCobalt;
    final colorInactive = widget.inactiveColor ?? AppColors.paleConcrete;
    final heights = widget.customHeights ?? _defaultHeights;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (details) =>
              _handleDrag(width, details.localPosition.dx),
          onHorizontalDragUpdate: (details) =>
              _handleDrag(width, details.localPosition.dx),
          onHorizontalDragEnd: (_) => _commitDrag(),
          onHorizontalDragCancel: _cancelDrag,
          onTapDown: (details) => _handleTap(width, details.localPosition.dx),
          child: RepaintBoundary(
            child: CustomPaint(
              size: Size(width, widget.height),
              painter: _WaveformPainter(
                repaintListenable: _repaintListenable,
                progressListenable: _progressNotifier,
                phaseListenable: _animationController,
                isAnimating: _shouldAnimate,
                baseHeights: heights,
                activeColor: colorActive,
                inactiveColor: colorInactive,
                targetBarCount: widget.barCount,
              ),
            ),
          ),
        );
      },
    );
  }

  void _handleDrag(double width, double localX) {
    if (widget.onScrub == null || width <= 0) return;
    final fraction = (localX / width).clamp(0.0, 1.0);
    _dragFraction = fraction;
    _syncTicker();
    widget.onScrub!(fraction);
  }

  void _commitDrag() {
    if (_dragFraction == null) return;
    _dragFraction = null;
    _stopwatch.reset();
    _syncTicker();
  }

  void _cancelDrag() {
    if (_dragFraction == null) return;
    _dragFraction = null;
    _syncTicker();
  }

  void _handleTap(double width, double localX) {
    if (widget.onScrub == null || width <= 0) return;
    final fraction = (localX / width).clamp(0.0, 1.0);
    _stopwatch.reset();
    _progressNotifier.value = fraction;
    widget.onScrub!(fraction);
  }
}

class _WaveformPainter extends CustomPainter {
  final ValueNotifier<double> progressListenable;
  final Animation<double> phaseListenable;
  final bool isAnimating;
  final List<double> baseHeights;
  final Color activeColor;
  final Color inactiveColor;
  final int targetBarCount;

  _WaveformPainter({
    required Listenable repaintListenable,
    required this.progressListenable,
    required this.phaseListenable,
    required this.isAnimating,
    required this.baseHeights,
    required this.activeColor,
    required this.inactiveColor,
    required this.targetBarCount,
  }) : super(repaint: repaintListenable);

  @override
  void paint(Canvas canvas, Size size) {
    final int count = targetBarCount.clamp(12, 64);
    if (count <= 0 || size.width <= 0) return;

    final double effectiveWidth = size.width;
    final double slotWidth = effectiveWidth / count;
    final double barWidth = (slotWidth * 0.50).clamp(2.0, 5.0);
    final double gap =
        (effectiveWidth - (count * barWidth)) / math.max(1, count - 1);
    final Radius cornerRadius = Radius.circular(barWidth / 2.0);

    // Max reference height in list is ~68
    final double scale = (size.height / 68.0).clamp(0.2, 1.2);

    final Paint activePaint = Paint()
      ..style = PaintingStyle.fill
      ..color = activeColor;
    final Paint inactivePaint = Paint()
      ..style = PaintingStyle.fill
      ..color = inactiveColor;

    final double progress = progressListenable.value.clamp(0.0, 1.0);
    final double progressX = progress * effectiveWidth;
    final double phaseAngle = phaseListenable.value * math.pi * 2.0;

    for (int i = 0; i < count; i++) {
      final double left = i * (barWidth + gap);
      final double barCenter = left + barWidth / 2.0;

      double rawBase = baseHeights[i % baseHeights.length];
      if (isAnimating) {
        final double distNorm =
            ((barCenter - progressX).abs() / math.max(1.0, effectiveWidth))
                .clamp(0.0, 1.0);
        final double playheadBoost = 1.0 + 0.55 * (1.0 - distNorm * 2.5).clamp(0.0, 1.0);
        final double wave = 0.65 * math.sin(phaseAngle + i * 0.72) +
            0.35 * math.cos(phaseAngle * 2.0 - i * 0.45);
        rawBase *= 1.0 + wave * 0.16 * playheadBoost;
      }

      final double height = (rawBase * scale).clamp(3.0, size.height);
      final double top = (size.height - height) / 2.0;
      final RRect barRRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, barWidth, height),
        cornerRadius,
      );

      if (progress <= 0.0 || progressX <= left) {
        canvas.drawRRect(barRRect, inactivePaint);
      } else if (progressX >= left + barWidth) {
        canvas.drawRRect(barRRect, activePaint);
      } else {
        // Sub-bar smooth sweep: paint inactive bar, then clip active fill up to progressX.
        canvas.drawRRect(barRRect, inactivePaint);
        canvas.save();
        canvas.clipRect(Rect.fromLTWH(left, 0.0, progressX - left, size.height));
        canvas.drawRRect(barRRect, activePaint);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(_WaveformPainter oldDelegate) {
    return oldDelegate.progressListenable != progressListenable ||
        oldDelegate.phaseListenable != phaseListenable ||
        oldDelegate.isAnimating != isAnimating ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor ||
        oldDelegate.targetBarCount != targetBarCount ||
        !listEquals(oldDelegate.baseHeights, baseHeights);
  }
}
