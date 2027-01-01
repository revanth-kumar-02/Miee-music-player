import 'dart:async';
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
  /// Default minimum bar height ratio relative to total waveform height.
  /// Prevents bars from collapsing into nearly invisible dots while keeping
  /// clear musical contrast between quiet sections and peaks.
  static const double defaultMinBarRatio = 0.24;

  /// Default maximum bar height ratio relative to total waveform height.
  /// Leaves slight vertical headroom to avoid visual clipping.
  static const double defaultMaxBarRatio = 0.96;

  /// Reference peak unit used by [_WaveformPainter] when scaling bar heights.
  static const double referenceMaxHeight = 68.0;

  /// Normalizes an arbitrary amplitude/height sequence into a visually balanced
  /// full-width bar distribution scaled to `[minRatio, maxRatio] * referenceMaxHeight`.
  ///
  /// - Resamples smoothly when input length differs from [targetCount].
  /// - Applies a gentle 3-tap kernel (`[0.2, 0.6, 0.2]`) to reduce harsh
  ///   adjacent-bar spikes while preserving recognizable peaks.
  /// - Uses mild power compression (`pow(x, 0.72)`) so quiet sections remain
  ///   clearly visible without flattening loud peaks into a uniform equalizer.
  static List<double> normalizeHeights(
    List<double> rawHeights, {
    int? targetCount,
    double minRatio = defaultMinBarRatio,
    double maxRatio = defaultMaxBarRatio,
    int smoothingPasses = 1,
    double compressionExponent = 0.72,
  }) {
    final safeMin = minRatio.clamp(0.10, 0.50);
    final safeMax = maxRatio.clamp(safeMin + 0.15, 1.0);
    final count = (targetCount ?? rawHeights.length).clamp(1, 256);

    if (rawHeights.isEmpty) {
      return _resampleHeights(_WaveformWidgetState._defaultHeights, count);
    }

    // 1. Clean non-finite / negative values and resample to targetCount.
    final cleaned = rawHeights
        .map((v) => v.isFinite && v > 0 ? v : 0.0)
        .toList(growable: false);
    var values = _resampleHeights(cleaned, count);

    // 2. Gentle adjacent-bar smoothing while preserving endpoint character.
    for (var pass = 0; pass < smoothingPasses; pass++) {
      if (values.length < 3) break;
      final smoothed = List<double>.filled(values.length, 0.0);
      smoothed[0] = 0.75 * values[0] + 0.25 * values[1];
      smoothed[values.length - 1] =
          0.75 * values[values.length - 1] + 0.25 * values[values.length - 2];
      for (var i = 1; i < values.length - 1; i++) {
        smoothed[i] =
            0.20 * values[i - 1] + 0.60 * values[i] + 0.20 * values[i + 1];
      }
      values = smoothed;
    }

    // 3. Min-max normalize with mild power compression.
    double minVal = values.first;
    double maxVal = values.first;
    for (final v in values) {
      if (v < minVal) minVal = v;
      if (v > maxVal) maxVal = v;
    }
    final range = maxVal - minVal;

    return List<double>.generate(values.length, (i) {
      final double norm;
      if (range <= 1e-6) {
        norm = 0.5;
      } else {
        final linear = ((values[i] - minVal) / range).clamp(0.0, 1.0);
        norm = math.pow(linear, compressionExponent).toDouble();
      }
      final ratio = safeMin + norm * (safeMax - safeMin);
      return ratio * referenceMaxHeight;
    });
  }

  static List<double> _resampleHeights(List<double> input, int targetCount) {
    if (input.length == targetCount) return List<double>.from(input);
    if (input.length == 1) return List<double>.filled(targetCount, input.first);
    if (targetCount == 1) return [input.first];

    return List<double>.generate(targetCount, (i) {
      final pos = (i / (targetCount - 1)) * (input.length - 1);
      final lo = pos.floor();
      final hi = math.min(lo + 1, input.length - 1);
      final t = pos - lo;
      return input[lo] * (1.0 - t) + input[hi] * t;
    });
  }

  /// Generates a deterministic, visually balanced per-track **synthetic**
  /// waveform silhouette across the full bar width without extra I/O.
  ///
  /// Note: This is a deterministic visual representation derived from track
  /// metadata (not real-time decoded PCM audio amplitude).
  static List<double> heightsForTrack(
    String? trackId, {
    String? title,
    String? artist,
    int count = 48,
  }) {
    final seedInput =
        '${trackId ?? ''}|${(title ?? '').trim().toLowerCase()}|${(artist ?? '').trim().toLowerCase()}';
    if (seedInput == '||') {
      return normalizeHeights(
        _WaveformWidgetState._defaultHeights,
        targetCount: count,
      );
    }
    var hash = 0x811c9dc5;
    for (var i = 0; i < seedInput.length; i++) {
      hash ^= seedInput.codeUnitAt(i);
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    final rng = math.Random(hash);
    final phaseA = rng.nextDouble() * math.pi * 2;
    final phaseB = rng.nextDouble() * math.pi * 2;
    final phaseC = rng.nextDouble() * math.pi * 2;
    final freqA = 0.24 + rng.nextDouble() * 0.14;
    final freqB = 0.52 + rng.nextDouble() * 0.20;
    final freqC = 0.85 + rng.nextDouble() * 0.30;

    final raw = List<double>.generate(count, (i) {
      final u = i / math.max(1, count - 1);
      // Gentle multi-section contour keeps both ends full and lively instead
      // of collapsing into a bell-curve taper.
      final sectionContour = 0.82 + 0.18 * math.sin(u * math.pi * 2.0 + phaseC);
      final wave = 0.50 +
          0.26 * math.sin(i * freqA + phaseA) +
          0.16 * math.cos(i * freqB + phaseB) +
          0.10 * math.sin(i * freqC - phaseA * 0.5);
      final texture = (rng.nextDouble() - 0.5) * 0.14;
      return (wave * sectionContour + texture).clamp(0.12, 1.0);
    });

    return normalizeHeights(raw, targetCount: count);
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
  /// Restrained oscillation cycle matching mobile Now Playing expectation.
  static const Duration _kWavePeriod = Duration(milliseconds: 2400);

  /// Validated against `just_audio`'s `createPositionStream(maxPeriod: 200ms)`
  /// plus frame-dispatch headroom so interpolation bridges normal ticks at
  /// 60fps without drifting ahead on stalls or buffering.
  static const int _kMaxInterpolationMs = 240;

  /// Smooths minor backward jitter from audio-pipeline latency without masking
  /// genuine backward seeks or track/loop restarts to 0:00.
  static const int _kJitterBackwardToleranceMs = 280;

  /// Failsafe hold window for tap/drag seek progress before falling back to
  /// engine position if a seek is clamped or rejected.
  static const Duration _kPendingSeekTimeout = Duration(milliseconds: 650);

  late final AnimationController _animationController;
  late final ValueNotifier<double> _progressNotifier;
  late final Listenable _repaintListenable;
  Duration? _interpolationAnchorElapsed;
  double? _dragFraction;
  double? _pendingSeekFraction;
  Timer? _pendingSeekTimer;
  double? _lastInterpolatedMs;

  @visibleForTesting
  AnimationController get animationController => _animationController;

  @visibleForTesting
  ValueNotifier<double> get progressNotifier => _progressNotifier;

  // Balanced deterministic 48-bar fallback silhouette (no end collapse).
  static const List<double> _defaultHeights = [
    24.0,
    32.0,
    44.0,
    30.0,
    40.0,
    54.0,
    46.0,
    34.0,
    48.0,
    58.0,
    42.0,
    30.0,
    46.0,
    60.0,
    52.0,
    38.0,
    28.0,
    44.0,
    62.0,
    50.0,
    36.0,
    48.0,
    56.0,
    40.0,
    30.0,
    42.0,
    58.0,
    64.0,
    48.0,
    34.0,
    46.0,
    54.0,
    40.0,
    28.0,
    42.0,
    56.0,
    48.0,
    36.0,
    50.0,
    60.0,
    44.0,
    32.0,
    46.0,
    52.0,
    38.0,
    30.0,
    36.0,
    28.0,
  ];

  bool get _hasValidDuration =>
      widget.duration == null || widget.duration! > Duration.zero;

  bool get _shouldAnimate =>
      widget.isPlaying &&
      !widget.isBuffering &&
      _hasValidDuration &&
      _dragFraction == null;

  bool get _shouldInterpolateProgress =>
      _shouldAnimate &&
      _pendingSeekFraction == null &&
      (widget.duration?.inMilliseconds ?? 0) > 0 &&
      widget.position != null;

  void _clearPendingSeek() {
    _pendingSeekTimer?.cancel();
    _pendingSeekTimer = null;
    _pendingSeekFraction = null;
  }

  void _resetInterpolationAnchor() {
    _interpolationAnchorElapsed = _shouldInterpolateProgress
        ? (_animationController.lastElapsedDuration ?? Duration.zero)
        : null;
  }

  int _currentInterpolatedElapsedMs() {
    final current = _animationController.lastElapsedDuration;
    if (!_shouldInterpolateProgress || current == null) {
      return 0;
    }
    final anchor = _interpolationAnchorElapsed ?? Duration.zero;
    if (current < anchor) {
      _interpolationAnchorElapsed = Duration.zero;
      return current.inMilliseconds.clamp(0, _kMaxInterpolationMs);
    }
    return (current - anchor).inMilliseconds.clamp(0, _kMaxInterpolationMs);
  }

  void _armPendingSeek(double fraction) {
    _pendingSeekFraction = fraction.clamp(0.0, 1.0);
    _pendingSeekTimer?.cancel();
    _pendingSeekTimer = Timer(_kPendingSeekTimeout, () {
      if (!mounted) return;
      _pendingSeekFraction = null;
      _pendingSeekTimer = null;
      _lastInterpolatedMs = null;
      _resetInterpolationAnchor();
      _syncTicker();
    });
  }

  double _computeAnchoredProgress() {
    if (_dragFraction != null) {
      return _dragFraction!.clamp(0.0, 1.0);
    }
    if (_pendingSeekFraction != null) {
      return _pendingSeekFraction!.clamp(0.0, 1.0);
    }
    final duration = widget.duration;
    if (duration != null) {
      final durationMs = duration.inMilliseconds;
      if (durationMs <= 0) {
        return 0.0;
      }
      final pos = widget.position;
      if (pos != null) {
        final double baseMs = pos.inMilliseconds.toDouble();
        if (_shouldInterpolateProgress) {
          final int elapsedMs = _currentInterpolatedElapsedMs();
          double targetMs = baseMs + elapsedMs;
          if (_lastInterpolatedMs != null &&
              targetMs < _lastInterpolatedMs! &&
              (_lastInterpolatedMs! - targetMs) <=
                  _kJitterBackwardToleranceMs) {
            targetMs = _lastInterpolatedMs!;
          }
          final clampedMs = targetMs.clamp(0.0, durationMs.toDouble());
          _lastInterpolatedMs = clampedMs;
          return (clampedMs / durationMs).clamp(0.0, 1.0);
        }
        return (baseMs / durationMs).clamp(0.0, 1.0);
      }
    }
    return widget.activeProgress.clamp(0.0, 1.0);
  }

  void _onTick() {
    _progressNotifier.value = _computeAnchoredProgress();
  }

  void _syncTicker() {
    if (_shouldAnimate) {
      if (!_animationController.isAnimating) {
        _interpolationAnchorElapsed =
            _shouldInterpolateProgress ? Duration.zero : null;
        _animationController.repeat();
      }
    } else {
      if (_animationController.isAnimating) {
        _animationController.stop();
      }
      _interpolationAnchorElapsed = null;
    }
    _progressNotifier.value = _computeAnchoredProgress();
  }

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: _kWavePeriod,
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
      _clearPendingSeek();
      _lastInterpolatedMs = null;
      _interpolationAnchorElapsed = null;
    } else if (widget.position != oldWidget.position ||
        widget.duration != oldWidget.duration) {
      _resetInterpolationAnchor();

      final durMs = widget.duration?.inMilliseconds ?? 0;
      final pos = widget.position;
      if (_pendingSeekFraction != null && durMs > 0 && pos != null) {
        final actualFraction = (pos.inMilliseconds / durMs).clamp(0.0, 1.0);
        final targetMs = _pendingSeekFraction! * durMs;
        if ((actualFraction - _pendingSeekFraction!).abs() <= 0.05 ||
            (pos.inMilliseconds - targetMs).abs() <= 1500) {
          _clearPendingSeek();
          _lastInterpolatedMs = null;
        }
      } else if (pos != null && oldWidget.position != null) {
        final newMs = pos.inMilliseconds;
        final oldMs = oldWidget.position!.inMilliseconds;
        if (newMs == 0 ||
            newMs < oldMs - _kJitterBackwardToleranceMs ||
            (newMs - oldMs).abs() > 1000) {
          _lastInterpolatedMs = null;
        }
      }
    }

    if (!_shouldInterpolateProgress) {
      _interpolationAnchorElapsed = null;
      if (!widget.isPlaying || widget.isBuffering || !_hasValidDuration) {
        _lastInterpolatedMs = null;
      }
    }

    _syncTicker();
  }

  @override
  void dispose() {
    _pendingSeekTimer?.cancel();
    _animationController.removeListener(_onTick);
    _animationController.dispose();
    _progressNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final colorActive = widget.activeColor ?? c.accentCobalt;
    final colorInactive = widget.inactiveColor ??
        (context.isDarkMode ? c.borderSubtle : AppColors.paleConcrete);
    final heights = WaveformWidget.normalizeHeights(
      widget.customHeights ?? _defaultHeights,
      targetCount: widget.barCount,
    );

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
    _pendingSeekTimer?.cancel();
    _pendingSeekFraction = null;
    _dragFraction = fraction;
    _lastInterpolatedMs = null;
    _syncTicker();
    widget.onScrub!(fraction);
  }

  void _commitDrag() {
    final releasedFraction = _dragFraction;
    if (releasedFraction == null) return;
    _dragFraction = null;
    _lastInterpolatedMs = null;
    _resetInterpolationAnchor();
    _armPendingSeek(releasedFraction);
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
    _lastInterpolatedMs = null;
    _armPendingSeek(fraction);
    _resetInterpolationAnchor();
    _syncTicker();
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

    // Scale normalized bar units (`referenceMaxHeight = 68.0`) proportionally
    // with a guaranteed minimum visible bar height so bars never collapse.
    final double scale = size.height / WaveformWidget.referenceMaxHeight;
    final double minBarHeight =
        (size.height * WaveformWidget.defaultMinBarRatio)
            .clamp(4.0, size.height);
    final double maxBarHeight =
        (size.height * WaveformWidget.defaultMaxBarRatio)
            .clamp(minBarHeight, size.height);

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
        final double playheadAccent =
            1.0 + 0.14 * (1.0 - distNorm * 2.5).clamp(0.0, 1.0);
        final double wave = 0.75 * math.sin(phaseAngle + i * 0.55) +
            0.25 * math.cos(phaseAngle - i * 0.35);
        rawBase *= 1.0 + wave * 0.065 * playheadAccent;
      }

      final double height = (rawBase * scale).clamp(minBarHeight, maxBarHeight);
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
        canvas
            .clipRect(Rect.fromLTWH(left, 0.0, progressX - left, size.height));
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
