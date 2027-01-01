import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio/just_audio.dart';
import '../../shared/models/music_item.dart';
import '../../shared/models/track.dart';
import '../../features/media/domain/models.dart';
import '../../features/youtube/domain/youtube_model.dart';
import '../../features/youtube/domain/music_result_classifier.dart';
import '../../features/youtube/data/web_music_discovery_source.dart';
import '../../features/search/data/playback_source_resolver.dart';
import 'youtube_audio_service.dart';
import 'playback_diagnostics.dart';
import 'playback_experience_config.dart';
import 'playback_state.dart' show isSameTrackId;
import 'preloading/next_track_preloader.dart';
import 'preloading/preload_models.dart';
import '../../features/sleep_timer/domain/sleep_timer_state.dart';

/// Duration for fast-forward and rewind operations.
const _kSkipDuration = Duration(seconds: 10);

/// Maximum number of fresh-URL retries before treating a YouTube track as non-recoverable.
const _kMaxYouTubeRetries = 2;

/// [MieeAudioHandler] is the single audio engine for Miee.
///
/// Subclasses [BaseAudioHandler] from `audio_service` to:
/// - Provide a persistent foreground service with a media-style notification.
/// - Route system/Bluetooth/headset media button events.
/// - Expose the current [MediaItem] (title, artist, artwork) to the OS.
/// - Maintain audio focus via `audio_session`.
///
/// IMPORTANT: [PlayerController] must NOT call skipToNext/skipToPrevious on
/// [ProcessingState.completed] because this handler already does so in
/// [_onPlayerStateChanged]. Doing both causes a double-skip.
class MieeAudioHandler extends BaseAudioHandler with SeekHandler {
  final AudioPlayer _player;

  /// Current ordered queue of tracks.
  final List<MusicItem> _queue = [];
  int _currentIndex = -1;

  /// Canonical queue loop mode managed by the audio handler.
  ///
  /// Because [_player] holds one active media source at a time while [MieeAudioHandler]
  /// orchestrates queue progression, native [AudioPlayer.setLoopMode] only uses
  /// [LoopMode.one] (for seamless single-track repeat) or [LoopMode.off] (so
  /// ExoPlayer emits [ProcessingState.completed] for queue advance and [Repeat All]
  /// wrap-around across multi-track and single-track queues).
  LoopMode _loopMode = LoopMode.off;
  int _repeatSyncToken = 0;

  @visibleForTesting
  LoopMode get loopMode => _loopMode;

  /// Stable track ID of the audio source that is verified and currently loaded in [_player].
  /// Null if loading, in-flight, failed, or stopped.
  String? _loadedAudioTrackId;
  String? get loadedAudioTrackId => _loadedAudioTrackId;

  /// Remembers the last valid playback position across interruptions, stream refreshes,
  /// and app lifecycle transitions to prevent unwanted resets to 00:00.
  Duration _lastValidPosition = Duration.zero;
  Duration get lastValidPosition => _lastValidPosition;

  /// Remembers the last track ID loaded to distinguish same-track reload from new-track selection.
  String? _lastTrackId;
  String? get lastTrackId => _lastTrackId;

  /// Tracks whether the user explicitly initiated a pause/stop action.
  /// When false, mid-stream pauses are treated as unexpected stalls or errors,
  /// enabling seamless stream recovery without losing playback intent.
  bool _userExplicitlyPaused = false;
  bool get userExplicitlyPaused => _userExplicitlyPaused;

  /// Indicates whether a track source load or transition is actively underway.
  /// Prevents transient pause states from demoting the Android foreground service.
  bool _isLoadingTrack = false;
  bool get isLoadingTrack => _isLoadingTrack;

  /// Tracks whether an automatic stream recovery is actively in progress.
  /// Prevents redundant, overlapping recovery attempts across error and watchdog triggers.
  bool _isRecovering = false;
  bool get isRecovering => _isRecovering;

  /// Watchdog timer to detect silent stalls where ExoPlayer buffers indefinitely
  /// without throwing a fatal exception (e.g. half-open TCP connections, cellular handover).
  Timer? _bufferingWatchdogTimer;
  Duration? _bufferingStartPosition;
  String? _bufferingTrackId;
  int? _bufferingStartToken;
  static const Duration _kBufferingWatchdogTimeout = Duration(seconds: 12);

  /// Tracks whether playback was interrupted mid-stream by a transient system
  /// interruption (e.g. phone call). If the user explicitly pauses/stops the
  /// song, or if the song was already paused when an interruption occurred,
  /// this is ALWAYS false. This guarantees Miee NEVER resumes playback when
  /// external apps (like Instagram Reels, TikTok, YouTube, Twitter) lose or
  /// yield audio focus.
  bool _playInterrupted = false;

  @visibleForTesting
  bool get playInterrupted => _playInterrupted;

  @visibleForTesting
  void setLastValidPositionForTesting(Duration pos) {
    _lastValidPosition = pos;
  }

  @visibleForTesting
  void setQueueForTesting(List<MusicItem> tracks, {int currentIndex = 0}) {
    _queue.clear();
    _queue.addAll(tracks);
    _currentIndex = currentIndex;
  }

  @visibleForTesting
  int get activeLoadTokenForTesting => _activeLoadToken;

  @visibleForTesting
  int incrementActiveLoadTokenForTesting() => ++_activeLoadToken;

  @visibleForTesting
  bool get isRecoveringForTesting => _isRecovering;

  @visibleForTesting
  Timer? get bufferingWatchdogTimerForTesting => _bufferingWatchdogTimer;

  @visibleForTesting
  void startBufferingWatchdogForTesting() => _startBufferingWatchdog();

  @visibleForTesting
  void cancelBufferingWatchdogForTesting() => _cancelBufferingWatchdog();

  @visibleForTesting
  Future<void> triggerBufferingWatchdogForTesting() =>
      _onBufferingWatchdogFired();

  @visibleForTesting
  void setBufferingWatchdogDetailsForTesting({
    String? trackId,
    int? token,
    Duration? startPosition,
  }) {
    _bufferingTrackId = trackId;
    _bufferingStartToken = token;
    _bufferingStartPosition = startPosition;
  }

  @visibleForTesting
  AudioPlayer get playerForTesting => _player;

  @visibleForTesting
  int get maxYouTubeRetriesForTesting => _kMaxYouTubeRetries;

  /// Indicates whether this device is a listener in a shared listening room.
  /// When true, track completion NEVER autonomously advances playback
  /// via [skipToNext]. Instead, the listener waits for the host's authoritative
  /// room state update.
  bool _isRoomListener = false;
  bool get isRoomListener => _isRoomListener;

  void setRoomListener(bool value) {
    debugPrint('[AudioHandler] setRoomListener: $value');
    _isRoomListener = value;
  }

  /// Optional callback invoked when playback approaches the end of the queue
  /// to dynamically replenish upcoming tracks without interrupting playback.
  Future<void> Function()? onQueueApproachingEnd;

  /// Callback invoked when the handler resolves an alternate validated playback
  /// source video ID for a track while preserving its recording identity.
  void Function(String trackId, String resolvedVideoId)?
      onPlaybackSourceResolved;

  /// Rolling two-track audio preloader for upcoming queue items.
  final NextTrackPreloader _preloader;

  /// Canonical playback source resolver shared with PlayerController.
  final PlaybackSourceResolver _sourceResolver;

  /// Maps external catalog track IDs (e.g. `youtube_itunes_...`) to their resolved
  /// 11-character YouTube video ID for mid-stream error recovery and preload lookup.
  final Map<String, String> _resolvedVideoIdByTrackId = {};

  /// Exposes the preloader instance for diagnostics and testing.
  NextTrackPreloader get preloader => _preloader;

  /// Guards against concurrent [skipToNext] invocations (e.g. rapid taps or
  /// completion re-entrancy).
  bool _isSkippingNext = false;
  bool _isCompletionSkip = false;
  int _activeSkipToken = 0;
  int _lastHandledCompletionToken = -1;

  /// Tracks recent stream errors to debounce duplicate emissions across
  /// `errorStream`, `PlaybackEvent.errorCode`, and `playbackEventStream.onError`.
  String? _lastHandledErrorSignature;
  String? _lastHandledErrorTrackId;
  DateTime? _lastHandledErrorAt;
  static const Duration _kErrorDebounceWindow = Duration(seconds: 2);
  static const Duration _kCrossChannelCooldown = Duration(milliseconds: 500);

  static const Duration _kOverallPlaybackResolutionDeadline =
      Duration(seconds: 26);
  static const int _kMaxAlternateAttempts = 1;

  /// Monotonically increasing token to discard stale in-flight loads
  /// when a user rapidly selects a different song.
  int _activeLoadToken = 0;

  /// Currently owned YouTube stream resolution so superseded track loads
  /// release (and cancel, if unshared) their obsolete work cleanly.
  String? _activeResolvingVideoId;
  Object? _activeResolvingOwner;

  void _releaseActiveResolution({String? unlessVideoId}) {
    final prevId = _activeResolvingVideoId;
    final prevOwner = _activeResolvingOwner;
    if (prevId == null || prevOwner == null) return;
    if (unlessVideoId != null && prevId == unlessVideoId) return;
    _activeResolvingVideoId = null;
    _activeResolvingOwner = null;
    YouTubeAudioService().releaseResolution(prevId, owner: prevOwner);
  }

  @visibleForTesting
  bool get isSkippingNextForTesting => _isSkippingNext;

  /// Controller to stream playback errors to PlayerController.
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();
  final StreamController<PlayerState> _playerStateController =
      StreamController<PlayerState>.broadcast();
  Stream<String> get errorStream => _errorController.stream;

  // ── Sleep Timer Engine ─────────────────────────────────────────────────────
  Timer? _sleepTimer;
  Timer? _sleepTicker;
  DateTime? _sleepTargetEndTime;
  Duration? _sleepTotalDuration;
  bool _sleepStopAfterCurrentTrack = false;
  SleepTimerState _sleepTimerState = const SleepTimerState.inactive();
  final StreamController<SleepTimerState> _sleepTimerStateController =
      StreamController<SleepTimerState>.broadcast();

  SleepTimerState get sleepTimerState => _sleepTimerState;
  Stream<SleepTimerState> get sleepTimerStateStream =>
      _sleepTimerStateController.stream;

  void startSleepTimer(Duration duration) {
    cancelSleepTimer();

    if (duration <= Duration.zero) return;

    final target = DateTime.now().add(duration);
    _sleepTargetEndTime = target;
    _sleepTotalDuration = duration;
    _sleepStopAfterCurrentTrack = false;

    _updateSleepTimerState(
      SleepTimerState(
        mode: SleepTimerMode.countdown,
        totalDuration: duration,
        targetEndTime: target,
        remainingDuration: duration,
      ),
    );

    // Primary deadline-based timer ensuring exact background execution
    _sleepTimer = Timer(duration, () {
      _onSleepTimerExpired();
    });

    // 1-second ticker for smooth UI countdown updates
    _sleepTicker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_sleepTargetEndTime == null) {
        timer.cancel();
        return;
      }
      final now = DateTime.now();
      final diff = _sleepTargetEndTime!.difference(now);
      if (diff <= Duration.zero) {
        timer.cancel();
        _onSleepTimerExpired();
      } else {
        _updateSleepTimerState(
          SleepTimerState(
            mode: SleepTimerMode.countdown,
            totalDuration: _sleepTotalDuration,
            targetEndTime: _sleepTargetEndTime,
            remainingDuration: diff,
          ),
        );
      }
    });

    debugPrint(
        '[SleepTimer] Started ${duration.inMinutes}m countdown, target: $target');
  }

  void startSleepTimerEndOfTrack() {
    cancelSleepTimer();

    _sleepStopAfterCurrentTrack = true;
    unawaited(_syncEngineLoopMode());
    _updateSleepTimerState(const SleepTimerState.endOfTrack());
    debugPrint('[SleepTimer] Stop after current track armed');
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTicker?.cancel();
    _sleepTicker = null;
    _sleepTargetEndTime = null;
    _sleepTotalDuration = null;
    final hadEndOfTrack = _sleepStopAfterCurrentTrack;
    _sleepStopAfterCurrentTrack = false;
    if (hadEndOfTrack) {
      unawaited(_syncEngineLoopMode());
    }

    if (_sleepTimerState.isActive) {
      _updateSleepTimerState(const SleepTimerState.cancelled());
      debugPrint('[SleepTimer] Timer cancelled');
    }
  }

  Future<void> _onSleepTimerExpired() async {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTicker?.cancel();
    _sleepTicker = null;
    _sleepTargetEndTime = null;
    _sleepTotalDuration = null;
    _sleepStopAfterCurrentTrack = false;
    unawaited(_syncEngineLoopMode());

    _updateSleepTimerState(const SleepTimerState.expired());
    debugPrint(
        '[SleepTimer] Countdown timer expired: stopping playback safely.');
    _logDiagnosticTransition(
      'SLEEP_TIMER_EXPIRED',
      extra: 'currentIndex=$_currentIndex',
    );
    try {
      await pause();
    } catch (e) {
      debugPrint('[SleepTimer] Error pausing on timer expiration: $e');
    }
  }

  void _updateSleepTimerState(SleepTimerState state) {
    _sleepTimerState = state;
    if (!_sleepTimerStateController.isClosed) {
      _sleepTimerStateController.add(state);
    }
  }

  // Stream subscriptions
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<PlaybackEvent>? _playbackEventSub;
  StreamSubscription<PlayerException>? _playerErrorSub;
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _becomingNoisySub;

  /// Sanitized descriptor of the currently configured audio source (never logs signed URLs).
  String _currentSourceSummary = 'none';
  DateTime _lastDiagHeartbeat = DateTime.fromMillisecondsSinceEpoch(0);

  String _ts() => DateTime.now().toIso8601String();

  String _sanitizeSourceDescriptor(String rawSource, {MusicItem? track}) {
    final prefix = track != null
        ? 'trackId=${track.id},isYt=${track.isYoutube}'
        : 'trackId=unknown';
    if (rawSource.isEmpty) return '$prefix,src=empty';
    final uri = Uri.tryParse(rawSource);
    if (uri != null && (uri.scheme == 'http' || uri.scheme == 'https')) {
      final host = uri.host;
      final itag = uri.queryParameters['itag'] ?? '';
      final client = uri.queryParameters['c'] ?? '';
      final expire = uri.queryParameters['expire'] ?? '';
      return '$prefix,src=http://$host(itag=$itag,c=$client,exp=$expire)';
    }
    final fileName = rawSource.split(RegExp(r'[/\\]')).last;
    return '$prefix,src=file($fileName)';
  }

  void _logDiagnosticTransition(
    String event, {
    PlayerState? playerState,
    String? extra,
    bool includeStack = false,
  }) {
    final playing = playerState?.playing ?? _player.playing;
    final proc = playerState?.processingState ?? _player.processingState;
    final posMs = _player.position.inMilliseconds;
    final bufMs = _player.bufferedPosition.inMilliseconds;
    final durMs = _player.duration?.inMilliseconds;
    debugPrint(
      '[PlaybackDiag ${_ts()}] $event | '
      'playing=$playing proc=$proc pos=${posMs}ms buf=${bufMs}ms dur=${durMs}ms '
      'loading=$_isLoadingTrack recovering=$_isRecovering userPaused=$_userExplicitlyPaused '
      'interrupted=$_playInterrupted token=$_activeLoadToken | $_currentSourceSummary'
      '${extra != null ? ' | $extra' : ''}',
    );
    if (includeStack) {
      debugPrintStack(
        stackTrace: StackTrace.current,
        label: '[PlaybackDiag ${_ts()}] Call stack for $event',
        maxFrames: 10,
      );
    }
  }

  /// Whether `just_audio` should spin up its Dart loopback HTTP proxy for request headers.
  ///
  /// Disabled on native Android so ExoPlayer's `DefaultHttpDataSource` streams HTTPS
  /// directly with `User-Agent` headers and native cross-protocol redirects.
  static bool get shouldUseProxyForRequestHeaders =>
      kIsWeb || defaultTargetPlatform != TargetPlatform.android;

  MieeAudioHandler({
    AudioPlayer? player,
    NextTrackPreloader? preloader,
    PlaybackSourceResolver? sourceResolver,
  })  : _preloader =
            preloader ?? NextTrackPreloader(sourceResolver: sourceResolver),
        _sourceResolver = sourceResolver ?? PlaybackSourceResolver(),
        _player = player ??
            AudioPlayer(
              handleInterruptions: false,
              useProxyForRequestHeaders: shouldUseProxyForRequestHeaders,
            ) {
    _listenToPlayerStreams();
    queue.add([]);
    debugPrint('[AudioHandler] MieeAudioHandler() constructed');
  }

  bool get _supportsAudioSession =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS ||
          defaultTargetPlatform == TargetPlatform.macOS);

  /// Configures the audio session for music playback and wires up interruptions.
  Future<void> initialize() async {
    if (!_supportsAudioSession) {
      debugPrint(
          '[BackgroundAudio] Non-mobile/web platform: skipping native AudioSession');
      return;
    }
    try {
      final session = await AudioSession.instance;
      await session.configure(
        const AudioSessionConfiguration(
          avAudioSessionCategory: AVAudioSessionCategory.playback,
          androidAudioAttributes: AndroidAudioAttributes(
            contentType: AndroidAudioContentType.music,
            flags: AndroidAudioFlags.none,
            usage: AndroidAudioUsage.media,
          ),
          androidAudioFocusGainType: AndroidAudioFocusGainType.gain,
          // Do NOT pause music when transient ducking sounds (lock clicks, GPS chimes) occur
          androidWillPauseWhenDucked: false,
        ),
      );

      _interruptionSub =
          session.interruptionEventStream.listen(handleInterruptionEvent);

      _becomingNoisySub = session.becomingNoisyEventStream.listen((_) {
        debugPrint(
            '[BackgroundAudio] Becoming noisy (headset removed) — pausing');
        _logDiagnosticTransition(
          'INTERRUPTION_BECOMING_NOISY_PAUSE',
          includeStack: true,
        );
        _playInterrupted = false;
        if (_player.position > Duration.zero) {
          _lastValidPosition = _player.position;
        }
        _player.pause();
      });

      debugPrint(
          '[BackgroundAudio] AudioSession initialized for music playback (androidWillPauseWhenDucked: false)');
    } catch (e) {
      debugPrint('[AudioHandler] initialize() error: $e');
    }
  }

  /// Handles incoming audio interruption events from the system audio session.
  @visibleForTesting
  void handleInterruptionEvent(AudioInterruptionEvent event) {
    _logDiagnosticTransition(
      'INTERRUPTION_EVENT',
      extra: 'begin=${event.begin},type=${event.type}',
    );
    debugPrint(
      '[BackgroundAudio] Audio interruption event: begin=${event.begin}, type=${event.type}, '
      'player.playing=${_player.playing}, playInterrupted=$_playInterrupted',
    );

    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          if (_player.playing) {
            _player.setVolume((_player.volume * 0.3).clamp(0.1, 1.0));
          }
          break;
        case AudioInterruptionType.pause:
          // Transient interruption (e.g. incoming phone call).
          if (_player.playing) {
            debugPrint(
              '[BackgroundAudio] Audio interruption began while playing — pausing with resume intent',
            );
            _playInterrupted = true;
            if (_player.position > Duration.zero) {
              _lastValidPosition = _player.position;
            }
            _logDiagnosticTransition('INTERRUPTION_PAUSE_PLAYER',
                extra: 'type=pause', includeStack: true);
            _player.pause();
          } else {
            debugPrint(
              '[BackgroundAudio] Audio interruption began while already paused — will NOT resume',
            );
            _playInterrupted = false;
          }
          break;
        case AudioInterruptionType.unknown:
          // Audio focus loss:
          // When switching to another application or when the device plays notification sounds,
          // Android can fire AudioManager.AUDIOFOCUS_LOSS or transient loss.
          // If Miee was actively playing and the user did not click pause, allow auto-resume!
          if (_player.playing) {
            debugPrint(
              '[BackgroundAudio] Audio focus loss (unknown) while playing — pausing with resume capability',
            );
            _playInterrupted = true;
            if (_player.position > Duration.zero) {
              _lastValidPosition = _player.position;
            }
            _logDiagnosticTransition('INTERRUPTION_PAUSE_PLAYER',
                extra: 'type=unknown', includeStack: true);
            _player.pause();
          } else {
            _playInterrupted = false;
          }
          break;
      }
    } else {
      // Interruption ended / audio focus returned to Miee
      switch (event.type) {
        case AudioInterruptionType.duck:
          if (_player.playing) {
            _player.setVolume(1.0);
          }
          _playInterrupted = false;
          break;
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          if (_playInterrupted && !_userExplicitlyPaused) {
            debugPrint(
              '[BackgroundAudio] Audio interruption ended — resuming prior playing state',
            );
            _playInterrupted = false;
            play();
          } else {
            debugPrint(
              '[BackgroundAudio] Audio interruption ended — staying paused (user had paused or stopped)',
            );
            _playInterrupted = false;
          }
          break;
      }
    }
  }

  void _listenToPlayerStreams() {
    _playerStateSub = _player.playerStateStream.listen(_onPlayerStateChanged);
    _positionSub = _player.positionStream.listen(_onPositionChanged);
    _durationSub = _player.durationStream.listen(_onDurationChanged);

    // Primary error channel in just_audio on Android: ExoPlayer native failures
    // arrive via errorStream and PlaybackEvent.errorCode (not playbackEventStream.onError).
    _playerErrorSub = _player.errorStream.listen((PlayerException pe) {
      _logDiagnosticTransition(
        'PLAYER_ERROR_STREAM_EXCEPTION',
        extra: 'code=${pe.code},msg=${pe.message},idx=${pe.index}',
      );
      unawaited(_handleStreamFailure(
        sourceChannel: 'errorStream',
        code: pe.code.toString(),
        message: pe.message,
      ));
    });

    // playbackEventStream carries PlaybackEvent.errorCode on Android and may receive
    // onError in mocked/legacy tests.
    _playbackEventSub = _player.playbackEventStream.listen(
      (PlaybackEvent event) {
        if (event.errorCode != null) {
          _logDiagnosticTransition(
            'PLAYBACK_EVENT_WITH_ERROR_CODE',
            extra:
                'code=${event.errorCode},msg=${event.errorMessage},eventProc=${event.processingState}',
          );
          unawaited(_handleStreamFailure(
            sourceChannel: 'playbackEvent.errorCode',
            code: event.errorCode.toString(),
            message: event.errorMessage,
          ));
        }
      },
      onError: (Object e, StackTrace stack) async {
        _logDiagnosticTransition(
          'PLAYBACK_EVENT_ON_ERROR',
          extra: 'type=${e.runtimeType}',
        );
        debugPrint('[Playback] playbackEventStream error: $e');
        await _handleStreamFailure(
          sourceChannel: 'playbackEvent.onError',
          message: e.toString(),
        );
      },
    );
  }

  Future<void> _handleStreamFailure({
    required String sourceChannel,
    String? code,
    String? message,
  }) async {
    if (_currentIndex < 0 || _currentIndex >= _queue.length) return;
    final current = _queue[_currentIndex];

    // Synchronous initial loads own their own retry catch inside _loadYouTubeTrack.
    if (_isLoadingTrack) {
      _logDiagnosticTransition(
        'STREAM_FAILURE_IGNORED_LOADING',
        extra: 'channel=$sourceChannel,code=$code',
      );
      return;
    }

    if (_isRecovering) {
      _logDiagnosticTransition(
        'STREAM_FAILURE_SUPPRESSED_RECOVERING',
        extra: 'channel=$sourceChannel,code=$code',
      );
      return;
    }

    final now = DateTime.now();
    final signature = '${current.id}|${code ?? ''}|${message ?? ''}';
    final sameSig = _lastHandledErrorSignature == signature &&
        _lastHandledErrorAt != null &&
        now.difference(_lastHandledErrorAt!) < _kErrorDebounceWindow;
    final rapidSameTrack = _lastHandledErrorTrackId == current.id &&
        _lastHandledErrorAt != null &&
        now.difference(_lastHandledErrorAt!) < _kCrossChannelCooldown;
    if (sameSig || rapidSameTrack) {
      _logDiagnosticTransition(
        'STREAM_FAILURE_DEBOUNCED',
        extra: 'channel=$sourceChannel,code=$code',
      );
      return;
    }
    _lastHandledErrorSignature = signature;
    _lastHandledErrorTrackId = current.id;
    _lastHandledErrorAt = now;

    if (current.isYoutube) {
      final videoId = _resolveEffectiveVideoId(current);
      debugPrint(
        '[StreamCache] Invalidating cache for $videoId due to $sourceChannel failure (code=$code)',
      );
      YouTubeAudioService().invalidateCache(videoId);
      final wasPlaying = !_userExplicitlyPaused;
      // Hold recovery lock and buffering state synchronously before async resolution
      // so ExoPlayer's ProcessingState.idle cannot demote AudioService.
      _isRecovering = true;
      _pushPlaybackState(
        playerState: PlayerState(wasPlaying, ProcessingState.buffering),
      );
      try {
        await _recoverYouTubePlayback(
          videoId: videoId,
          track: current,
          retryCount: 0,
          resumePlayback: wasPlaying,
          ownsRecoveryLock: true,
        );
      } finally {
        _isRecovering = false;
        if (!_isLoadingTrack &&
            _player.processingState == ProcessingState.ready) {
          _pushPlaybackState();
        }
      }
    } else {
      final msg =
          (message ?? code ?? 'Playback error').replaceFirst('Exception: ', '');
      _errorController.add(msg);
    }
  }

  void _onPlayerStateChanged(PlayerState playerState) {
    if (!_playerStateController.isClosed) {
      _playerStateController.add(playerState);
    }
    _logDiagnosticTransition(
      'PLAYER_STATE_CHANGED',
      playerState: playerState,
    );
    debugPrint(
      '[Playback] State → playing=${playerState.playing} '
      'processing=${playerState.processingState}',
    );

    // If a track load or recovery is actively underway, preserve foreground buffering state
    // so audio_service does not demote the Android foreground service on transient pause/idle.
    if (_isLoadingTrack || _isRecovering) {
      if (_isRecovering &&
          playerState.playing &&
          playerState.processingState == ProcessingState.ready) {
        // Recovery succeeded and playback resumed — allow ready state to publish immediately.
      } else {
        final intendedPlaying = _isRecovering
            ? !_userExplicitlyPaused
            : playbackState.value.playing;
        _pushPlaybackState(
          playerState: PlayerState(intendedPlaying, ProcessingState.buffering),
        );
        return;
      }
    }

    // Handle track completion — advance to next track (or repeat in LoopMode.one).
    // NOTE: PlayerController must NOT also handle completed, as that causes double-skip or race.
    if (playerState.processingState == ProcessingState.completed) {
      _cancelBufferingWatchdog();
      final completedTrackId =
          (_currentIndex >= 0 && _currentIndex < _queue.length)
              ? _queue[_currentIndex].id
              : 'none';

      // ── SLEEP TIMER: STOP AFTER CURRENT TRACK ──
      if (_sleepStopAfterCurrentTrack) {
        _sleepStopAfterCurrentTrack = false;
        _updateSleepTimerState(const SleepTimerState.expired());
        debugPrint(
            '[SleepTimer] Stop after current track ($completedTrackId) executed. Halting playback.');
        _logDiagnosticTransition(
          'SLEEP_TIMER_STOP_AFTER_TRACK',
          playerState: playerState,
          extra:
              'completedTrackId=$completedTrackId,currentIndex=$_currentIndex',
        );
        unawaited(pause());
        return;
      }

      if (_isRoomListener) {
        debugPrint(
            '[Queue] Room listener reached track completion; waiting for host update.');
        _pushPlaybackState(playerState: playerState);
        return;
      }
      if (_loopMode == LoopMode.all) {
        // User-defined Miee semantics: Repeat All loops the current track continuously
        // until the user turns it off or skips manually.
        _logDiagnosticTransition(
          'LOOP_ALL_REPEAT_CURRENT',
          playerState: playerState,
          extra: 'completedTrackId=$completedTrackId,index=$_currentIndex',
        );
        debugPrint(
            '[Queue] LoopMode.all active at completion; continuously repeating current track');
        _lastValidPosition = Duration.zero;
        unawaited(() async {
          try {
            await _player.seek(Duration.zero);
            if (!_userExplicitlyPaused) {
              await _player.play();
            }
          } catch (e) {
            debugPrint('[Queue] LoopMode.all repeat failed: $e');
          }
        }());
        return;
      }
      if (_loopMode == LoopMode.one) {
        // User-defined Miee semantics: Repeat One replays the current track
        // exactly 1 extra time, then turns off and advances to the next song.
        if (_repeatOneRemaining > 0) {
          _repeatOneRemaining--;
          _logDiagnosticTransition(
            'LOOP_ONE_REPLAY_ONCE',
            playerState: playerState,
            extra:
                'completedTrackId=$completedTrackId,index=$_currentIndex,remaining=$_repeatOneRemaining',
          );
          debugPrint(
              '[Queue] LoopMode.one replaying current track once (remaining=$_repeatOneRemaining)');
          _lastValidPosition = Duration.zero;
          unawaited(() async {
            try {
              await _player.seek(Duration.zero);
              if (!_userExplicitlyPaused) {
                await _player.play();
              }
            } catch (e) {
              debugPrint('[Queue] LoopMode.one repeat failed: $e');
            }
          }());
          return;
        }
        // Single replay consumed: turn repeat off and advance to next track.
        unawaited(setRepeatMode(AudioServiceRepeatMode.none));
      }
      if (_lastHandledCompletionToken == _activeLoadToken) {
        _logDiagnosticTransition(
          'COMPLETION_DUPLICATE_IGNORED',
          playerState: playerState,
          extra:
              'completedTrackId=$completedTrackId,index=$_currentIndex,alreadyHandled=true',
        );
        return;
      }
      _lastHandledCompletionToken = _activeLoadToken;
      _logDiagnosticTransition(
        'TRACK_COMPLETED',
        playerState: playerState,
        extra:
            'completedTrackId=$completedTrackId,indexBefore=$_currentIndex,alreadyHandled=false',
      );
      debugPrint(
          '[Queue] Track completed at index $_currentIndex, advancing queue');
      unawaited(skipToNext(fromCompletion: true));
      return;
    }

    _pushPlaybackState(playerState: playerState);

    // Record confirmed playing latency metric
    if (playerState.playing &&
        playerState.processingState == ProcessingState.ready) {
      if (_currentIndex >= 0 && _currentIndex < _queue.length) {
        PlaybackDiagnostics().recordConfirmedPlaying(_queue[_currentIndex].id);
      }
    }

    // Buffering watchdog management:
    // If player starts buffering while not explicitly paused and not recovering, schedule 12s stall watchdog.
    // If buffering resolves or transitions to another state, cancel watchdog immediately.
    if (playerState.processingState == ProcessingState.buffering) {
      if (!_userExplicitlyPaused && !_isLoadingTrack && !_isRecovering) {
        _startBufferingWatchdog();
      }
    } else {
      _cancelBufferingWatchdog();
    }
  }

  void _onPositionChanged(Duration position) {
    if (_isLoadingTrack ||
        _isRecovering ||
        _player.processingState == ProcessingState.completed) {
      return;
    }
    if (position > Duration.zero) {
      _lastValidPosition = position;
    }
    final now = DateTime.now();
    if (now.difference(_lastDiagHeartbeat) >= const Duration(seconds: 10)) {
      _lastDiagHeartbeat = now;
      _logDiagnosticTransition(
        'POSITION_HEARTBEAT',
        extra: 'streamPosMs=${position.inMilliseconds}',
      );
    }
    _pushPlaybackState();
  }

  void _syncRollingPreload() {
    if (_queue.isEmpty || _currentIndex < 0 || _currentIndex >= _queue.length) {
      _preloader.markPlayingTrack(null);
    } else {
      _preloader.markPlayingTrack(_queue[_currentIndex]);
    }
    unawaited(
      _preloader.syncWindow(
        queue: _queue,
        currentIndex: _currentIndex,
        loopMode: _loopMode,
      ),
    );
  }

  void _onDurationChanged(Duration? duration) {
    if (duration != null && duration > Duration.zero) {
      // Do not overwrite playback metadata with a lingering/previous stream's
      // duration while a new track or stream recovery is actively loading.
      if (_isLoadingTrack || _isRecovering) {
        return;
      }
      if (_currentIndex >= 0 &&
          _currentIndex < _queue.length &&
          _loadedAudioTrackId != null &&
          !isSameTrackId(_loadedAudioTrackId, _queue[_currentIndex].id)) {
        return;
      }
      _logDiagnosticTransition(
        'DURATION_CHANGED',
        extra: 'newDurationMs=${duration.inMilliseconds}',
      );
      final current = mediaItem.value;
      if (_currentIndex >= 0 && _currentIndex < _queue.length) {
        final activeTrack = _queue[_currentIndex];
        if (current == null || current.id != activeTrack.id) {
          debugPrint(
              '[Playback] Duration resolved for active track "${activeTrack.title}": ${duration.inSeconds}s (was: ${current?.id})');
          mediaItem
              .add(_trackToMediaItem(activeTrack, overrideDuration: duration));
        } else if (current.duration != duration) {
          debugPrint(
              '[Playback] Duration resolved: ${duration.inSeconds}s (was: ${current.duration?.inSeconds}s)');
          mediaItem.add(current.copyWith(duration: duration));
        }
      } else if (current != null) {
        debugPrint(
            '[Playback] Duration resolved: ${duration.inSeconds}s (was: ${current.duration?.inSeconds}s)');
        if (current.duration != duration) {
          mediaItem.add(current.copyWith(duration: duration));
        }
      }

      // Synchronize active track in _queue with actual duration only when consistent
      if (_currentIndex >= 0 && _currentIndex < _queue.length) {
        final currentTrack = _queue[_currentIndex];
        final formatted =
            '${duration.inMinutes}:${(duration.inSeconds % 60).toString().padLeft(2, '0')}';
        final currentDurSec =
            MusicResultClassifier.parseDurationSeconds(currentTrack.duration);
        final streamDurSec = duration.inSeconds;
        final hasVerifiedDuration = (currentTrack is Track &&
            (currentTrack.metadataProvider == 'itunes' ||
                currentTrack.metadataProvider == 'musicbrainz' ||
                (currentTrack.albumName != null &&
                    currentTrack.albumName!.isNotEmpty)));

        final isShortDeviation = currentDurSec > 0 && currentDurSec < 90
            ? (streamDurSec - currentDurSec).abs() <= 15
            : (streamDurSec - currentDurSec).abs() <= 25;

        // If track has verified album/studio duration and stream deviates significantly,
        // keep mediaItem duration truthful (above) while preserving canonical track metadata.
        final shouldUpdateDuration =
            currentDurSec <= 0 || !hasVerifiedDuration || isShortDeviation;

        if (!shouldUpdateDuration) {
          debugPrint(
            '[Playback] WARNING: Loaded stream duration (${streamDurSec}s) differs from verified track duration (${currentDurSec}s) for "${currentTrack.title}"',
          );
        } else if (currentTrack.duration != formatted) {
          if (currentTrack is Track) {
            _queue[_currentIndex] = currentTrack.copyWith(duration: formatted);
          } else if (currentTrack is YouTubeVideo) {
            _queue[_currentIndex] = currentTrack.copyWith(duration: formatted);
          }
          queue.add(_queue.map(_trackToMediaItem).toList());
        }
      }
      _pushPlaybackState();
    }
  }

  void _pushPlaybackState({PlayerState? playerState}) {
    final ps =
        playerState ?? PlayerState(_player.playing, _player.processingState);
    final isPlaying = ps.playing;
    final processingState = ps.processingState;

    AudioProcessingState audioProcessingState;
    switch (processingState) {
      case ProcessingState.idle:
        audioProcessingState = AudioProcessingState.idle;
        break;
      case ProcessingState.loading:
        audioProcessingState = AudioProcessingState.loading;
        break;
      case ProcessingState.buffering:
        audioProcessingState = AudioProcessingState.buffering;
        break;
      case ProcessingState.ready:
        audioProcessingState = AudioProcessingState.ready;
        break;
      case ProcessingState.completed:
        audioProcessingState = AudioProcessingState.completed;
        break;
    }

    final isShuffle = _player.shuffleModeEnabled;
    AudioServiceRepeatMode repeatMode;
    switch (_loopMode) {
      case LoopMode.one:
        repeatMode = AudioServiceRepeatMode.one;
        break;
      case LoopMode.all:
        repeatMode = AudioServiceRepeatMode.all;
        break;
      case LoopMode.off:
        repeatMode = AudioServiceRepeatMode.none;
        break;
    }
    final shuffleMode =
        isShuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none;

    final controls = [
      MediaControl.skipToPrevious,
      if (isPlaying) MediaControl.pause else MediaControl.play,
      MediaControl.skipToNext,
      MediaControl(
        androidIcon: 'drawable/ic_widget_shuffle',
        label: isShuffle ? 'Shuffle On' : 'Shuffle Off',
        action: MediaAction.custom,
        customAction: const CustomMediaAction(name: 'toggleShuffle'),
      ),
      MediaControl(
        androidIcon: 'drawable/ic_widget_repeat',
        label: repeatMode == AudioServiceRepeatMode.one
            ? 'Repeat One'
            : (repeatMode == AudioServiceRepeatMode.all
                ? 'Repeat All'
                : 'Repeat Off'),
        action: MediaAction.custom,
        customAction: const CustomMediaAction(name: 'cycleRepeat'),
      ),
    ];

    const systemActions = {
      MediaAction.seek,
      MediaAction.seekForward,
      MediaAction.seekBackward,
      MediaAction.setRepeatMode,
      MediaAction.setShuffleMode,
      MediaAction.play,
      MediaAction.pause,
      MediaAction.skipToNext,
      MediaAction.skipToPrevious,
      MediaAction.stop,
    };

    // Ensure mediaItem duration is synchronized ONLY when the active track's verified audio container
    // is loaded (never stamp a previous track's lingering player duration onto a newly loading track).
    final activeDur = _player.duration;
    final currentItem = mediaItem.value;
    final hasLoadedActiveTrack = !_isLoadingTrack &&
        !_isRecovering &&
        _currentIndex >= 0 &&
        _currentIndex < _queue.length &&
        _loadedAudioTrackId != null &&
        isSameTrackId(_loadedAudioTrackId, _queue[_currentIndex].id);

    if (_currentIndex >= 0 && _currentIndex < _queue.length) {
      final activeTrack = _queue[_currentIndex];
      if (currentItem == null || currentItem.id != activeTrack.id) {
        final overrideDur = (hasLoadedActiveTrack &&
                activeDur != null &&
                activeDur > Duration.zero)
            ? activeDur
            : null;
        debugPrint(
            '[Playback] Updating mediaItem for active track in _pushPlaybackState: "${activeTrack.title}" (loaded=$hasLoadedActiveTrack, dur=${overrideDur?.inSeconds}s)');
        mediaItem
            .add(_trackToMediaItem(activeTrack, overrideDuration: overrideDur));
      } else if (hasLoadedActiveTrack &&
          activeDur != null &&
          activeDur > Duration.zero &&
          currentItem.duration != activeDur) {
        debugPrint(
            '[Playback] Resynchronizing mediaItem duration in _pushPlaybackState: ${activeDur.inSeconds}s (was: ${currentItem.duration?.inSeconds}s)');
        mediaItem.add(currentItem.copyWith(duration: activeDur));
      }
    } else if (!_isLoadingTrack &&
        !_isRecovering &&
        activeDur != null &&
        activeDur > Duration.zero &&
        currentItem != null &&
        currentItem.duration != activeDur) {
      mediaItem.add(currentItem.copyWith(duration: activeDur));
    }

    // Report buffered/loading zero-or-initial position instead of leaking an
    // outgoing track's paused _player.position while transitioning/unloaded.
    final trackPositionValid = hasLoadedActiveTrack;
    final hasQueueTrack = _currentIndex >= 0 && _currentIndex < _queue.length;
    final matchesLastTrack = !hasQueueTrack ||
        _lastTrackId == null ||
        isSameTrackId(_lastTrackId, _queue[_currentIndex].id);
    final effectiveUpdatePosition = trackPositionValid
        ? (_player.position > Duration.zero
            ? _player.position
            : (_lastValidPosition > Duration.zero
                ? _lastValidPosition
                : Duration.zero))
        : (matchesLastTrack && _lastValidPosition > Duration.zero
            ? _lastValidPosition
            : Duration.zero);

    playbackState.add(
      PlaybackState(
        controls: controls,
        androidCompactActionIndices: const [0, 1, 2],
        systemActions: systemActions,
        processingState: audioProcessingState,
        playing: isPlaying,
        updatePosition: effectiveUpdatePosition,
        bufferedPosition:
            trackPositionValid ? _player.bufferedPosition : Duration.zero,
        speed: _player.speed,
        queueIndex: _currentIndex,
        repeatMode: repeatMode,
        shuffleMode: shuffleMode,
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Queue management
  // ---------------------------------------------------------------------------

  Future<void> loadQueue(
    List<MusicItem> tracks, {
    int startIndex = 0,
    Duration? initialPosition,
  }) async {
    _playInterrupted = false;
    _queue.clear();
    _queue.addAll(tracks);
    _currentIndex = startIndex.clamp(0, tracks.length - 1);
    queue.add(_queue.map(_trackToMediaItem).toList());
    debugPrint(
        '[Queue] Loaded ${tracks.length} tracks, starting at index $_currentIndex (initialPos=${initialPosition?.inSeconds}s)');
    await _loadCurrentTrack(
        initialPosition: initialPosition, reason: 'loadQueue');
  }

  Future<void> appendTrack(MusicItem track) async {
    _queue.add(track);
    queue.add(_queue.map(_trackToMediaItem).toList());
    debugPrint(
        '[Queue] Appended track "${track.title}" (queue size: ${_queue.length})');
    _syncRollingPreload();
  }

  Future<void> insertTrack(int index, MusicItem track) async {
    final insertAt = index.clamp(0, _queue.length);
    _queue.insert(insertAt, track);
    if (_currentIndex >= insertAt && _currentIndex >= 0) {
      _currentIndex++;
    }
    queue.add(_queue.map(_trackToMediaItem).toList());
    debugPrint(
        '[Queue] Inserted track "${track.title}" at $insertAt (queue size: ${_queue.length})');
    _syncRollingPreload();
  }

  Future<void> appendTracks(List<MusicItem> tracks) async {
    if (tracks.isEmpty) return;
    _queue.addAll(tracks);
    queue.add(_queue.map(_trackToMediaItem).toList());
    debugPrint(
        '[Queue] Appended ${tracks.length} tracks (queue size: ${_queue.length})');
    _syncRollingPreload();
  }

  Future<void> removeTrackAt(int index) async {
    if (index >= 0 && index < _queue.length) {
      _queue.removeAt(index);
      if (_currentIndex >= _queue.length) {
        _currentIndex = _queue.length - 1;
      }
      queue.add(_queue.map(_trackToMediaItem).toList());
      debugPrint(
          '[Queue] Removed track at index $index (queue size: ${_queue.length})');
      _syncRollingPreload();
    }
  }

  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (oldIndex < 0 ||
        oldIndex >= _queue.length ||
        newIndex < 0 ||
        newIndex > _queue.length) {
      return;
    }

    final playingTrack = _queue[_currentIndex];

    final item = _queue.removeAt(oldIndex);
    final insertAt = newIndex > oldIndex ? newIndex - 1 : newIndex;
    _queue.insert(insertAt.clamp(0, _queue.length), item);

    _currentIndex = _queue.indexOf(playingTrack);
    queue.add(_queue.map(_trackToMediaItem).toList());
    debugPrint(
        '[Queue] Reordered: $oldIndex → $insertAt, now playing index $_currentIndex');
    _syncRollingPreload();
  }

  /// Synchronizes the handler's queue order (e.g. after shuffle/unshuffle or queue clear)
  /// without interrupting or reloading the currently playing track.
  Future<void> syncQueueOrder(List<MusicItem> tracks, int currentIndex) async {
    _queue.clear();
    _queue.addAll(tracks);
    if (_queue.isEmpty) {
      _currentIndex = -1;
    } else {
      _currentIndex = currentIndex.clamp(0, _queue.length - 1);
    }
    queue.add(_queue.map(_trackToMediaItem).toList());
    debugPrint(
        '[Queue] Synced queue order (${_queue.length} tracks, index=$_currentIndex)');
    _syncRollingPreload();
  }

  // ---------------------------------------------------------------------------
  // Core track loading
  // ---------------------------------------------------------------------------

  Future<bool> _loadCurrentTrack({
    Duration? initialPosition,
    String reason = 'unspecified',
  }) async {
    _cancelBufferingWatchdog();
    if (_queue.isEmpty || _currentIndex < 0) return false;

    final token = ++_activeLoadToken;
    _lastHandledCompletionToken = -1;
    final track = _queue[_currentIndex];
    final nextVideoId =
        track.isYoutube ? _resolveEffectiveVideoId(track) : null;
    _releaseActiveResolution(unlessVideoId: nextVideoId);
    _preloader.markPlayingTrack(track);
    _logDiagnosticTransition(
      'LOAD_CURRENT_TRACK',
      extra:
          'reason=$reason,trackId=${track.id},index=$_currentIndex,initialPosMs=${initialPosition?.inMilliseconds}',
    );
    debugPrint(
        '[Playback] Loading track: "${track.title}" by "${track.artist}" (id=${track.id}, token=$token, reason=$reason, initialPos=${initialPosition?.inSeconds}s)');

    // 1. Clear stale pause intent for the newly requested track load, fade out prior audio,
    // and invalidate loaded track identity so the previous track transitions cleanly.
    _userExplicitlyPaused = false;
    final wasPlaying = _player.playing || playbackState.value.playing;
    _isLoadingTrack = true;
    try {
      _lastTrackId = track.id;
      _loadedAudioTrackId = null;

      if (initialPosition != null && initialPosition > Duration.zero) {
        _lastValidPosition = initialPosition;
      } else {
        _lastValidPosition = Duration.zero;
      }

      try {
        if (kIsWeb) {
          // On Web, immediately stop the previous HTML5 AudioElement to prevent background bleeding
          await _player.stop();
        } else if (_player.playing &&
            _player.processingState != ProcessingState.completed) {
          await fadeOutAndPause(duration: const Duration(milliseconds: 120));
        }
        // Note: On native Android, do NOT call _player.stop() here. Calling stop unloads ExoPlayer and
        // signals the Android OS that media playback is inactive, which drops media wake locks
        // and causes Android to suspend YouTube network resolution when the screen is turned off.
      } catch (_) {}

      if (token != _activeLoadToken) {
        debugPrint(
            '[Playback] Load superseded before source resolution (token $token vs $_activeLoadToken)');
        return false;
      }

      // 2. Push buffering state for OS, lock screen, and UI.
      // Retain playing: wasPlaying so audio_service retains Android media playback wake locks while screen is off.
      _pushPlaybackState(
          playerState: PlayerState(wasPlaying, ProcessingState.buffering));

      try {
        final startPos =
            _lastValidPosition > Duration.zero ? _lastValidPosition : null;
        if (track.isYoutube) {
          await _loadYouTubeTrack(track, token, initialPosition: startPos);
        } else {
          await _loadLocalTrack(track, token, initialPosition: startPos);
        }

        if (token != _activeLoadToken) {
          debugPrint(
              '[Playback] Load completed but superseded (token $token vs $_activeLoadToken)');
          return false;
        }

        // Restore position if specified, or enforce 0:00 if a new track kept
        // residual non-zero player position after setAudioSource.
        if (_lastValidPosition > Duration.zero) {
          if ((_player.position - _lastValidPosition).abs() >
              const Duration(seconds: 1)) {
            debugPrint(
                '[Playback] Restoring position to ${_lastValidPosition.inSeconds}s for "${track.title}"');
            await _player.seek(_lastValidPosition);
          }
        } else if (_player.position > Duration.zero) {
          debugPrint(
              '[Playback] Resetting residual position (${_player.position.inMilliseconds}ms) to 0:00 for "${track.title}"');
          await _player.seek(Duration.zero);
        }

        if (token != _activeLoadToken) {
          debugPrint(
              '[Playback] Load superseded after position seek (token $token vs $_activeLoadToken)');
          return false;
        }

        _loadedAudioTrackId = track.id;
        _isLoadingTrack = false;
        _emitCurrentPlayerState();

        // 3. Commit mediaItem with verified ground-truth player duration (preventing placeholder overwrites)
        final activeDur =
            (_player.duration != null && _player.duration! > Duration.zero)
                ? _player.duration
                : null;
        final item = _trackToMediaItem(track, overrideDuration: activeDur);
        mediaItem.add(item);
        if (activeDur != null && activeDur > Duration.zero) {
          final formatted =
              '${activeDur.inMinutes}:${(activeDur.inSeconds % 60).toString().padLeft(2, '0')}';
          final currentDurSec =
              MusicResultClassifier.parseDurationSeconds(track.duration);
          final streamDurSec = activeDur.inSeconds;
          final hasVerifiedDuration = (track is Track &&
              (track.metadataProvider == 'itunes' ||
                  track.metadataProvider == 'musicbrainz' ||
                  (track.albumName != null && track.albumName!.isNotEmpty)));
          final isWithinTolerance = currentDurSec > 0 && currentDurSec < 90
              ? (streamDurSec - currentDurSec).abs() <= 15
              : (streamDurSec - currentDurSec).abs() <= 25;
          if (currentDurSec <= 0 || !hasVerifiedDuration || isWithinTolerance) {
            if (track is Track) {
              _queue[_currentIndex] = track.copyWith(duration: formatted);
            } else if (track is YouTubeVideo) {
              _queue[_currentIndex] = track.copyWith(duration: formatted);
            }
          } else {
            debugPrint(
              '[Playback] WARNING: Post-load audio duration (${streamDurSec}s) differs from verified track duration (${currentDurSec}s) for "${track.title}"',
            );
          }
        }
        _syncRollingPreload();
        _pushPlaybackState();
        return true;
      } catch (e, stack) {
        if (token != _activeLoadToken) {
          debugPrint(
              '[Playback] Ignoring error for superseded track (token $token vs $_activeLoadToken)');
          return false;
        }
        _isLoadingTrack = false;
        debugPrint(
            '[Playback] _loadCurrentTrack failed for "${track.title}": $e');
        if (kDebugMode) debugPrintStack(stackTrace: stack);
        _loadedAudioTrackId = null;
        try {
          await _player.stop();
        } catch (_) {}
        playbackState.add(
          playbackState.value
              .copyWith(processingState: AudioProcessingState.error),
        );
        _errorController.add(e.toString().replaceFirst('Exception: ', ''));
        rethrow;
      }
    } finally {
      if (token == _activeLoadToken) {
        _isLoadingTrack = false;
      }
    }
  }

  /// Loads a YouTube track with bounded retry (up to [_kMaxYouTubeRetries] fresh resolutions).
  Future<void> _loadYouTubeTrack(MusicItem track, int token,
      {Duration? initialPosition}) async {
    // 0. Consume a preloaded cached file or prepared stream URL if valid.
    final prepared = await _preloader.getPreparedEntry(track);
    if (token != _activeLoadToken) return;
    if (prepared != null) {
      if (!kIsWeb &&
          prepared.state == PreloadState.fullyCached &&
          prepared.cachedFilePath != null) {
        debugPrint(
            '[PreloadDiag] Consuming fullyCached file for "${track.title}"');
        PlaybackDiagnostics().recordPlayerLoadStart(track.id);
        try {
          _currentSourceSummary = _sanitizeSourceDescriptor(
            prepared.cachedFilePath!,
            track: track,
          );
          _logDiagnosticTransition(
            'SOURCE_SET_PRELOAD_FILE',
            extra:
                'fromPreloadCache=true,preloadState=fullyCached,initialPosMs=${initialPosition?.inMilliseconds}',
          );
          await _player.setAudioSource(
            AudioSource.file(prepared.cachedFilePath!),
            initialPosition: initialPosition,
          );
          if (token != _activeLoadToken) {
            try {
              await _player.stop();
            } catch (_) {}
            return;
          }
          _loadedAudioTrackId = track.id;
          PlaybackDiagnostics().recordPlayerLoadEnd(track.id, success: true);
          return;
        } catch (e) {
          debugPrint(
              '[PreloadDiag] Prepared file load failed, falling back to stream: $e');
          await _preloader.invalidateTrack(
            track.id,
            isYoutube: true,
            deleteCachedFile: true,
          );
        }
      } else if (prepared.state == PreloadState.streamReady &&
          prepared.streamUrl != null &&
          prepared.streamUrl!.isNotEmpty) {
        final rawPreloadUrl = prepared.streamUrl!.trim().toLowerCase();
        final isWatchPageUrl = rawPreloadUrl.contains('youtube.com/watch') ||
            rawPreloadUrl.contains('youtu.be/') ||
            rawPreloadUrl.endsWith('youtube.com') ||
            rawPreloadUrl.endsWith('youtube.com/');
        if (isWatchPageUrl) {
          debugPrint(
              '[PreloadDiag] Rejecting watch-page URL for "${track.title}"; refreshing stream');
          await _preloader.invalidateTrack(track.id, isYoutube: true);
        } else {
          debugPrint(
              '[PreloadDiag] Consuming streamReady URL for "${track.title}" (client=${prepared.clientName})');
          _logDiagnosticTransition(
            'PRELOAD_STREAM_CONSUMED',
            extra:
                'fromPreloadCache=true,preloadState=streamReady,trackId=${track.id}',
          );
          PlaybackDiagnostics().recordPlayerLoadStart(track.id);
          try {
            await _setAudioSourceUrl(
              prepared.streamUrl!,
              userAgent: prepared.userAgent ??
                  YouTubeAudioService.inferUserAgentForUrl(prepared.streamUrl!),
              clientName: prepared.clientName ?? 'PRELOAD',
              initialPosition: initialPosition,
            );
            if (token != _activeLoadToken) {
              try {
                await _player.stop();
              } catch (_) {}
              return;
            }
            _loadedAudioTrackId = track.id;
            PlaybackDiagnostics().recordPlayerLoadEnd(track.id, success: true);
            return;
          } catch (e) {
            debugPrint(
                '[PreloadDiag] Prepared streamReady URL failed ($e); refreshing');
            await _preloader.invalidateTrack(track.id, isYoutube: true);
          }
        }
      }
    }

    // 1. If track already has a direct playable full audio stream URL, load immediately.
    // Do NOT bypass full stream resolution for iTunes preview URLs or generic preview clips.
    final isPreviewUrl = track.filePath.contains('itunes.apple.com') ||
        track.filePath.contains('/AudioPreview') ||
        track.filePath.contains('preview');

    if (track.filePath.isNotEmpty &&
        track.filePath.startsWith('http') &&
        !track.filePath.contains('youtube.com/watch') &&
        !track.filePath.contains('youtu.be') &&
        !isPreviewUrl) {
      debugPrint(
          '[AudioHandler] Playing direct audio stream URL for "${track.title}"');
      if (token != _activeLoadToken) return;
      PlaybackDiagnostics().recordPlayerLoadStart(track.id);
      try {
        await _setAudioSourceUrl(
          track.filePath,
          userAgent: YouTubeAudioService.inferUserAgentForUrl(track.filePath),
          initialPosition: initialPosition,
        );
        if (token != _activeLoadToken) {
          try {
            await _player.stop();
          } catch (_) {}
          return;
        }
        _loadedAudioTrackId = track.id;
        PlaybackDiagnostics().recordPlayerLoadEnd(track.id, success: true);
        debugPrint(
            '[Playback] Direct stream loaded successfully for "${track.title}"');
        return;
      } catch (e) {
        debugPrint(
            '[Playback] Direct stream load error: $e, falling back to stream resolution');
      }
    }

    var videoId = _resolveEffectiveVideoId(track);
    final rawT =
        (track is Track) ? (track.rawTitle ?? track.title) : track.title;
    final rawA =
        (track is Track) ? (track.rawArtist ?? track.artist) : track.artist;
    final albumName = (track is Track) ? track.albumName : track.album;
    final canonicalDur =
        PlaybackSourceResolver.hasConcreteDuration(track.duration) &&
                track.duration.trim() != '3:30' &&
                track.duration.trim() != '03:30'
            ? track.duration
            : null;

    // If track does not have a valid 11-char videoId (e.g. wm_..., itunes_..., mb_...),
    // resolve via shared PlaybackSourceResolver excluding recently failed video IDs.
    final audioService = YouTubeAudioService();
    final excludedIds = <String>{...audioService.getRecentlyFailedVideoIds()};

    if (!PlaybackSourceResolver.isValidYouTubeVideoId(videoId)) {
      debugPrint(
          '[AudioHandler] Resolving YouTube video ID via PlaybackSourceResolver for "$rawT" by "$rawA" (dur=${canonicalDur ?? "unknown"})');
      final resolvedCandidate = await _sourceResolver.resolveCandidate(
        title: rawT,
        artist: rawA,
        durationStr: canonicalDur,
        album: albumName,
        excludeVideoIds: excludedIds,
      );
      if (token != _activeLoadToken) return;
      if (resolvedCandidate != null &&
          PlaybackSourceResolver.isValidYouTubeVideoId(resolvedCandidate.id) &&
          PlaybackSourceResolver.isDurationCompatible(
            targetDurationStr: canonicalDur,
            candidateDurationStr: resolvedCandidate.duration,
          )) {
        videoId = resolvedCandidate.id;
        _resolvedVideoIdByTrackId[track.id] = videoId;
      } else {
        debugPrint(
            '[AudioHandler] PlaybackSourceResolver failed to find verified recording for "$rawT" by "$rawA"');
        throw Exception(
            'No verified music stream available for "${track.title}"');
      }
    }

    final resolutionDeadline =
        DateTime.now().add(_kOverallPlaybackResolutionDeadline);
    Duration? remainingResolutionBudget() {
      final rem = resolutionDeadline.difference(DateTime.now());
      return rem > Duration.zero ? rem : null;
    }

    Future<({String videoId, ResolvedYouTubeStream stream})?>
        findAndResolveAlternate({required String failedVideoId}) async {
      if (failedVideoId.isNotEmpty) {
        excludedIds.add(failedVideoId);
        audioService.markVideoFailed(failedVideoId);
        _sourceResolver.markVideoFailed(failedVideoId);
        _resolvedVideoIdByTrackId.removeWhere((_, id) => id == failedVideoId);
      }
      if (rawT.isEmpty) return null;
      for (var attempt = 0; attempt < _kMaxAlternateAttempts; attempt++) {
        final rem = remainingResolutionBudget();
        if (rem == null) {
          debugPrint(
              '[AudioHandler] Overall playback resolution deadline reached before alternate search for $failedVideoId');
          break;
        }
        debugPrint(
            '[AudioHandler] Stream for $failedVideoId failed. Seeking alternate verified upload #${attempt + 1} for "$rawT" by "$rawA" (excluding: $excludedIds, rem=${rem.inMilliseconds}ms)');
        final fallbackCandidate = await _sourceResolver.resolveCandidate(
          title: rawT,
          artist: rawA,
          durationStr: canonicalDur,
          album: albumName,
          excludeVideoIds: excludedIds,
        );
        if (token != _activeLoadToken) return null;
        if (fallbackCandidate == null ||
            !PlaybackSourceResolver.isValidYouTubeVideoId(
                fallbackCandidate.id) ||
            excludedIds.contains(fallbackCandidate.id) ||
            !PlaybackSourceResolver.isDurationCompatible(
              targetDurationStr: canonicalDur,
              candidateDurationStr: fallbackCandidate.duration,
            ) ||
            _sourceResolver.selectBestCandidate(
                  [fallbackCandidate],
                  title: rawT,
                  artist: rawA,
                  durationStr: canonicalDur,
                  album: albumName,
                ) ==
                null) {
          break;
        }
        final altRem = remainingResolutionBudget();
        if (altRem == null) {
          debugPrint(
              '[AudioHandler] Overall playback resolution deadline reached before resolving alternate ${fallbackCandidate.id}');
          break;
        }
        final altId = fallbackCandidate.id;
        excludedIds.add(altId);
        final altOwner = Object();
        _releaseActiveResolution(unlessVideoId: altId);
        _activeResolvingVideoId = altId;
        _activeResolvingOwner = altOwner;
        ResolvedYouTubeStream? altStream;
        try {
          altStream = await audioService.getAudioStream(
            altId,
            forceRefresh: true,
            title: track.title,
            artist: track.artist,
            owner: altOwner,
            maxDuration: altRem,
          );
        } finally {
          if (identical(_activeResolvingOwner, altOwner)) {
            _activeResolvingVideoId = null;
            _activeResolvingOwner = null;
          }
        }
        if (token != _activeLoadToken) return null;
        if (altStream != null &&
            altStream.url.isNotEmpty &&
            audioService.isUrlValid(altStream.url)) {
          _bindResolvedSourceId(track, altId);
          return (videoId: altId, stream: altStream);
        }
        audioService.markVideoFailed(altId);
        _sourceResolver.markVideoFailed(altId);
      }
      return null;
    }

    debugPrint(
        '[AudioHandler] Loading YouTube track: videoId=$videoId ("${track.title}", token=$token)');

    PlaybackDiagnostics().recordStreamResolutionStart(track.id);
    ResolvedYouTubeStream? resolved;
    var usedAlternateOnRetry = false;
    if (audioService.isVideoRecentlyFailed(videoId)) {
      final altOnRetry = await findAndResolveAlternate(failedVideoId: videoId);
      if (token != _activeLoadToken) return;
      if (altOnRetry != null) {
        videoId = altOnRetry.videoId;
        resolved = altOnRetry.stream;
        usedAlternateOnRetry = true;
      }
    }

    if (resolved == null) {
      final rem = remainingResolutionBudget();
      if (rem != null) {
        final primaryOwner = Object();
        _releaseActiveResolution(unlessVideoId: videoId);
        _activeResolvingVideoId = videoId;
        _activeResolvingOwner = primaryOwner;
        try {
          resolved = await audioService.getAudioStream(
            videoId,
            forceRefresh: audioService.isVideoRecentlyFailed(videoId),
            title: track.title,
            artist: track.artist,
            owner: primaryOwner,
            maxDuration: rem,
          );
        } finally {
          if (identical(_activeResolvingOwner, primaryOwner)) {
            _activeResolvingVideoId = null;
            _activeResolvingOwner = null;
          }
        }
      }
    }

    if (token != _activeLoadToken) {
      debugPrint(
          '[AudioHandler] Discarding stale YouTube resolution for $videoId ($token vs $_activeLoadToken)');
      return;
    }

    if (resolved == null ||
        resolved.url.isEmpty ||
        !audioService.isUrlValid(resolved.url)) {
      final retryRem = remainingResolutionBudget();
      if (audioService.shouldSkipSameVideoRetry(videoId)) {
        final reason = audioService.getLastFailureReason(videoId);
        debugPrint(
            '[AudioHandler] Skipping same-video retry for $videoId (reason=${reason?.name})');
      } else if (retryRem == null) {
        debugPrint(
            '[AudioHandler] Skipping same-video retry for $videoId (overall resolution deadline reached)');
      } else {
        debugPrint(
            '[AudioHandler] Initial resolution failed for $videoId, retrying fresh (attempt 2/2, rem=${retryRem.inMilliseconds}ms)');
        final retryOwner = Object();
        _releaseActiveResolution(unlessVideoId: videoId);
        _activeResolvingVideoId = videoId;
        _activeResolvingOwner = retryOwner;
        try {
          resolved = await audioService.getAudioStream(
            videoId,
            forceRefresh: true,
            title: track.title,
            artist: track.artist,
            owner: retryOwner,
            maxDuration: retryRem,
          );
        } finally {
          if (identical(_activeResolvingOwner, retryOwner)) {
            _activeResolvingVideoId = null;
            _activeResolvingOwner = null;
          }
        }
        if (token != _activeLoadToken) return;
      }
    }

    // Web fallback: resolve full stream via WebMusicDiscoverySource
    if ((resolved == null ||
            resolved.url.isEmpty ||
            !audioService.isUrlValid(resolved.url)) &&
        kIsWeb) {
      debugPrint(
          '[AudioHandler] Falling back to WebMusicDiscoverySource for "${track.title}"');
      final webUrl = await WebMusicDiscoverySource()
          .resolveStreamForTrack(track.title, track.artist);
      if (token != _activeLoadToken) return;
      if (webUrl != null && webUrl.isNotEmpty) {
        resolved = ResolvedYouTubeStream(
          url: webUrl,
          userAgent: YouTubeAudioService.inferUserAgentForUrl(webUrl),
          clientName: 'WEB_DISCOVERY',
        );
      }
    }

    if (!usedAlternateOnRetry &&
        (resolved == null ||
            resolved.url.isEmpty ||
            !audioService.isUrlValid(resolved.url))) {
      final alt = await findAndResolveAlternate(failedVideoId: videoId);
      if (token != _activeLoadToken) return;
      if (alt != null) {
        videoId = alt.videoId;
        resolved = alt.stream;
      }
    }

    if (resolved == null ||
        resolved.url.isEmpty ||
        !audioService.isUrlValid(resolved.url)) {
      PlaybackDiagnostics()
          .recordError(track.id, 'Unable to resolve audio stream');
      throw Exception(
          'Unable to resolve audio stream for "${track.title}". Please try again.');
    }

    if (token != _activeLoadToken) return;

    PlaybackDiagnostics().recordPlayerLoadStart(track.id);
    try {
      await _setAudioSourceUrl(
        resolved.url,
        userAgent: resolved.userAgent,
        clientName: resolved.clientName,
        initialPosition: initialPosition,
      );
      if (token != _activeLoadToken) {
        debugPrint(
            '[AudioHandler] Discarding stale player load for $videoId ($token vs $_activeLoadToken)');
        try {
          await _player.stop();
        } catch (_) {}
        return;
      }
      _loadedAudioTrackId = track.id;
      PlaybackDiagnostics().recordPlayerLoadEnd(track.id, success: true);
      debugPrint(
          '[Playback] YouTube audio source loaded successfully for $videoId');
    } on PlayerException catch (pe) {
      if (token != _activeLoadToken) return;
      debugPrint(
          '[Playback] PlayerException on first load (code=${pe.code}): ${pe.message}');
      debugPrint(
          '[StreamCache] Invalidating and re-resolving for $videoId (retry 1/$_kMaxYouTubeRetries)');
      audioService.invalidateCache(videoId);

      final fresh =
          await audioService.getAudioStream(videoId, forceRefresh: true);
      if (token != _activeLoadToken) return;

      bool loadedAfterRetry = false;
      if (fresh != null &&
          fresh.url.isNotEmpty &&
          audioService.isUrlValid(fresh.url)) {
        try {
          await _setAudioSourceUrl(
            fresh.url,
            userAgent: fresh.userAgent,
            clientName: fresh.clientName,
            initialPosition: initialPosition,
          );
          loadedAfterRetry = true;
        } on PlayerException catch (pe2) {
          debugPrint(
              '[Playback] Same-video retry failed for $videoId (${pe2.code}): ${pe2.message}');
        }
      }

      if (!loadedAfterRetry) {
        final alt = await findAndResolveAlternate(failedVideoId: videoId);
        if (token != _activeLoadToken) return;
        if (alt != null) {
          videoId = alt.videoId;
          await _setAudioSourceUrl(
            alt.stream.url,
            userAgent: alt.stream.userAgent,
            clientName: alt.stream.clientName,
            initialPosition: initialPosition,
          );
          loadedAfterRetry = true;
        }
      }

      if (loadedAfterRetry) {
        if (token != _activeLoadToken) {
          try {
            await _player.stop();
          } catch (_) {}
          return;
        }
        _loadedAudioTrackId = track.id;
        PlaybackDiagnostics().recordPlayerLoadEnd(track.id, success: true);
        debugPrint(
            '[Playback] YouTube audio source loaded on recovery for $videoId');
      } else {
        _loadedAudioTrackId = null;
        PlaybackDiagnostics()
            .recordError(track.id, pe.message ?? 'PlayerException');
        throw Exception(
          'Playback failed for "${track.title}": ${pe.message ?? "network stream error"} (code ${pe.code})',
        );
      }
    } catch (e) {
      if (token != _activeLoadToken) return;
      _loadedAudioTrackId = null;
      PlaybackDiagnostics().recordPlayerLoadEnd(track.id, success: false);
      rethrow;
    }
  }

  /// Loads a local or remote non-YouTube source.
  Future<void> _loadLocalTrack(MusicItem track, int token,
      {Duration? initialPosition}) async {
    PlaybackDiagnostics().recordPlayerLoadStart(track.id);
    final path = track.filePath;

    // Reject 30-second preview URLs and web discovery IDs from playing local snippets
    final isPreviewUrl = path.contains('itunes.apple.com') ||
        path.contains('/AudioPreview') ||
        path.contains('preview');
    if (isPreviewUrl || track.id.startsWith('wm_')) {
      debugPrint(
          '[Playback] Track "${track.title}" is an online discovery track — routing to _loadYouTubeTrack for full stream');
      await _loadYouTubeTrack(track, token, initialPosition: initialPosition);
      return;
    }

    try {
      if (!kIsWeb && path.isNotEmpty && !path.startsWith('http')) {
        debugPrint('[Playback] Loading local file: $path (token=$token)');
        if (token != _activeLoadToken) return;
        _currentSourceSummary = _sanitizeSourceDescriptor(path, track: track);
        _logDiagnosticTransition('SOURCE_SET_LOCAL',
            extra: 'initialPosMs=${initialPosition?.inMilliseconds}');
        await _player.setAudioSource(AudioSource.file(path),
            initialPosition: initialPosition);
        if (token != _activeLoadToken) {
          try {
            await _player.stop();
          } catch (_) {}
          return;
        }
        _loadedAudioTrackId = track.id;
        PlaybackDiagnostics().recordPlayerLoadEnd(track.id, success: true);
        debugPrint('[Playback] Local file loaded successfully');
      } else if (path.isNotEmpty && path.startsWith('http')) {
        if (!kIsWeb) {
          final prepared = await _preloader.getPreparedEntry(track);
          if (token != _activeLoadToken) return;
          if (prepared != null &&
              prepared.state == PreloadState.fullyCached &&
              prepared.cachedFilePath != null) {
            debugPrint(
                '[PreloadDiag] Consuming cached remote file for "${track.title}"');
            try {
              _currentSourceSummary = _sanitizeSourceDescriptor(
                prepared.cachedFilePath!,
                track: track,
              );
              _logDiagnosticTransition(
                'SOURCE_SET_PRELOAD_FILE',
                extra:
                    'fromPreloadCache=true,preloadState=fullyCached,initialPosMs=${initialPosition?.inMilliseconds}',
              );
              await _player.setAudioSource(
                AudioSource.file(prepared.cachedFilePath!),
                initialPosition: initialPosition,
              );
              if (token != _activeLoadToken) {
                try {
                  await _player.stop();
                } catch (_) {}
                return;
              }
              _loadedAudioTrackId = track.id;
              PlaybackDiagnostics()
                  .recordPlayerLoadEnd(track.id, success: true);
              return;
            } catch (e) {
              debugPrint(
                  '[PreloadDiag] Cached remote file failed ($e); falling back to URL');
              await _preloader.invalidateTrack(
                track.id,
                deleteCachedFile: true,
              );
            }
          }
        }
        debugPrint('[Playback] Loading remote URL: $path (token=$token)');
        if (token != _activeLoadToken) return;
        _currentSourceSummary = _sanitizeSourceDescriptor(path, track: track);
        _logDiagnosticTransition('SOURCE_SET_REMOTE_URL',
            extra: 'initialPosMs=${initialPosition?.inMilliseconds}');
        await _player.setUrl(path, initialPosition: initialPosition);
        if (token != _activeLoadToken) {
          try {
            await _player.stop();
          } catch (_) {}
          return;
        }
        _loadedAudioTrackId = track.id;
        PlaybackDiagnostics().recordPlayerLoadEnd(track.id, success: true);
        debugPrint('[Playback] Remote URL loaded successfully');
      } else {
        _loadedAudioTrackId = null;
        PlaybackDiagnostics()
            .recordError(track.id, 'No valid file path or source');
        throw Exception(
            'Track "${track.title}" has no valid file path or source');
      }
    } catch (e) {
      if (token != _activeLoadToken) return;
      _loadedAudioTrackId = null;
      PlaybackDiagnostics().recordPlayerLoadEnd(track.id, success: false);
      rethrow;
    }
  }

  bool _crossfadeEnabled = false;
  int _crossfadeDurationSeconds = 0;
  int _crossfadeGeneration = 0;
  double _masterVolume = 1.0;

  void setCrossfade(bool enabled) {
    _crossfadeEnabled = enabled;
    if (!enabled) {
      _crossfadeDurationSeconds = 0;
      _crossfadeGeneration++;
    } else if (_crossfadeDurationSeconds <= 0) {
      _crossfadeDurationSeconds = 4;
    }
  }

  /// Configures crossfade duration in seconds (`0` disables crossfade).
  /// Clamps to supported discrete options (`0, 2, 4, 6, 8, 10`) and cancels
  /// any in-flight fade transition when changed.
  void setCrossfadeDurationSeconds(int seconds) {
    final normalized = normalizeCrossfadeDurationSeconds(seconds);
    _crossfadeDurationSeconds = normalized;
    _crossfadeEnabled = normalized > 0;
    _crossfadeGeneration++;
  }

  int get crossfadeDurationSeconds => _crossfadeDurationSeconds;

  /// Cancels any active crossfade fade-out/fade-in and restores master volume.
  void cancelActiveCrossfade() {
    _crossfadeGeneration++;
  }

  /// Sets the audio source from a URL with the required headers and optional initial position.
  Future<void> _setAudioSourceUrl(
    String url, {
    String userAgent = kYouTubeVisionOsUserAgent,
    String clientName = 'VISIONOS',
    Duration? initialPosition,
  }) async {
    final currentTrack = (_currentIndex >= 0 && _currentIndex < _queue.length)
        ? _queue[_currentIndex]
        : null;
    _currentSourceSummary = _sanitizeSourceDescriptor(url, track: currentTrack);
    _logDiagnosticTransition(
      'SOURCE_SET_YOUTUBE_URL',
      extra:
          'initialPosMs=${initialPosition?.inMilliseconds},client=$clientName',
    );
    final duration = _player.duration;
    final canCrossfade = _crossfadeEnabled &&
        _crossfadeDurationSeconds > 0 &&
        (duration == null || duration.inSeconds >= 15);
    final fadeGen = ++_crossfadeGeneration;
    // Note: single-player architecture performs a safe sequential fade-out/in
    // rather than dual-deck overlapping mixing, preventing double decoder load
    // and audio-session conflicts on Android.
    if (canCrossfade && _player.playing) {
      final halfMs = (_crossfadeDurationSeconds * 500).clamp(150, 2500);
      const steps = 6;
      final stepDelay = Duration(milliseconds: (halfMs / steps).round());
      for (int i = steps - 1; i >= 1; i--) {
        if (fadeGen != _crossfadeGeneration) break;
        final ratio = i / steps;
        await _player.setVolume((_masterVolume * ratio).clamp(0.0, 1.0));
        await Future<void>.delayed(stepDelay);
      }
    }

    await _player.setAudioSource(
      AudioSource.uri(
        Uri.parse(url),
        headers: kIsWeb
            ? null
            : {
                'User-Agent': userAgent,
              },
      ),
      initialPosition: initialPosition,
    );
    if ((initialPosition == null || initialPosition == Duration.zero) &&
        _player.position > Duration.zero) {
      await _player.seek(Duration.zero);
    }

    if (canCrossfade && fadeGen == _crossfadeGeneration) {
      final halfMs = (_crossfadeDurationSeconds * 500).clamp(150, 2500);
      const steps = 6;
      final stepDelay = Duration(milliseconds: (halfMs / steps).round());
      await _player.setVolume((_masterVolume * 0.1).clamp(0.0, 1.0));
      for (int i = 1; i <= steps; i++) {
        if (fadeGen != _crossfadeGeneration) break;
        final ratio = i / steps;
        await _player.setVolume((_masterVolume * ratio).clamp(0.0, 1.0));
        await Future<void>.delayed(stepDelay);
      }
      await _player.setVolume(_masterVolume);
    } else {
      await _player.setVolume(_masterVolume);
    }
  }

  /// Recovery path called when a playback event stream error occurs mid-playback
  /// or when the 12-second buffering watchdog detects a silent connection stall.
  Future<void> _recoverYouTubePlayback({
    required String videoId,
    required MusicItem track,
    required int retryCount,
    required bool resumePlayback,
    bool ownsRecoveryLock = false,
  }) async {
    if (retryCount == 0 && !ownsRecoveryLock) {
      if (_isRecovering) {
        debugPrint(
            '[Playback] Recovery already in progress for $videoId — ignoring duplicate request');
        return;
      }
      _isRecovering = true;
    }

    try {
      await _executeYouTubeRecovery(
        videoId: videoId,
        track: track,
        retryCount: retryCount,
        resumePlayback: resumePlayback,
      );
    } finally {
      if (retryCount == 0 && !ownsRecoveryLock) {
        _isRecovering = false;
      }
    }
  }

  Future<void> _executeYouTubeRecovery({
    required String videoId,
    required MusicItem track,
    required int retryCount,
    required bool resumePlayback,
  }) async {
    _cancelBufferingWatchdog();
    final token = _activeLoadToken;
    if (retryCount >= _kMaxYouTubeRetries) {
      debugPrint(
        '[Playback] Recovery failed after $retryCount retries for $videoId — non-recoverable',
      );
      _loadedAudioTrackId = null;
      if (token == _activeLoadToken) {
        _isLoadingTrack = false;
      }
      _errorController.add(
        'Playback failed for "${track.title}" after $_kMaxYouTubeRetries retries.',
      );
      playbackState.add(
        playbackState.value
            .copyWith(processingState: AudioProcessingState.error),
      );
      return;
    }

    if (_currentIndex < 0 || _currentIndex >= _queue.length) {
      if (token == _activeLoadToken) _isLoadingTrack = false;
      return;
    }
    if (_resolveEffectiveVideoId(_queue[_currentIndex]) != videoId) {
      if (token == _activeLoadToken) _isLoadingTrack = false;
      debugPrint(
          '[Playback] Aborting recovery: track changed ($videoId vs ${_queue[_currentIndex].id})');
      return;
    }

    debugPrint(
      '[Playback] Recovery attempt ${retryCount + 1}/$_kMaxYouTubeRetries for $videoId (resume=$resumePlayback)',
    );

    final savedPosition = _player.position > Duration.zero
        ? _player.position
        : (_lastValidPosition > Duration.zero
            ? _lastValidPosition
            : Duration.zero);

    try {
      _isLoadingTrack = true;
      _pushPlaybackState(
          playerState: PlayerState(resumePlayback, ProcessingState.buffering));
      final fresh = await YouTubeAudioService()
          .getAudioStream(videoId, forceRefresh: true);

      if (token != _activeLoadToken) {
        debugPrint(
            '[Playback] Recovery discarded: superseded by newer track (token $token vs $_activeLoadToken)');
        return;
      }

      if (_currentIndex < 0 ||
          _currentIndex >= _queue.length ||
          _resolveEffectiveVideoId(_queue[_currentIndex]) != videoId) {
        _isLoadingTrack = false;
        return;
      }

      if (fresh == null || fresh.url.isEmpty) {
        _isLoadingTrack = false;
        debugPrint(
            '[YouTubeResolver] Fresh URL still null on retry ${retryCount + 1}');
        await _executeYouTubeRecovery(
          videoId: videoId,
          track: track,
          retryCount: retryCount + 1,
          resumePlayback: resumePlayback,
        );
        return;
      }

      await _setAudioSourceUrl(
        fresh.url,
        userAgent: fresh.userAgent,
        clientName: fresh.clientName,
        initialPosition: savedPosition,
      );
      if (token != _activeLoadToken) {
        return;
      }

      _loadedAudioTrackId = track.id;

      if (savedPosition > Duration.zero) {
        _lastValidPosition = savedPosition;
      }
      _isLoadingTrack = false;
      debugPrint(
          '[Playback] Recovery succeeded: audio source reloaded for $videoId at ${savedPosition.inSeconds}s');

      if (resumePlayback && !_userExplicitlyPaused) {
        await play();
        debugPrint('[Playback] Playback resumed after recovery for $videoId');
      }
    } catch (e) {
      if (token != _activeLoadToken) return;
      _isLoadingTrack = false;
      debugPrint(
          '[Playback] Recovery error (attempt ${retryCount + 1}) for $videoId: $e');
      await _executeYouTubeRecovery(
        videoId: videoId,
        track: track,
        retryCount: retryCount + 1,
        resumePlayback: resumePlayback,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Buffering Watchdog (Stall Detection & Recovery)
  // ---------------------------------------------------------------------------

  void _startBufferingWatchdog() {
    if (_bufferingWatchdogTimer != null && _bufferingWatchdogTimer!.isActive) {
      return;
    }
    _cancelBufferingWatchdog();
    if (_userExplicitlyPaused || _isLoadingTrack || _isRecovering) return;
    if (_currentIndex < 0 || _currentIndex >= _queue.length) return;

    final currentTrack = _queue[_currentIndex];
    if (!currentTrack.isYoutube) return;

    _bufferingTrackId = currentTrack.id;
    _bufferingStartToken = _activeLoadToken;
    _bufferingStartPosition = _player.position > Duration.zero
        ? _player.position
        : (_lastValidPosition > Duration.zero
            ? _lastValidPosition
            : Duration.zero);

    debugPrint(
      '[PlaybackWatchdog] Buffering stall watchdog scheduled for "${currentTrack.title}" '
      '(timeout: ${_kBufferingWatchdogTimeout.inSeconds}s, at ${_bufferingStartPosition?.inSeconds}s)',
    );

    _bufferingWatchdogTimer = Timer(_kBufferingWatchdogTimeout, () async {
      await _onBufferingWatchdogFired();
    });
  }

  void _cancelBufferingWatchdog() {
    if (_bufferingWatchdogTimer != null) {
      _bufferingWatchdogTimer?.cancel();
      _bufferingWatchdogTimer = null;
      debugPrint('[PlaybackWatchdog] Buffering watchdog cancelled');
    }
    _bufferingStartPosition = null;
    _bufferingTrackId = null;
    _bufferingStartToken = null;
  }

  Future<void> _onBufferingWatchdogFired() async {
    _bufferingWatchdogTimer = null;

    if (_userExplicitlyPaused) {
      debugPrint(
          '[PlaybackWatchdog] Stalled buffering ignored: user explicitly paused');
      return;
    }

    if (_isRecovering || _isLoadingTrack) {
      debugPrint(
          '[PlaybackWatchdog] Stalled buffering ignored: recovery or track load already in progress');
      return;
    }

    if (_currentIndex < 0 || _currentIndex >= _queue.length) return;
    final currentTrack = _queue[_currentIndex];
    if (_bufferingTrackId != currentTrack.id ||
        _bufferingStartToken != _activeLoadToken) {
      debugPrint(
          '[PlaybackWatchdog] Stalled buffering ignored: track changed since buffering started');
      return;
    }

    final isStillBuffering = _player.processingState ==
            ProcessingState.buffering ||
        playbackState.value.processingState == AudioProcessingState.buffering;
    if (!isStillBuffering) {
      debugPrint(
          '[PlaybackWatchdog] Stalled buffering ignored: player is no longer buffering');
      return;
    }

    final currentPos = _player.position;
    if (_bufferingStartPosition != null &&
        (currentPos - _bufferingStartPosition!).abs() >
            const Duration(seconds: 1)) {
      debugPrint(
          '[PlaybackWatchdog] Stalled buffering ignored: position progressed while buffering');
      return;
    }

    if (currentTrack.isYoutube) {
      final videoId = _resolveEffectiveVideoId(currentTrack);
      debugPrint(
        '[PlaybackWatchdog] Buffering stall detected (>12s) on "$videoId" at '
        '${_bufferingStartPosition?.inSeconds}s — initiating automatic stream recovery',
      );
      YouTubeAudioService().invalidateCache(videoId);
      await _recoverYouTubePlayback(
        videoId: videoId,
        track: currentTrack,
        retryCount: 0,
        resumePlayback: true,
      );
    }
  }

  // ---------------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------------

  void _bindResolvedSourceId(MusicItem track, String resolvedVideoId) {
    _resolvedVideoIdByTrackId[track.id] = resolvedVideoId;
    if (track is Track &&
        _currentIndex >= 0 &&
        _currentIndex < _queue.length &&
        _queue[_currentIndex].id == track.id) {
      _queue[_currentIndex] = track.copyWith(sourceId: resolvedVideoId);
    }
    onPlaybackSourceResolved?.call(track.id, resolvedVideoId);
  }

  String _resolveEffectiveVideoId(MusicItem track) {
    final extracted = _extractYouTubeVideoId(track.id);
    if (PlaybackSourceResolver.isValidYouTubeVideoId(extracted)) {
      return extracted;
    }
    if (track is Track &&
        track.sourceId != null &&
        PlaybackSourceResolver.isValidYouTubeVideoId(track.sourceId!)) {
      return track.sourceId!;
    }
    final mapped = _resolvedVideoIdByTrackId[track.id];
    if (mapped != null &&
        PlaybackSourceResolver.isValidYouTubeVideoId(mapped)) {
      return mapped;
    }
    return extracted;
  }

  String _extractYouTubeVideoId(String trackId) {
    var id = trackId.trim();
    if (id.startsWith('youtube_')) {
      id = id.substring('youtube_'.length);
    }
    if (id.contains('watch?v=')) {
      id = Uri.tryParse(id)?.queryParameters['v'] ?? id;
    } else if (id.contains('youtu.be/')) {
      final segs = Uri.tryParse(id)?.pathSegments ?? [];
      if (segs.isNotEmpty) id = segs.last;
    }
    return id;
  }

  MediaItem _trackToMediaItem(MusicItem track, {Duration? overrideDuration}) {
    Uri? artUri;
    String rawImg = track.imageUrl.trim();
    if (rawImg.isEmpty && track.id.startsWith('youtube_')) {
      final ytId = _extractYouTubeVideoId(track.id);
      if (ytId.length == 11) {
        rawImg = 'https://i.ytimg.com/vi/$ytId/hqdefault.jpg';
      }
    }
    if (rawImg.isNotEmpty) {
      if (rawImg.startsWith('http://') || rawImg.startsWith('https://')) {
        artUri = Uri.parse(rawImg);
      } else {
        artUri = Uri.file(rawImg);
      }
    }

    Duration? effectiveDuration;
    // 1. Explicit caller override (e.g. freshly resolved from player/stream)
    if (overrideDuration != null && overrideDuration > Duration.zero) {
      effectiveDuration = overrideDuration;
    }
    // 2. Active player container duration ONLY if this exact track is currently loaded
    else if (!_isLoadingTrack &&
        _loadedAudioTrackId != null &&
        isSameTrackId(_loadedAudioTrackId, track.id) &&
        _player.duration != null &&
        _player.duration! > Duration.zero) {
      effectiveDuration = _player.duration;
    }
    // 3. Genuine duration from track (excluding any placeholder '3:30', '03:30', '0:00', or '00:00')
    else if (track.duration.trim().isNotEmpty) {
      final rawDur = track.duration.trim();
      final isPlaceholder = rawDur == '3:30' ||
          rawDur == '03:30' ||
          rawDur == '0:00' ||
          rawDur == '00:00' ||
          rawDur == '00:00:00' ||
          rawDur.startsWith('3:30') ||
          rawDur.startsWith('03:30');
      if (!isPlaceholder) {
        final parts = rawDur.split(':');
        Duration? parsed;
        if (parts.length == 2) {
          final m = int.tryParse(parts[0]);
          final s = int.tryParse(parts[1]);
          if (m != null && s != null) parsed = Duration(minutes: m, seconds: s);
        } else if (parts.length == 3) {
          final h = int.tryParse(parts[0]);
          final m = int.tryParse(parts[1]);
          final s = int.tryParse(parts[2]);
          if (h != null && m != null && s != null)
            parsed = Duration(hours: h, minutes: m, seconds: s);
        }
        if (parsed != null &&
            parsed > Duration.zero &&
            parsed != const Duration(minutes: 3, seconds: 30)) {
          effectiveDuration = parsed;
        }
      }
    }
    // Note: If track duration is a placeholder or unknown, effectiveDuration remains null
    // until player ground truth is resolved. This prevents Android notification progress
    // from prematurely locking to 3:30.

    String albumTitle = 'Miee Music';
    if (track is Track &&
        track.albumName != null &&
        track.albumName!.isNotEmpty) {
      albumTitle = track.albumName!;
    } else if (track is MediaSong && track.album.isNotEmpty) {
      albumTitle = track.album;
    }

    return MediaItem(
      id: track.id,
      title: track.displayTitle,
      artist: track.artist,
      album: albumTitle,
      duration: effectiveDuration,
      artUri: artUri,
      extras: {'filePath': track.filePath},
    );
  }

  /// Dynamically updates the active MediaItem's album artwork URL without interrupting playback.
  /// This ensures Android lock screen and notification shade reflect verified external album art.
  void updateActiveMediaItemArtwork(String trackId, String artworkUrl) {
    if (artworkUrl.isEmpty) return;
    final current = mediaItem.value;
    if (current == null) return;
    final cleanId = _extractYouTubeVideoId(trackId);
    final currentClean = _extractYouTubeVideoId(current.id);
    if (current.id == trackId ||
        (cleanId.isNotEmpty && cleanId == currentClean)) {
      Uri? newArtUri;
      if (artworkUrl.startsWith('http://') ||
          artworkUrl.startsWith('https://')) {
        newArtUri = Uri.parse(artworkUrl);
      } else {
        newArtUri = Uri.file(artworkUrl);
      }
      if (newArtUri != current.artUri) {
        mediaItem.add(current.copyWith(artUri: newArtUri));
        debugPrint(
            '[ArtworkDiag] Updated Android MediaItem artUri dynamically to: $artworkUrl');
      }
    }
  }

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    debugPrint('[AudioHandler] customAction received from system: $name');
    switch (name) {
      case 'toggleShuffle':
        final current = _player.shuffleModeEnabled;
        await setShuffleMode(current
            ? AudioServiceShuffleMode.none
            : AudioServiceShuffleMode.all);
        break;
      case 'cycleRepeat':
        final current = _loopMode;
        AudioServiceRepeatMode nextMode;
        if (current == LoopMode.off) {
          nextMode = AudioServiceRepeatMode.one;
        } else if (current == LoopMode.one) {
          nextMode = AudioServiceRepeatMode.all;
        } else {
          nextMode = AudioServiceRepeatMode.none;
        }
        await setRepeatMode(nextMode);
        break;
      default:
        await super.customAction(name, extras);
    }
  }

  // ---------------------------------------------------------------------------
  // BaseAudioHandler overrides
  // ---------------------------------------------------------------------------

  @override
  Future<void> play() async {
    _playInterrupted = false;
    _userExplicitlyPaused = false;
    if (_currentIndex < 0 || _currentIndex >= _queue.length) {
      debugPrint('[Playback] play() ignored: queue is empty or index invalid');
      return;
    }
    final playToken = _activeLoadToken;
    final current = _queue[_currentIndex];
    if (_loadedAudioTrackId == null ||
        !isSameTrackId(_loadedAudioTrackId, current.id)) {
      debugPrint(
        '[Playback] play() unblocking: active track "${current.title}" (${current.id}) '
        'is not prepared in player (loaded: $_loadedAudioTrackId) — reloading from lastValidPosition: ${_lastValidPosition.inSeconds}s',
      );
      final loaded = await _loadCurrentTrack(
        initialPosition: _lastValidPosition,
        reason: 'play_reload',
      );
      if (!loaded) {
        debugPrint(
            '[Playback] play() aborted: track load failed or superseded');
        return;
      }
      final postLoadToken = _activeLoadToken;
      if (_supportsAudioSession) {
        try {
          final session = await AudioSession.instance;
          await session.setActive(true);
        } catch (_) {}
      }
      if (postLoadToken != _activeLoadToken) {
        debugPrint(
            '[Playback] play() aborted: superseded during AudioSession activation');
        return;
      }
      await _player.play();
      _emitCurrentPlayerState();
      return;
    }
    try {
      if (_supportsAudioSession) {
        try {
          final session = await AudioSession.instance;
          await session.setActive(true);
        } catch (_) {}
      }
      if (playToken != _activeLoadToken) {
        debugPrint(
            '[Playback] play() aborted: superseded before start ($playToken vs $_activeLoadToken)');
        return;
      }
      await _player.play();
      debugPrint('[Playback] play() called for ${current.title}');
    } catch (e, stack) {
      debugPrint('[Playback] play() failed: $e');
      if (kDebugMode) debugPrintStack(stackTrace: stack);
      _errorController.add(e.toString().replaceFirst('Exception: ', ''));
      rethrow;
    }
  }

  @override
  Future<void> pause() async {
    _logDiagnosticTransition('APP_PAUSE_CALLED', includeStack: true);
    _cancelBufferingWatchdog();
    _playInterrupted = false;
    _userExplicitlyPaused = true;
    if (_player.position > Duration.zero) {
      _lastValidPosition = _player.position;
    }
    await _player.pause();
    debugPrint(
        '[Playback] pause() called (userExplicitlyPaused=true, lastValidPos=${_lastValidPosition.inSeconds}s)');
  }

  @override
  Future<void> stop() async {
    _logDiagnosticTransition('APP_STOP_CALLED', includeStack: true);
    _cancelBufferingWatchdog();
    _playInterrupted = false;
    _userExplicitlyPaused = true;
    _loadedAudioTrackId = null;
    await _player.stop();
    _pushPlaybackState(playerState: PlayerState(false, ProcessingState.idle));
    debugPrint('[Playback] stop() called');
  }

  @override
  Future<void> seek(Duration position) async {
    _cancelBufferingWatchdog();
    _lastValidPosition = position;
    if (position == Duration.zero) {
      _lastHandledCompletionToken = -1;
    }
    await _player.seek(position);
    _pushPlaybackState();
    debugPrint('[Playback] seek(${position.inSeconds}s)');
  }

  Future<void> setVolume(double volume) async {
    _masterVolume = volume.clamp(0.0, 1.0);
    await _player.setVolume(_masterVolume);
  }

  double get volume => _player.volume;

  /// Smoothly fades out active audio over [duration] and pauses the player,
  /// preventing jarring clicks or sudden cuts when switching songs.
  Future<void> fadeOutAndPause({
    Duration duration = const Duration(milliseconds: 180),
  }) async {
    _logDiagnosticTransition('APP_FADEOUT_AND_PAUSE_CALLED',
        includeStack: true);
    if (!_player.playing) {
      try {
        await _player.pause();
      } catch (_) {}
      return;
    }

    try {
      final initialVolume = _player.volume;
      if (initialVolume <= 0.05) {
        await _player.pause();
        return;
      }
      const steps = 6;
      final stepDelay = Duration(
        milliseconds: (duration.inMilliseconds / steps).round().clamp(10, 40),
      );
      final stepSize = initialVolume / steps;

      for (int i = 1; i <= steps; i++) {
        final targetVol = (initialVolume - (stepSize * i)).clamp(0.0, 1.0);
        await _player.setVolume(targetVol);
        await Future<void>.delayed(stepDelay);
      }
      await _player.pause();
      // Restore volume so the upcoming track starts at proper level
      await _player.setVolume(initialVolume);
    } catch (_) {
      try {
        await _player.pause();
      } catch (_) {}
    }
  }

  Future<void> _loadAndPlayCurrentTrack(String callerLabel) async {
    try {
      final loaded = await _loadCurrentTrack(reason: callerLabel);
      if (loaded) {
        await play();
      } else {
        debugPrint(
            '[Queue] $callerLabel skipped play(): load was superseded or aborted');
      }
    } catch (e) {
      debugPrint('[Queue] $callerLabel failed: $e');
    }
  }

  @override
  Future<void> skipToNext({bool fromCompletion = false}) async {
    if (_isSkippingNext) {
      if (fromCompletion || !_isCompletionSkip) {
        debugPrint('[Queue] skipToNext ignored: already in progress');
        _logDiagnosticTransition('SKIP_TO_NEXT_IGNORED_CONCURRENT');
        return;
      }
      // Manual skip pressed while an automatic completion transition is loading:
      // supersede the in-flight completion load and advance immediately.
      _activeLoadToken++;
      _releaseActiveResolution();
      debugPrint(
          '[Queue] Manual skipToNext superseding in-flight completion transition');
    }
    final skipToken = ++_activeSkipToken;
    _isSkippingNext = true;
    _isCompletionSkip = fromCompletion;
    try {
      _playInterrupted = false;
      if (_queue.isEmpty) return;
      if (!fromCompletion &&
          _player.playing &&
          _player.processingState != ProcessingState.completed) {
        await fadeOutAndPause(duration: const Duration(milliseconds: 140));
      }

      // If approaching the end of the queue and dynamic expansion is enabled,
      // notify the queue expansion listener in background.
      final canExpandQueue = !_isRoomListener &&
          _loopMode == LoopMode.off &&
          onQueueApproachingEnd != null;
      if (canExpandQueue && _currentIndex >= _queue.length - 3) {
        unawaited(onQueueApproachingEnd!());
      }

      final indexBefore = _currentIndex;
      if (_currentIndex < _queue.length - 1) {
        _currentIndex++;
        final nextTrack = _queue[_currentIndex];
        _logDiagnosticTransition(
          'SKIP_TO_NEXT',
          extra:
              'fromCompletion=$fromCompletion,indexBefore=$indexBefore,indexAfter=$_currentIndex,nextTrackId=${nextTrack.id}',
        );
        debugPrint('[Queue] skipToNext → index $_currentIndex');
        await _preloader.prioritizeImmediatePlayback(
          () => _loadAndPlayCurrentTrack(
              fromCompletion ? 'completion_skipToNext' : 'manual_skipToNext'),
        );
      } else if (_loopMode == LoopMode.all && _queue.isNotEmpty) {
        _currentIndex = 0;
        final nextTrack = _queue[_currentIndex];
        _logDiagnosticTransition(
          'SKIP_TO_NEXT',
          extra:
              'fromCompletion=$fromCompletion,indexBefore=$indexBefore,indexAfter=0,nextTrackId=${nextTrack.id},wrap=true',
        );
        debugPrint('[Queue] skipToNext: LoopMode.all wrap-around → index 0');
        await _preloader.prioritizeImmediatePlayback(
          () => _loadAndPlayCurrentTrack(fromCompletion
              ? 'completion_skipToNext_wrap'
              : 'manual_skipToNext_wrap'),
        );
      } else if (canExpandQueue) {
        // At the end of queue: await dynamic expansion before giving up
        debugPrint(
            '[Queue] skipToNext: at last track, awaiting dynamic queue replenishment...');
        try {
          await onQueueApproachingEnd!();
        } catch (e) {
          debugPrint('[Queue] onQueueApproachingEnd failed: $e');
        }
        if (_currentIndex < _queue.length - 1) {
          _currentIndex++;
          final nextTrack = _queue[_currentIndex];
          _logDiagnosticTransition(
            'SKIP_TO_NEXT',
            extra:
                'fromCompletion=$fromCompletion,indexBefore=$indexBefore,indexAfter=$_currentIndex,nextTrackId=${nextTrack.id},expanded=true',
          );
          debugPrint(
              '[Queue] skipToNext: queue expanded successfully → advancing to index $_currentIndex');
          await _preloader.prioritizeImmediatePlayback(
            () => _loadAndPlayCurrentTrack(fromCompletion
                ? 'completion_skipToNext_expanded'
                : 'manual_skipToNext_expanded'),
          );
          return;
        }

        _logDiagnosticTransition(
          'SKIP_TO_NEXT_QUEUE_END',
          extra:
              'fromCompletion=$fromCompletion,indexBefore=$indexBefore,indexAfter=$_currentIndex,nextTrackId=none',
        );
        debugPrint('[Queue] skipToNext: no further tracks available, stopping');
        _loadedAudioTrackId = null;
        _lastValidPosition = Duration.zero;
        await _player.stop();
      } else {
        _logDiagnosticTransition(
          'SKIP_TO_NEXT_QUEUE_END',
          extra:
              'fromCompletion=$fromCompletion,indexBefore=$indexBefore,indexAfter=$_currentIndex,nextTrackId=none',
        );
        debugPrint('[Queue] skipToNext: already at last track, stopping');
        _loadedAudioTrackId = null;
        _lastValidPosition = Duration.zero;
        await _player.stop();
      }
    } finally {
      if (skipToken == _activeSkipToken) {
        _isSkippingNext = false;
        _isCompletionSkip = false;
      }
    }
  }

  @override
  Future<void> skipToPrevious() async {
    _playInterrupted = false;
    if (_queue.isEmpty) return;
    if (_player.position.inSeconds > 3) {
      await _player.seek(Duration.zero);
      debugPrint('[Queue] skipToPrevious: position >3s, seeking to start');
      return;
    }
    if (_currentIndex > 0) {
      if (_player.playing &&
          _player.processingState != ProcessingState.completed) {
        await fadeOutAndPause(duration: const Duration(milliseconds: 140));
      }
      _currentIndex--;
      debugPrint('[Queue] skipToPrevious → index $_currentIndex');
      await _preloader.prioritizeImmediatePlayback(
        () => _loadAndPlayCurrentTrack('skipToPrevious'),
      );
    } else if (_loopMode == LoopMode.all && _queue.isNotEmpty) {
      _currentIndex = _queue.length - 1;
      debugPrint(
          '[Queue] skipToPrevious: LoopMode.all wrap-around → index $_currentIndex');
      await _preloader.prioritizeImmediatePlayback(
        () => _loadAndPlayCurrentTrack('skipToPrevious wrap'),
      );
    } else {
      await _player.seek(Duration.zero);
      debugPrint(
          '[Queue] skipToPrevious: already at first track, seeking to start');
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    _playInterrupted = false;
    if (index < 0 || index >= _queue.length) return;
    _currentIndex = index;
    debugPrint('[Queue] skipToQueueItem → index $index');
    await _loadAndPlayCurrentTrack('skipToQueueItem');
  }

  @override
  Future<void> fastForward() async {
    final target = _player.position + _kSkipDuration;
    final duration = _player.duration ?? Duration.zero;
    final pos = target < duration ? target : duration;
    _lastValidPosition = pos;
    await _player.seek(pos);
  }

  @override
  Future<void> rewind() async {
    final target = _player.position - _kSkipDuration;
    final pos = target > Duration.zero ? target : Duration.zero;
    _lastValidPosition = pos;
    await _player.seek(pos);
  }

  int _repeatOneRemaining = 0;

  Future<void> _syncEngineLoopMode() async {
    // User-defined Miee semantics:
    // - LoopMode.all continuously loops the current track natively.
    // - LoopMode.one replays once via completion handler, then advances.
    final targetEngineMode =
        (_loopMode == LoopMode.all && !_sleepStopAfterCurrentTrack)
            ? LoopMode.one
            : LoopMode.off;
    if (_player.loopMode != targetEngineMode) {
      await _player.setLoopMode(targetEngineMode);
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    final LoopMode loopMode;
    final AudioServiceRepeatMode canonicalServiceMode;
    switch (repeatMode) {
      case AudioServiceRepeatMode.none:
        loopMode = LoopMode.off;
        canonicalServiceMode = AudioServiceRepeatMode.none;
        _repeatOneRemaining = 0;
        break;
      case AudioServiceRepeatMode.one:
        loopMode = LoopMode.one;
        canonicalServiceMode = AudioServiceRepeatMode.one;
        _repeatOneRemaining = 1;
        break;
      case AudioServiceRepeatMode.all:
      case AudioServiceRepeatMode.group:
        loopMode = LoopMode.all;
        canonicalServiceMode = AudioServiceRepeatMode.all;
        _repeatOneRemaining = 0;
        break;
    }
    _loopMode = loopMode;
    final syncToken = ++_repeatSyncToken;
    await _syncEngineLoopMode();
    if (syncToken != _repeatSyncToken) {
      return;
    }
    _pushPlaybackState();
    if (playbackState.value.repeatMode != canonicalServiceMode) {
      playbackState.add(
        playbackState.value.copyWith(repeatMode: canonicalServiceMode),
      );
    }
    debugPrint('[Playback] Repeat mode set to $canonicalServiceMode');
    _syncRollingPreload();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enabled = shuffleMode != AudioServiceShuffleMode.none;
    await _player.setShuffleModeEnabled(enabled);
    playbackState.add(playbackState.value.copyWith(shuffleMode: shuffleMode));
    debugPrint('[Playback] Shuffle mode set to $shuffleMode');
    _syncRollingPreload();
  }

  // ---------------------------------------------------------------------------
  // Exposed streams and getters (used by PlayerController)
  // ---------------------------------------------------------------------------

  void _emitCurrentPlayerState() {
    if (!_playerStateController.isClosed) {
      _playerStateController
          .add(PlayerState(_player.playing, _player.processingState));
    }
  }

  PlayerState get currentPlayerState =>
      PlayerState(_player.playing, _player.processingState);

  Stream<PlayerState> get playerStateStream => _playerStateController.stream;
  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<Duration> get bufferedPositionStream => _player.bufferedPositionStream;
  bool get isPlaying => _player.playing;
  Duration get position => _player.position;
  int get currentIndex => _currentIndex;
  List<MusicItem> get currentQueue => List.unmodifiable(_queue);

  void jumpToIndex(int index) {
    if (index >= 0 && index < _queue.length) {
      _currentIndex = index;
    }
  }

  @visibleForTesting
  MediaItem trackToMediaItemForTesting(MusicItem track,
          {Duration? overrideDuration}) =>
      _trackToMediaItem(track, overrideDuration: overrideDuration);

  @visibleForTesting
  void onDurationChangedForTesting(Duration? duration) =>
      _onDurationChanged(duration);

  @visibleForTesting
  void onPlayerStateChangedForTesting(PlayerState state) =>
      _onPlayerStateChanged(state);

  @visibleForTesting
  bool get stopAfterCurrentTrackForTesting => _sleepStopAfterCurrentTrack;

  @visibleForTesting
  Future<void> triggerSleepTimerExpirationForTesting() =>
      _onSleepTimerExpired();

  @override
  Future<void> onTaskRemoved() async {
    _logDiagnosticTransition('ON_TASK_REMOVED_STOP', includeStack: true);
    return stop();
  }

  Future<void> disposeHandler() async {
    _activeLoadToken++;
    _releaseActiveResolution();
    _cancelBufferingWatchdog();
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    await _sleepTimerStateController.close();
    await _preloader.dispose();
    await _playerStateSub?.cancel();
    await _positionSub?.cancel();
    await _durationSub?.cancel();
    await _playbackEventSub?.cancel();
    await _playerErrorSub?.cancel();
    await _interruptionSub?.cancel();
    await _becomingNoisySub?.cancel();
    await _errorController.close();
    await _playerStateController.close();
    await _player.dispose();
    debugPrint('[AudioHandler] Disposed');
  }
}
