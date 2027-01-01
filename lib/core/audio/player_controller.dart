import 'dart:async';

import 'package:audio_service/audio_service.dart' hide PlaybackState;
import 'package:audio_service/audio_service.dart' as audio_service
    show PlaybackState;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';

import '../../shared/models/music_item.dart';
import '../../shared/models/track.dart';
import 'audio_handler.dart';
import 'playback_state.dart';
import 'queue_manager.dart';
import '../../features/media/providers/media_providers.dart';
import '../../features/media/domain/models.dart';
import '../../features/youtube/providers/youtube_providers.dart';
import '../../features/youtube/domain/youtube_model.dart';
import '../../features/youtube/domain/music_result_classifier.dart';
import '../../features/search/domain/search_deduplicator.dart';
import '../../features/library/providers/cloud_library_providers.dart';
import '../../features/library/providers/library_providers.dart';
import '../../features/auth/providers/auth_providers.dart';
import '../../features/history/providers/history_providers.dart';
import '../../features/recommendations/data/radio_service.dart';
import '../../features/recommendations/data/recommendation_service.dart';
import '../../features/recommendations/domain/recommendation_session.dart';
import '../../features/recommendations/providers/recommendation_providers.dart';
import '../../features/profile/providers/profile_providers.dart';
import '../../features/wrapped/data/playback_analytics_tracker.dart';
import '../../features/onboarding/domain/artist_model.dart';
import '../../features/artwork/presentation/artwork_providers.dart';
import '../../features/artwork/domain/artwork_query.dart';
import '../../features/artwork/domain/artwork_source.dart';
import '../../features/search/data/playback_source_resolver.dart';

import 'playback_diagnostics.dart';
import 'queue_diagnostics.dart';

/// Single orchestrator bridging [MieeAudioHandler] with unified Riverpod state.
///
/// CRITICAL DESIGN CONTRACT:
/// [MieeAudioHandler] owns [ProcessingState.completed] and advances the queue
/// via [skipToNext] internally. [PlayerController] must NOT also handle
/// completed → next, as that causes a double-skip (two tracks are skipped).
///
/// [PlayerController] only handles:
/// - RepeatMode.one on completed (seek + play, no skip)
/// - RepeatMode.all wrap-around only when handler signals end-of-queue
class PlayerController extends StateNotifier<PlaybackState> {
  final MieeAudioHandler _handler;
  final QueueManager _queueManager;
  final Ref _ref;
  final PlaybackSourceResolver _sourceResolver;
  late final PlaybackAnalyticsTracker _analyticsTracker;

  /// Monotonically increasing token to ignore stale async playTrack calls.
  int _playRequestToken = 0;

  /// Monotonically increasing token to ignore stale async recommendation queue responses.
  int _queueGenerationToken = 0;
  int get queueGenerationToken => _queueGenerationToken;

  /// Guard to prevent concurrent or duplicate in-flight queue expansion operations.
  bool _isExpandingQueue = false;
  Completer<void>? _expandingCompleter;
  String? _lastExpandedQueueKey;
  bool _isRadioSessionActive = false;

  /// Marks whether a Song/Artist Radio session currently owns queue expansion
  /// so generic autoplay never hijacks or replaces an active Radio queue.
  void setRadioSessionActive(bool active) {
    _isRadioSessionActive = active;
  }

  /// Active artist name if the current queue represents an artist's songs.
  String? _activeArtistContext;
  String? get activeArtistContext => _activeArtistContext;

  /// Current pagination page for the active artist listening session.
  int _artistContinuationPage = 1;
  int get artistContinuationPage => _artistContinuationPage;

  /// Whether the provider still has more tracks for the active artist session.
  bool _hasMoreArtistTracks = true;
  bool get hasMoreArtistTracks => _hasMoreArtistTracks;

  @visibleForTesting
  bool get isExpandingQueueForTesting => _isExpandingQueue;

  @visibleForTesting
  int get artistContinuationPageForTesting => _artistContinuationPage;

  @visibleForTesting
  bool get hasMoreArtistTracksForTesting => _hasMoreArtistTracks;

  @visibleForTesting
  void setArtistContextForTesting(String? artist,
      {int page = 1, bool hasMore = true}) {
    _activeArtistContext = artist;
    _artistContinuationPage = page;
    _hasMoreArtistTracks = hasMore;
  }

  String? _lastRecordedTrackKey;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<Duration>? _bufferedSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<MediaItem?>? _mediaItemSub;
  StreamSubscription<String>? _errorSub;
  StreamSubscription<audio_service.PlaybackState>? _playbackStateSub;
  Future<void> _repeatSyncChain = Future.value();
  int _repeatPendingCount = 0;

  PlayerController(
    this._handler,
    this._queueManager,
    this._ref, {
    PlaybackSourceResolver? sourceResolver,
  })  : _sourceResolver = sourceResolver ?? PlaybackSourceResolver(),
        super(PlaybackState.initial()) {
    _init();
  }

  String _normalizeTrackId(String id) {
    return id.startsWith('youtube_') ? id.replaceFirst('youtube_', '') : id;
  }

  void _init() {
    try {
      final queueRepo = _ref.read(queueStateRepositoryProvider);
      final snapshot = queueRepo.loadSnapshot();
      if (snapshot != null && snapshot.queue.isNotEmpty) {
        final restoredTracks = snapshot.queue.map((m) => m.toTrack()).toList();
        _queueManager.setQueue(restoredTracks,
            startIndex: snapshot.currentIndex);
        QueueDiagnostics.logQueueCreation(
          reason: 'Snapshot restore after app restart',
          tracks: restoredTracks,
          startIndex: snapshot.currentIndex,
        );
        final current = _queueManager.currentTrack;
        final repeat = snapshot.repeatMode == 'one'
            ? RepeatMode.one
            : (snapshot.repeatMode == 'all' ? RepeatMode.all : RepeatMode.off);
        state = PlaybackState.initial().copyWith(
          currentTrack: current,
          isShuffleEnabled: snapshot.isShuffleEnabled,
          repeatMode: repeat,
          position: Duration(milliseconds: snapshot.positionMs),
          queueVersion: 1,
          queueGenerationStatus: restoredTracks.length > 1
              ? QueueGenerationStatus.ready
              : QueueGenerationStatus.idle,
        );
        final serviceRepeat = _toServiceRepeatMode(repeat);
        unawaited(_enqueueHandlerRepeatMode(serviceRepeat));
      } else {
        _queueManager.setQueue([]);
        state = PlaybackState.initial();
      }
    } catch (e) {
      debugLog('[QueuePersistence] Initial restore error: $e');
      _queueManager.setQueue([]);
      state = PlaybackState.initial();
    }

    // Attach dynamic queue replenishment hook to audio handler
    _handler.onQueueApproachingEnd = () => expandQueueIfNeeded();
    _handler.onPlaybackSourceResolved = (trackId, resolvedVideoId) {
      final normTarget = _normalizeTrackId(trackId);
      final idx = _queueManager.queue
          .indexWhere((t) => _normalizeTrackId(t.id) == normTarget);
      if (idx >= 0) {
        final existing = _queueManager.queue[idx];
        if (existing is Track && existing.sourceId != resolvedVideoId) {
          final updated = existing.copyWith(sourceId: resolvedVideoId);
          _queueManager.replaceTrackAt(idx, updated);
          final isCurrent = state.currentTrack != null &&
              _normalizeTrackId(state.currentTrack!.id) == normTarget;
          state = state.copyWith(
            currentTrack: isCurrent ? updated : state.currentTrack,
            queueVersion: state.queueVersion + 1,
          );
          _persistQueueSnapshot();
        }
      }
    };

    _analyticsTracker = PlaybackAnalyticsTracker(
      historyRepo: _ref.read(listeningHistoryRepositoryProvider),
      getUid: () => _ref.read(currentAuthUserProvider)?.uid,
      onEventRecorded: (uid) {
        if (uid != null && uid.isNotEmpty) {
          _ref.read(tasteProfileRepositoryProvider).invalidateCache(uid);
        }
      },
    );

    // ── Position stream ───────────────────────────────────────────────────────
    // Ignore stale position events emitted while loading/recovering a different
    // track or while an outgoing track is still unwinding.
    _positionSub = _handler.positionStream.listen((pos) {
      if (_handler.isLoadingTrack ||
          _handler.isRecovering ||
          state.status == PlaybackStatus.loading ||
          state.loadingTrackId != null) {
        return;
      }
      final currentTrack = state.currentTrack;
      final loadedId = _handler.loadedAudioTrackId;
      if (currentTrack != null &&
          (loadedId == null || !isSameTrackId(loadedId, currentTrack.id))) {
        return;
      }
      if (state.status == PlaybackStatus.error &&
          _handler.isPlaying &&
          pos > Duration.zero) {
        final currentHandlerTrack = _handler.currentQueue.isNotEmpty &&
                _handler.currentIndex >= 0 &&
                _handler.currentIndex < _handler.currentQueue.length
            ? _handler.currentQueue[_handler.currentIndex]
            : null;
        if (currentHandlerTrack != null &&
            currentTrack != null &&
            _normalizeTrackId(currentHandlerTrack.id) ==
                _normalizeTrackId(currentTrack.id) &&
            loadedId != null &&
            isSameTrackId(loadedId, currentTrack.id)) {
          debugLog(
              '[Playback] Position > 0 for active track while in error state — auto-recovering UI');
          state = state.copyWith(
            status: PlaybackStatus.playing,
            clearErrorMessage: true,
          );
        } else {
          return;
        }
      } else if (state.status == PlaybackStatus.error) {
        return;
      }
      // Guard against transient zero-position emits during buffering or transitions
      if (pos == Duration.zero && state.position > Duration.zero) {
        if (state.status == PlaybackStatus.buffering) {
          return;
        }
      }
      state = state.copyWith(position: pos);
      _analyticsTracker.onPositionUpdated(pos, state.duration);
    });

    // ── Duration stream ───────────────────────────────────────────────────────
    _durationSub = _handler.durationStream.listen((dur) {
      if (dur != null && dur > Duration.zero) {
        // Never allow lingering durations from an unloading/unverified previous
        // track to overwrite the newly selected track's canonical duration.
        if (_handler.isLoadingTrack ||
            _handler.isRecovering ||
            state.status == PlaybackStatus.loading) {
          return;
        }
        final loadedId = _handler.loadedAudioTrackId;
        if (state.loadingTrackId != null &&
            (loadedId == null ||
                !isSameTrackId(loadedId, state.loadingTrackId))) {
          return;
        }
        if (state.currentTrack != null &&
            (loadedId == null ||
                !isSameTrackId(loadedId, state.currentTrack!.id))) {
          return;
        }

        state = state.copyWith(duration: dur);
        // Update currentTrack duration string only when compatible with verified metadata
        if (state.currentTrack != null) {
          final formatted =
              '${dur.inMinutes}:${(dur.inSeconds % 60).toString().padLeft(2, '0')}';
          final curr = state.currentTrack!;
          final currSec =
              MusicResultClassifier.parseDurationSeconds(curr.duration);
          final streamSec = dur.inSeconds;
          final hasVerifiedDur = (curr is Track &&
              (curr.metadataProvider == 'itunes' ||
                  curr.metadataProvider == 'musicbrainz' ||
                  (curr.albumName != null && curr.albumName!.isNotEmpty)));
          final isWithinTol = currSec > 0 && currSec < 90
              ? (streamSec - currSec).abs() <= 15
              : (streamSec - currSec).abs() <= 25;
          final shouldSyncTrackDur =
              currSec <= 0 || !hasVerifiedDur || isWithinTol;

          if (shouldSyncTrackDur && curr.duration != formatted) {
            if (curr is Track) {
              final updated = curr.copyWith(duration: formatted);
              state = state.copyWith(currentTrack: updated);
              final idx = _queueManager.currentIndex;
              if (idx >= 0 && idx < _queueManager.queue.length) {
                _queueManager.replaceTrackAt(idx, updated);
                _persistQueueSnapshot();
              }
            } else if (curr is YouTubeVideo) {
              final updated = curr.copyWith(duration: formatted);
              state = state.copyWith(currentTrack: updated);
              final idx = _queueManager.currentIndex;
              if (idx >= 0 && idx < _queueManager.queue.length) {
                _queueManager.replaceTrackAt(idx, updated);
                _persistQueueSnapshot();
              }
            }
          }
        }
      }
    });

    // ── Buffered position stream ──────────────────────────────────────────────
    _bufferedSub = _handler.bufferedPositionStream.listen((buf) {
      if (_handler.isLoadingTrack ||
          _handler.isRecovering ||
          state.status == PlaybackStatus.loading ||
          state.loadingTrackId != null) {
        return;
      }
      final currentTrack = state.currentTrack;
      final loadedId = _handler.loadedAudioTrackId;
      if (currentTrack != null &&
          (loadedId == null || !isSameTrackId(loadedId, currentTrack.id))) {
        return;
      }
      state = state.copyWith(bufferedPosition: buf);
    });

    // ── Error stream ──────────────────────────────────────────────────────────
    _errorSub = _handler.errorStream.listen((errorMsg) {
      debugLog('[Playback] Error received in controller: $errorMsg');
      state = state.copyWith(
        status: PlaybackStatus.error,
        position: Duration.zero,
        bufferedPosition: Duration.zero,
        errorMessage: errorMsg,
        clearLoadingTrackId: true,
      );
    });

    // ── Handler PlaybackState stream (repeat sync from notification / OS) ─────
    try {
      _playbackStateSub = _handler.playbackState.listen((pbState) {
        if (_repeatPendingCount > 0) return;
        final handlerRepeat = _fromServiceRepeatMode(pbState.repeatMode);
        if (state.repeatMode != handlerRepeat) {
          state = state.copyWith(repeatMode: handlerRepeat);
          _persistQueueSnapshot();
        }
      });
    } catch (_) {
      // Lightweight test fakes may omit audio_service's playbackState stream.
    }

    // ── MediaItem stream (track metadata sync) ────────────────────────────────
    _mediaItemSub = _handler.mediaItem.listen((mediaItem) {
      if (mediaItem != null) {
        // Prevent late mediaItem emissions from a previous track load from
        // clobbering a newer track selection currently resolving in playTrack.
        if (state.loadingTrackId != null &&
            !isSameTrackId(mediaItem.id, state.loadingTrackId)) {
          return;
        }
        if (!_handler.isLoadingTrack &&
            state.status == PlaybackStatus.loading &&
            state.currentTrack != null &&
            !isSameTrackId(mediaItem.id, state.currentTrack!.id)) {
          return;
        }
        final queueList = _queueManager.queue;
        final targetId = _normalizeTrackId(mediaItem.id);
        final index = queueList.indexWhere(
            (t) => t.id == mediaItem.id || _normalizeTrackId(t.id) == targetId);
        if (index >= 0) {
          _queueManager.setIndex(index);
          var track = queueList[index];
          if (mediaItem.duration != null &&
              mediaItem.duration! > Duration.zero) {
            final formatted =
                '${mediaItem.duration!.inMinutes}:${(mediaItem.duration!.inSeconds % 60).toString().padLeft(2, '0')}';
            final currSec =
                MusicResultClassifier.parseDurationSeconds(track.duration);
            final itemSec = mediaItem.duration!.inSeconds;
            final hasVerifiedDur = (track is Track &&
                (track.metadataProvider == 'itunes' ||
                    track.metadataProvider == 'musicbrainz' ||
                    (track.albumName != null && track.albumName!.isNotEmpty)));
            final isWithinTol = currSec > 0 && currSec < 90
                ? (itemSec - currSec).abs() <= 15
                : (itemSec - currSec).abs() <= 25;
            if ((currSec <= 0 || !hasVerifiedDur || isWithinTol) &&
                track.duration != formatted) {
              if (track is Track) {
                track = track.copyWith(duration: formatted);
                _queueManager.replaceTrackAt(index, track);
              } else if (track is YouTubeVideo) {
                track = track.copyWith(duration: formatted);
                _queueManager.replaceTrackAt(index, track);
              }
            }
          }
          final isTrackSwitch = state.currentTrack == null ||
              !isSameTrackId(state.currentTrack!.id, track.id);
          final nextDuration = (mediaItem.duration != null &&
                  mediaItem.duration! > Duration.zero)
              ? mediaItem.duration!
              : (isTrackSwitch
                  ? _parseNonPlaceholderDuration(track.duration)
                  : state.duration);
          final isForLoadedTrack = !_handler.isLoadingTrack &&
              _handler.loadedAudioTrackId != null &&
              isSameTrackId(_handler.loadedAudioTrackId, track.id);
          final handlerPs = _handler.currentPlayerState;
          final reconciledStatus = (isTrackSwitch && _handler.isLoadingTrack)
              ? PlaybackStatus.loading
              : (isForLoadedTrack &&
                      handlerPs.processingState == ProcessingState.ready)
                  ? (handlerPs.playing
                      ? PlaybackStatus.playing
                      : PlaybackStatus.paused)
                  : state.status;
          final clearLoadingFromReconcile = isForLoadedTrack &&
              handlerPs.processingState == ProcessingState.ready;
          state = state.copyWith(
            currentTrack: track,
            position: isTrackSwitch ? Duration.zero : state.position,
            bufferedPosition:
                isTrackSwitch ? Duration.zero : state.bufferedPosition,
            duration: nextDuration,
            status: reconciledStatus,
            loadingTrackId: (isTrackSwitch && _handler.isLoadingTrack)
                ? track.id
                : state.loadingTrackId,
            clearLoadingTrackId: clearLoadingFromReconcile,
          );
          _persistQueueSnapshot();
          _analyticsTracker.onTrackChanged(track);
        }
      }
    });

    // ── PlayerState stream (the authoritative playback state source) ──────────
    _playerStateSub = _handler.playerStateStream.listen((playerState) {
      final isPlaying = playerState.playing;
      final processingState = playerState.processingState;

      final currentTrack = state.currentTrack;
      final loadedId = _handler.loadedAudioTrackId;
      final isForActiveLoadedTrack = currentTrack != null &&
          loadedId != null &&
          isSameTrackId(loadedId, currentTrack.id);

      // Discard stale events emitted while loading or belonging to an outgoing
      // track before the new source has finished preparing.
      if ((_handler.isLoadingTrack || _handler.isRecovering) &&
          (processingState == ProcessingState.buffering ||
              processingState == ProcessingState.ready ||
              processingState == ProcessingState.completed)) {
        return;
      }
      if (state.loadingTrackId != null &&
          !isForActiveLoadedTrack &&
          processingState != ProcessingState.loading) {
        return;
      }
      if (currentTrack != null &&
          !isForActiveLoadedTrack &&
          (processingState == ProcessingState.buffering ||
              processingState == ProcessingState.ready ||
              processingState == ProcessingState.completed)) {
        return;
      }
      if (state.status == PlaybackStatus.error &&
          processingState == ProcessingState.idle &&
          loadedId == null &&
          state.errorMessage != null &&
          state.errorMessage!.isNotEmpty) {
        return;
      }

      PlaybackStatus status;
      switch (processingState) {
        case ProcessingState.idle:
          status = PlaybackStatus.idle;
          break;
        case ProcessingState.loading:
          status = PlaybackStatus.loading;
          break;
        case ProcessingState.buffering:
          status = PlaybackStatus.buffering;
          break;
        case ProcessingState.ready:
          status = isPlaying ? PlaybackStatus.playing : PlaybackStatus.paused;
          break;
        case ProcessingState.completed:
          status = PlaybackStatus.completed;
          break;
      }

      final isHealthy = status == PlaybackStatus.playing ||
          status == PlaybackStatus.buffering ||
          status == PlaybackStatus.paused;

      final clearLoading = status == PlaybackStatus.playing ||
          status == PlaybackStatus.paused ||
          status == PlaybackStatus.completed ||
          status == PlaybackStatus.error;

      state = state.copyWith(
        status: status,
        // Clear any stale error message when playback is healthy
        clearErrorMessage: isHealthy,
        clearLoadingTrackId: clearLoading,
      );
      if (status == PlaybackStatus.playing &&
          currentTrack != null &&
          isForActiveLoadedTrack &&
          !_handler.isLoadingTrack) {
        final trackKey =
            '${_normalizeTrackId(currentTrack.id)}|${currentTrack.title.trim().toLowerCase()}|${currentTrack.artist.trim().toLowerCase()}';
        if (_lastRecordedTrackKey != trackKey) {
          _lastRecordedTrackKey = trackKey;
          _recordRecentlyPlayed(currentTrack);
        }
        _maybeTriggerProactiveQueueExpansion(currentTrack);
      }
      _analyticsTracker.onPlaybackStatusChanged(status, state.currentTrack);

      // ── Completion handling ───────────────────────────────────────────────
      // IMPORTANT: MieeAudioHandler owns ProcessingState.completed for all
      // repeat modes (off, all, and one) and advances/repeats internally.
      // PlayerController must NOT also call next() or seek()+play() here,
      // as that races with in-flight handler transitions and can reload the
      // completed track from 0:00.
    });
  }

  // ── Queue management ─────────────────────────────────────────────────────

  void setQueue(List<MusicItem> tracks,
      {int startIndex = 0, String? playingFrom}) {
    _queueGenerationToken++;

    // Track artist context if playing an artist session
    if (playingFrom != null && playingFrom.startsWith('Artist: ')) {
      _activeArtistContext = playingFrom.replaceFirst('Artist: ', '').trim();
    } else if (tracks.length > 1 &&
        tracks.every((t) =>
            t.artist.trim().toLowerCase() ==
            tracks.first.artist.trim().toLowerCase())) {
      _activeArtistContext = tracks.first.artist.trim();
    } else {
      _activeArtistContext = null;
    }

    _artistContinuationPage = 1;
    _hasMoreArtistTracks = true;
    _isExpandingQueue = false;
    _expandingCompleter = null;
    _lastExpandedQueueKey = null;
    _isRadioSessionActive = playingFrom != null &&
        (playingFrom.endsWith(' Radio') || playingFrom.contains(' Radio •'));

    // Deduplicate tracks by stable track identity (canonical video ID for online, ID/filePath for local),
    // strictly preserving the first occurrence, relative queue order, and the target startIndex.
    final targetTrack = (startIndex >= 0 && startIndex < tracks.length)
        ? tracks[startIndex]
        : tracks.firstOrNull;
    final targetNormId =
        targetTrack != null ? _normalizeTrackId(targetTrack.id) : null;
    final targetRecKey = targetTrack != null
        ? SearchDeduplicator.computeRecordingKey(targetTrack)
        : null;
    final targetBaseTitle = targetTrack != null
        ? SearchDeduplicator.queueSongTitleKey(targetTrack)
        : '';

    final seenNormIds = <String>{};
    final seenRecKeys = <String>{};
    final seenBaseTitles = <String>{};
    final uniqueTracks = <MusicItem>[];
    int resolvedStartIndex = 0;
    bool targetAdded = false;

    // Reserve target track identity first to ensure priority
    if (targetNormId != null && targetNormId.isNotEmpty) {
      seenNormIds.add(targetNormId);
    }
    if (targetRecKey != null && targetRecKey.isNotEmpty) {
      seenRecKeys.add(targetRecKey);
    }
    if (targetBaseTitle.length >= 4) {
      seenBaseTitles.add(targetBaseTitle);
    }

    for (int i = 0; i < tracks.length; i++) {
      final t = tracks[i];
      final normId = _normalizeTrackId(t.id);
      final recKey = SearchDeduplicator.computeRecordingKey(t);
      final baseTitle = SearchDeduplicator.queueSongTitleKey(t);
      final isTarget = (i == startIndex) ||
          (!targetAdded && targetNormId != null && normId == targetNormId);

      if (isTarget && !targetAdded) {
        targetAdded = true;
        uniqueTracks.add(t);
        resolvedStartIndex = uniqueTracks.length - 1;
        continue;
      }

      if (normId.isNotEmpty && seenNormIds.contains(normId)) {
        continue;
      }
      if (recKey.isNotEmpty && seenRecKeys.contains(recKey)) {
        continue;
      }
      if (baseTitle.length >= 4 && seenBaseTitles.contains(baseTitle)) {
        continue;
      }
      if (!_isPlayableMusicItem(t) ||
          (t.isYoutube && _isLongCompilationDuration(t.duration))) {
        continue;
      }

      if (normId.isNotEmpty) seenNormIds.add(normId);
      if (recKey.isNotEmpty) seenRecKeys.add(recKey);
      if (baseTitle.length >= 4) seenBaseTitles.add(baseTitle);
      uniqueTracks.add(t);
    }

    final finalQueue = uniqueTracks.isNotEmpty ? uniqueTracks : tracks;
    final finalStartIndex =
        (resolvedStartIndex >= 0 && resolvedStartIndex < finalQueue.length)
            ? resolvedStartIndex
            : 0;

    _queueManager.setQueue(finalQueue, startIndex: finalStartIndex);
    _persistQueueSnapshot();
    state = state.copyWith(
      queueVersion: state.queueVersion + 1,
      queueGenerationStatus: finalQueue.length > 1
          ? QueueGenerationStatus.ready
          : QueueGenerationStatus.idle,
      clearQueueGenerationError: true,
    );
    QueueDiagnostics.logQueueCreation(
      reason: playingFrom ?? 'Direct setQueue',
      tracks: finalQueue,
      startIndex: finalStartIndex,
      playingFrom: playingFrom,
    );
    final track = _queueManager.currentTrack;
    if (track != null) {
      if (!_isRadioSessionActive) {
        try {
          _ref.read(recommendationServiceProvider).startNewSession(track);
        } catch (_) {}
      }
      playTrack(track, playingFrom: playingFrom);
      _maybeTriggerProactiveQueueExpansion(track);
    }
  }

  void selectTrack(MusicItem track, List<MusicItem> currentList,
      {String? playingFrom}) {
    if (currentList.isEmpty) return;
    final targetId = _normalizeTrackId(track.id);
    final index = currentList.indexWhere(
      (t) => t.id == track.id || _normalizeTrackId(t.id) == targetId,
    );
    if (index < 0) return;
    setQueue(currentList, startIndex: index, playingFrom: playingFrom);
  }

  /// Starts a new queue with [track] as the initial track and returns a generation token
  /// to guard subsequent asynchronous recommendation responses against race conditions.
  int startNewQueue(MusicItem track, {String? playingFrom}) {
    final token = ++_queueGenerationToken;
    setQueue([track], startIndex: 0, playingFrom: playingFrom);
    return token;
  }

  /// Appends diverse upcoming recommendations to the Next Up queue,
  /// guarded by the generation token and active track ID to prevent stale overwrites.
  Future<void> appendUpcomingTracks(
    List<MusicItem> tracks, {
    required int token,
    required String forTrackId,
  }) async {
    if (token != _queueGenerationToken) {
      debugLog(
          '[Queue] Stale recommendation response ignored (token $token vs $_queueGenerationToken)');
      return;
    }
    if (state.currentTrack == null ||
        _normalizeTrackId(state.currentTrack!.id) !=
            _normalizeTrackId(forTrackId)) {
      debugLog(
          '[Queue] Active track changed, discarding upcoming tracks for $forTrackId');
      return;
    }
    if (tracks.isEmpty) return;

    // Filter out any track already in queue and deduplicate within batch
    final currentIds =
        _queueManager.queue.map((t) => _normalizeTrackId(t.id)).toSet();
    final currentKeys = _queueManager.queue
        .map((t) => SearchDeduplicator.computeRecordingKey(t))
        .toSet();
    final batchSeenIds = <String>{};
    final batchSeenKeys = <String>{};
    final freshTracks = <MusicItem>[];
    for (final t in tracks) {
      final normId = _normalizeTrackId(t.id);
      final recKey = SearchDeduplicator.computeRecordingKey(t);
      if (currentIds.contains(normId) || currentKeys.contains(recKey)) continue;
      if (batchSeenIds.add(normId) && batchSeenKeys.add(recKey)) {
        freshTracks.add(t);
      }
    }
    if (freshTracks.isEmpty) return;

    _queueManager.addTracks(freshTracks);
    _persistQueueSnapshot();
    state = state.copyWith(
      currentTrack: _queueManager.currentTrack,
      queueVersion: state.queueVersion + 1,
      queueGenerationStatus: QueueGenerationStatus.ready,
      clearQueueGenerationError: true,
    );
    await _handler.appendTracks(freshTracks);
    debugLog(
        '[Queue] Appended ${freshTracks.length} diverse upcoming tracks to Next Up');
  }

  /// Notifies Riverpod listeners that [QueueManager] was mutated externally
  /// (e.g. Listening Room remote queue sync) without changing the active track.
  void notifyQueueChanged() {
    state = state.copyWith(
      currentTrack: _queueManager.currentTrack,
      queueVersion: state.queueVersion + 1,
      queueGenerationStatus: _queueManager.queue.length > 1
          ? QueueGenerationStatus.ready
          : state.queueGenerationStatus,
    );
  }

  void _maybeTriggerProactiveQueueExpansion(MusicItem track) {
    if (_handler.isRoomListener ||
        _isRadioSessionActive ||
        state.repeatMode != RepeatMode.off) {
      return;
    }
    if (_queueManager.queue.length > 2) return;
    final key = '$_queueGenerationToken|${_normalizeTrackId(track.id)}';
    if (_lastExpandedQueueKey == key) return;
    _lastExpandedQueueKey = key;
    unawaited(expandQueueIfNeeded());
  }

  /// Automatically replenishes the playback queue when 3 or fewer tracks remain.
  ///
  /// For Listening Rooms:
  /// - Suppressed for listeners; the room Host alone controls automatic queue replenishment.
  /// - The host's expansion is broadcast to listeners via room state synchronization.
  Future<void> expandQueueIfNeeded() async {
    if (_handler.isRoomListener ||
        _isRadioSessionActive ||
        state.repeatMode != RepeatMode.off) {
      return;
    }
    // If an expansion is already in flight, await it to prevent duplicate network calls
    // and ensure end-of-queue advance waits for the appended tracks.
    if (_expandingCompleter != null) {
      await _expandingCompleter!.future;
      return;
    }

    final queue = _queueManager.queue;
    final currentIndex = _queueManager.currentIndex;
    if (queue.isEmpty || currentIndex < 0) return;

    final current = _queueManager.currentTrack;
    if (current == null) return;

    // Check user preference for autoplay
    final isAutoplayEnabled = _ref.read(settingsProvider).autoPlayNext;
    final remaining = queue.length - 1 - currentIndex;

    QueueDiagnostics.logAutoplayCheck(
      enabled: isAutoplayEnabled,
      remaining: remaining,
      activeTrackId: current.id,
      reason: 'expandQueueIfNeeded evaluated',
    );

    if (!isAutoplayEnabled) {
      debugLog(
          '[QueueExpansion] Autoplay is disabled by user setting. Skipping expansion.');
      return;
    }

    // Allow replenishment when approaching the end of the active queue (remaining <= 2)
    // to ensure continuous autoplay without gap or silence, while avoiding premature expansion.
    if (remaining > 2) {
      return;
    }

    final completer = Completer<void>();
    _expandingCompleter = completer;
    _isExpandingQueue = true;
    final token = _queueGenerationToken;
    state = state.copyWith(
      queueGenerationStatus: QueueGenerationStatus.loading,
      clearQueueGenerationError: true,
    );

    debugLog(
        '[QueueExpansion] Reached queue end ($remaining tracks remaining). Expanding queue via Autoplay...');

    try {
      final recService = _ref.read(recommendationServiceProvider);
      final profile = _ref.read(currentUserProfileProvider);
      final preferredLanguages = profile?.preferredLanguages ?? const [];

      List<MusicItem> upcoming = [];

      // 1. If playing in an artist session and catalog not yet exhausted:
      if (_activeArtistContext != null &&
          _activeArtistContext!.isNotEmpty &&
          _hasMoreArtistTracks) {
        final nextPage = _artistContinuationPage + 1;
        debugLog(
            '[QueueExpansion] Fetching page $nextPage for artist "$_activeArtistContext"');

        final artistTracks = await recService.getTracksForArtist(
          ArtistSummary(id: '', name: _activeArtistContext!, imageUrl: ''),
          page: nextPage,
          limit: 15,
          preferredLanguages: preferredLanguages,
        );

        if (token != _queueGenerationToken) {
          debugLog(
              '[QueueExpansion] Discarding artist expansion: queue replaced during fetch');
          return;
        }

        if (artistTracks.isNotEmpty) {
          upcoming = artistTracks;
          _artistContinuationPage = nextPage;
        } else {
          debugLog(
              '[QueueExpansion] Artist "$_activeArtistContext" has no more catalog results.');
          _hasMoreArtistTracks = false;
        }
      }

      // 2. Fall back to general queue recommendations if not artist session or artist catalog ended:
      if (upcoming.isEmpty &&
          (!_hasMoreArtistTracks || _activeArtistContext == null)) {
        final session = recService.getOrContinueSession(current);
        RecommendationFeedbackSignals? signals;
        try {
          final favorites = _ref.read(favoritesProvider);
          final savedAlbums = _ref.read(savedAlbumsProvider).items;
          final followedArtists = _ref.read(followedArtistsProvider).items;
          signals = RecommendationFeedbackSignals(
            likedTrackKeys: {
              for (final f in favorites) ...[
                RadioService.extractBaseRadioTitleKey(f.title),
                ...RecommendationService.extractAllTrackIds(f),
              ],
            }..remove(''),
            likedArtistKeys: {
              for (final f in favorites)
                SearchDeduplicator.normalizeArtist(f.artist),
            }..remove(''),
            savedAlbumKeys: savedAlbums.map((a) => a.albumKey).toSet(),
            followedArtistKeys: followedArtists.map((a) => a.artistKey).toSet(),
          );
        } catch (_) {
          // Safe fallback when optional library providers are not overridden in tests.
        }
        upcoming = await recService.getUpcomingQueueRecommendations(
          currentTrack: current,
          currentQueue: queue,
          profile: profile,
          limit: 10,
          session: session,
          triggerReason: RecommendationTriggerReason.automaticContinuation,
          feedbackSignals: signals,
        );
      }

      if (token != _queueGenerationToken) {
        debugLog(
            '[QueueExpansion] Discarding recommendations: queue replaced during fetch');
        return;
      }

      if (upcoming.isNotEmpty) {
        final currentNormIds =
            _queueManager.queue.map((t) => _normalizeTrackId(t.id)).toSet();
        final currentKeys = _queueManager.queue
            .map((t) => SearchDeduplicator.computeRecordingKey(t))
            .toSet();
        final currentBaseKeys = _queueManager.queue
            .map((t) =>
                SearchDeduplicator.computeLanguageAgnosticRecordingKey(t))
            .toSet();

        final currentBaseTitle = SearchDeduplicator.queueSongTitleKey(current);

        final freshTracks = <MusicItem>[];
        for (final t in upcoming) {
          final normId = _normalizeTrackId(t.id);
          final recKey = SearchDeduplicator.computeRecordingKey(t);
          final baseKey =
              SearchDeduplicator.computeLanguageAgnosticRecordingKey(t);

          if (currentNormIds.contains(normId)) {
            QueueDiagnostics.logDuplicateRejected(
              track: t,
              duplicateReason: 'Track ID already in queue ($normId)',
            );
            continue;
          }
          if (!_isPlayableMusicItem(t)) {
            debugLog(
                '[QueueExpansion] Discarding non-music candidate: "${t.title}"');
            continue;
          }

          if (currentKeys.contains(recKey) ||
              currentBaseKeys.contains(baseKey)) {
            QueueDiagnostics.logDuplicateRejected(
              track: t,
              duplicateReason: 'Recording key already in queue ($recKey)',
            );
            continue;
          }

          // Reject duplicate songs/versions sharing the same queue title key
          final tBaseTitle = SearchDeduplicator.queueSongTitleKey(t);
          if (tBaseTitle.length >= 4 &&
              (tBaseTitle == currentBaseTitle ||
                  _queueManager.queue.any((q) =>
                      SearchDeduplicator.queueSongTitleKey(q) == tBaseTitle) ||
                  freshTracks.any((f) =>
                      SearchDeduplicator.queueSongTitleKey(f) == tBaseTitle))) {
            continue;
          }

          currentNormIds.add(normId);
          currentKeys.add(recKey);
          currentBaseKeys.add(baseKey);
          freshTracks.add(t);
        }

        if (freshTracks.isNotEmpty) {
          final indexBefore = _queueManager.queue.length;
          _queueManager.addTracks(freshTracks);
          _persistQueueSnapshot();
          state = state.copyWith(
            currentTrack: _queueManager.currentTrack,
            queueVersion: state.queueVersion + 1,
            queueGenerationStatus: QueueGenerationStatus.ready,
            clearQueueGenerationError: true,
          );
          await _handler.appendTracks(freshTracks);
          for (int i = 0; i < freshTracks.length; i++) {
            final t = freshTracks[i];
            QueueDiagnostics.logTrackInsertion(
              track: t,
              reason: 'Autoplay dynamic expansion',
              userInitiated: false,
              recommendationSource: _activeArtistContext != null
                  ? 'Artist catalog: $_activeArtistContext'
                  : 'Musically related recommendations',
              indexBefore: indexBefore + i,
              indexAfter: indexBefore + i + 1,
            );
          }
          debugLog(
              '[QueueExpansion] Successfully appended ${freshTracks.length} fresh tracks. Total queue size: ${_queueManager.queue.length}');
        } else {
          state = state.copyWith(
            queueGenerationStatus: _queueManager.queue.length > 1
                ? QueueGenerationStatus.ready
                : QueueGenerationStatus.empty,
          );
          debugLog('[QueueExpansion] All candidates were already in queue.');
        }
      } else {
        state = state.copyWith(
          queueGenerationStatus: _queueManager.queue.length > 1
              ? QueueGenerationStatus.ready
              : QueueGenerationStatus.empty,
        );
      }
    } catch (e) {
      debugLog('[QueueExpansion] Dynamic queue expansion failed: $e');
      if (token == _queueGenerationToken) {
        _lastExpandedQueueKey = null;
        state = state.copyWith(
          queueGenerationStatus: QueueGenerationStatus.error,
          queueGenerationError: 'Unable to load upcoming recommendations',
        );
      }
    } finally {
      _isExpandingQueue = false;
      _expandingCompleter = null;
      if (!completer.isCompleted) {
        completer.complete();
      }
    }
  }

  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _queueManager.queue.length) return;
    _queueManager.setIndex(index);
    final targetTrack = _queueManager.currentTrack;
    if (targetTrack != null) {
      await playTrack(targetTrack);
    }
  }

  // ── Playback ──────────────────────────────────────────────────────────────

  Duration _parseNonPlaceholderDuration(String durationStr) {
    final clean = durationStr.trim();
    if (clean.isEmpty ||
        clean == '0:00' ||
        clean == '00:00' ||
        clean == '00:00:00' ||
        clean == '3:30' ||
        clean == '03:30') {
      return Duration.zero;
    }
    final sec = MusicResultClassifier.parseDurationSeconds(clean);
    return sec > 0 ? Duration(seconds: sec) : Duration.zero;
  }

  Future<void> playTrack(
    MusicItem track, {
    String? playingFrom,
    Duration? initialPosition,
  }) async {
    // Prevent duplicate in-flight requests for the same track
    if (state.status == PlaybackStatus.loading &&
        state.loadingTrackId != null &&
        isSameTrackId(state.loadingTrackId, track.id)) {
      debugLog(
          '[Playback] Tap ignored: track ${track.id} is already in-flight');
      return;
    }

    final originalTrackId = track.id;

    // Validate music authenticity synchronously for already-identified items before starting request
    if (track.isYoutube) {
      final rawT =
          (track is Track) ? (track.rawTitle ?? track.title) : track.title;
      final rawA =
          (track is Track) ? (track.rawArtist ?? track.artist) : track.artist;
      final candidateId = track.id.replaceFirst('youtube_', '');
      final initialCandidate = YouTubeVideo(
        id: candidateId,
        title: track.title,
        channelTitle: (track is Track &&
                track.rawArtist != null &&
                track.rawArtist!.isNotEmpty)
            ? track.rawArtist!
            : track.artist,
        thumbnailUrl:
            (track.imageUrl.isNotEmpty && track.imageUrl.startsWith('http'))
                ? track.imageUrl
                : '',
        duration: track.duration,
        viewCount:
            (track is Track && track.viewCount != null) ? track.viewCount! : '',
        rawViewCount: (track is Track) ? track.rawViewCount : null,
        rawTitle: (track is Track) ? (track.rawTitle ?? rawT) : rawT,
        rawChannelTitle: (track is Track) ? (track.rawArtist ?? rawA) : rawA,
        metadataProvider: (track is Track) ? track.metadataProvider : null,
      );
      final isApprovedInitial = (track is Track &&
              (track.metadataProvider == 'itunes' ||
                  track.metadataProvider == 'musicbrainz' ||
                  (track.albumName != null && track.albumName!.isNotEmpty) ||
                  track.artist.isNotEmpty)) ||
          MusicResultClassifier.isValidIndividualSong(initialCandidate,
              query: '$rawT $rawA'.trim()) ||
          MusicResultClassifier.isValidMusicTrack(initialCandidate,
              query: '$rawT $rawA'.trim());
      if (!isApprovedInitial) {
        debugLog(
            '[Playback] Rejected playback of non-music content: "$rawT" by "$rawA"');
        state = state.copyWith(
          status: PlaybackStatus.error,
          position: Duration.zero,
          bufferedPosition: Duration.zero,
          clearLoadingTrackId: true,
          errorMessage: 'This video is not a recognized music track.',
        );
        return;
      }
    }

    // Acquire monotonic token BEFORE ANY async await so stale delayed resolutions
    // from earlier taps can NEVER replace newer track selections.
    final token = ++_playRequestToken;

    PlaybackDiagnostics().recordTap(
      trackId: track.id,
      title: track.title,
      isYoutube: track.isYoutube,
    );

    final isSameLoadedTrack = state.currentTrack != null &&
        state.status != PlaybackStatus.completed &&
        state.status != PlaybackStatus.error &&
        isSameTrackId(state.currentTrack!.id, track.id) &&
        _handler.loadedAudioTrackId != null &&
        isSameTrackId(_handler.loadedAudioTrackId, track.id);
    final resumePos = initialPosition ??
        (isSameLoadedTrack && state.position > Duration.zero
            ? state.position
            : (isSameLoadedTrack && _handler.lastValidPosition > Duration.zero
                ? _handler.lastValidPosition
                : Duration.zero));

    // 1. Immediately update UI state with selected track and loading status (<15ms feedback)
    state = state.copyWith(
      status: PlaybackStatus.loading,
      currentTrack: track,
      loadingTrackId: track.id,
      position: resumePos,
      bufferedPosition: (isSameLoadedTrack && resumePos > Duration.zero)
          ? state.bufferedPosition
          : Duration.zero,
      duration: _parseNonPlaceholderDuration(track.duration),
      playingFrom: playingFrom ?? state.playingFrom,
      clearErrorMessage: true,
    );
    PlaybackDiagnostics().recordSelectedTrackUpdated(track.id);

    // Resolve authentic YouTube recording ID via PlaybackSourceResolver when external ID or promo
    if (track.isYoutube) {
      final rawT =
          (track is Track) ? (track.rawTitle ?? track.title) : track.title;
      final rawA =
          (track is Track) ? (track.rawArtist ?? track.artist) : track.artist;
      var candidateId = track.id.replaceFirst('youtube_', '');
      YouTubeVideo? verifiedCandidate;

      final rawDurSec =
          MusicResultClassifier.parseDurationSeconds(track.duration);
      final isExplicitPromoKeyword = rawT.toLowerCase().contains('promo') ||
          rawT.toLowerCase().contains('teaser') ||
          rawT.toLowerCase().contains('trailer') ||
          rawT.toLowerCase().contains('glimpse');
      final isSuspiciousShortPromo =
          rawDurSec > 0 && rawDurSec < 25 && isExplicitPromoKeyword;

      if (!PlaybackSourceResolver.isValidYouTubeVideoId(candidateId) ||
          isSuspiciousShortPromo) {
        final canonicalDur = (!isSuspiciousShortPromo &&
                rawDurSec > 0 &&
                track.duration.trim() != '3:30' &&
                track.duration.trim() != '03:30')
            ? track.duration
            : null;

        final expectedLang = (track is Track &&
                track.expectedLanguage != null &&
                track.expectedLanguage!.trim().isNotEmpty)
            ? track.expectedLanguage!.trim()
            : null;
        final resolution = await _sourceResolver.resolveCandidateDetailed(
          title: rawT,
          artist: rawA,
          durationStr: canonicalDur,
          album: (track is Track) ? track.albumName : track.album,
          expectedLanguage: expectedLang,
        );
        verifiedCandidate = resolution.candidate;

        if (token != _playRequestToken) {
          debugLog(
              '[Playback] Superseded during PlaybackSourceResolver (token $token vs $_playRequestToken)');
          return;
        }

        if (verifiedCandidate != null &&
            PlaybackSourceResolver.isValidYouTubeVideoId(
                verifiedCandidate.id) &&
            PlaybackSourceResolver.isDurationCompatible(
              targetDurationStr: canonicalDur,
              candidateDurationStr: verifiedCandidate.duration,
            )) {
          candidateId = verifiedCandidate.id;
          track = (track is Track)
              ? track.copyWith(
                  id: 'youtube_$candidateId',
                  filePath: 'https://www.youtube.com/watch?v=$candidateId',
                  sourceId: candidateId,
                  duration: (track.duration.isNotEmpty &&
                          track.duration != '3:30' &&
                          track.duration != '03:30' &&
                          track.duration != '0:00' &&
                          track.duration != '00:00')
                      ? track.duration
                      : (verifiedCandidate.duration.isNotEmpty
                          ? verifiedCandidate.duration
                          : track.duration),
                  imageUrl: (track.albumArtworkUrl != null &&
                          track.albumArtworkUrl!.isNotEmpty)
                      ? track.albumArtworkUrl!
                      : ((track.imageUrl.isNotEmpty &&
                              !track.imageUrl.contains('default') &&
                              !track.imageUrl.contains('ytimg.com'))
                          ? track.imageUrl
                          : ''),
                  youtubeThumbnailUrl: verifiedCandidate.thumbnailUrl,
                )
              : track;
        } else {
          final reason = resolution.rejectionReason ??
              'Duration mismatch or invalid video ID';
          debugLog(
              '[Playback] Pre-validation failed (${resolution.status.name}): "$rawT" by "$rawA" -> $reason (evaluated=${resolution.totalCandidatesEvaluated}, fallbacks=${resolution.fallbackAttempts})');
          final failureMessage = resolution.isResolved
              ? 'Found a recording, but it failed playback validation.'
              : resolution.userMessage;
          state = state.copyWith(
            status: PlaybackStatus.error,
            position: Duration.zero,
            bufferedPosition: Duration.zero,
            clearLoadingTrackId: true,
            errorMessage: failureMessage,
          );
          return;
        }
      }

      final candidate = verifiedCandidate ??
          YouTubeVideo(
            id: candidateId,
            title: track.title,
            channelTitle: (track is Track &&
                    track.rawArtist != null &&
                    track.rawArtist!.isNotEmpty)
                ? track.rawArtist!
                : track.artist,
            thumbnailUrl:
                (track.imageUrl.isNotEmpty && track.imageUrl.startsWith('http'))
                    ? track.imageUrl
                    : 'https://i.ytimg.com/vi/$candidateId/hqdefault.jpg',
            duration: track.duration,
            viewCount: (track is Track && track.viewCount != null)
                ? track.viewCount!
                : '',
            rawViewCount: (track is Track) ? track.rawViewCount : null,
            rawTitle: (track is Track) ? (track.rawTitle ?? rawT) : rawT,
            rawChannelTitle:
                (track is Track) ? (track.rawArtist ?? rawA) : rawA,
            metadataProvider: (track is Track) ? track.metadataProvider : null,
          );

      // Ensure active track preserves external album artwork while saving verified YouTube thumbnail
      if (track is Track) {
        track = track.copyWith(
          youtubeThumbnailUrl: candidate.thumbnailUrl,
          imageUrl: (track.albumArtworkUrl != null &&
                  track.albumArtworkUrl!.isNotEmpty &&
                  !track.albumArtworkUrl!.contains('ytimg.com'))
              ? track.albumArtworkUrl!
              : (track.imageUrl.isNotEmpty &&
                      !track.imageUrl.contains('default') &&
                      !track.imageUrl.contains('ytimg.com') &&
                      !track.imageUrl.contains('youtube.com')
                  ? track.imageUrl
                  : ''),
        );
      }

      if (token != _playRequestToken) return;
      state = state.copyWith(
        currentTrack: track,
        loadingTrackId: track.id,
      );
    }

    // Resolve authentic studio album cover asynchronously if not already verified
    final hasVerifiedAlbumArt = (track is Track &&
        track.albumArtworkUrl != null &&
        track.albumArtworkUrl!.isNotEmpty &&
        !track.albumArtworkUrl!.contains('ytimg.com'));
    if (!hasVerifiedAlbumArt) {
      unawaited(_resolveAndApplyStudioArtwork(track, token));
    }

    // 2. Concurrently fade out active audio with a snappy 60ms duration while resolving source in parallel
    final fadeOutFuture = () async {
      try {
        if (kIsWeb) {
          await _handler.pause();
        } else if (_handler.isPlaying) {
          await _handler.fadeOutAndPause(
              duration: const Duration(milliseconds: 60));
        }
      } catch (_) {}
    }();

    try {
      final resolvedTrack = await _resolveSource(track);
      await fadeOutFuture;
      if (!mounted || token != _playRequestToken) {
        debugLog(
            '[Playback] Superseded by newer track selection (token $token vs $_playRequestToken)');
        return;
      }

      final targetId = _normalizeTrackId(track.id);
      final origNormId = _normalizeTrackId(originalTrackId);
      int targetIndex = -1;

      // Check if currentIndex already points to this track (e.g. from skipToQueueItem)
      if (_queueManager.currentIndex >= 0 &&
          _queueManager.currentIndex < _queueManager.queue.length) {
        final currentAtPointer =
            _queueManager.queue[_queueManager.currentIndex];
        final pointerNormId = _normalizeTrackId(currentAtPointer.id);
        if (currentAtPointer.id == track.id ||
            currentAtPointer.id == originalTrackId ||
            pointerNormId == targetId ||
            pointerNormId == origNormId) {
          targetIndex = _queueManager.currentIndex;
        }
      }

      // If not at currentIndex, find it in the queue
      if (targetIndex == -1) {
        targetIndex = _queueManager.queue.indexWhere((t) {
          final tNorm = _normalizeTrackId(t.id);
          return t.id == track.id ||
              t.id == originalTrackId ||
              tNorm == targetId ||
              tNorm == origNormId;
        });
      }

      var queueMutated = false;
      final previousIndex = _queueManager.currentIndex;
      if (targetIndex >= 0) {
        _queueManager.setIndex(targetIndex);
        _queueManager.replaceTrackAt(targetIndex, resolvedTrack);
        if (targetIndex != previousIndex) {
          queueMutated = true;
        }
      } else {
        queueMutated = true;
        if (_queueManager.queue.isEmpty) {
          _queueManager.setQueue([resolvedTrack], startIndex: 0);
          targetIndex = 0;
        } else {
          final currentIdx = _queueManager.currentIndex;
          if (currentIdx >= 0 && currentIdx < _queueManager.queue.length) {
            _queueManager.replaceTrackAt(currentIdx, resolvedTrack);
            targetIndex = currentIdx;
          } else {
            _queueManager.addTrack(resolvedTrack);
            targetIndex = _queueManager.queue.length - 1;
            _queueManager.setIndex(targetIndex);
          }
        }
      }

      state = state.copyWith(
        currentTrack: resolvedTrack,
        loadingTrackId: resolvedTrack.id,
        queueVersion: (resolvedTrack.id != originalTrackId || queueMutated)
            ? state.queueVersion + 1
            : state.queueVersion,
      );

      if (resolvedTrack.id != originalTrackId || queueMutated) {
        _persistQueueSnapshot();
      }

      final queueSnapshot = _queueManager.queue;
      final startIdx = targetIndex >= 0 ? targetIndex : 0;
      await _handler.loadQueue(
        queueSnapshot,
        startIndex: startIdx,
        initialPosition: resumePos > Duration.zero ? resumePos : null,
      );
      if (token != _playRequestToken) return;
      if (_queueManager.queue.length != queueSnapshot.length) {
        await _handler.syncQueueOrder(
          _queueManager.queue,
          _queueManager.currentIndex,
        );
        if (token != _playRequestToken) return;
      }
      _enrichActiveTrackArtwork(resolvedTrack, token);
      await _handler.play();
      if (token != _playRequestToken) return;
      final actuallyPlaying = _handler.isPlaying &&
          _handler.loadedAudioTrackId != null &&
          isSameTrackId(_handler.loadedAudioTrackId, resolvedTrack.id);
      if (actuallyPlaying) {
        final trackKey =
            '${_normalizeTrackId(resolvedTrack.id)}|${resolvedTrack.title.trim().toLowerCase()}|${resolvedTrack.artist.trim().toLowerCase()}';
        if (_lastRecordedTrackKey != trackKey) {
          _lastRecordedTrackKey = trackKey;
          _recordRecentlyPlayed(resolvedTrack);
          try {
            _ref
                .read(recommendationServiceProvider)
                .recordSessionPlay(resolvedTrack);
          } catch (_) {}
        }
        _maybeTriggerProactiveQueueExpansion(resolvedTrack);
      }
    } catch (e) {
      if (!mounted || token != _playRequestToken) return;
      debugLog('[Playback] playTrack failed: $e');
      state = state.copyWith(
        status: PlaybackStatus.error,
        position: Duration.zero,
        bufferedPosition: Duration.zero,
        clearLoadingTrackId: true,
        errorMessage: e.toString().replaceFirst('Exception: ', ''),
      );
      try {
        await _handler.stop();
      } catch (_) {}
    }
  }

  /// Resolves the best source for [track] based on the user's source preference.
  Future<MusicItem> _resolveSource(MusicItem track) async {
    // If the track is already a verified local file, immediately play it without network checks
    if (!track.isYoutube &&
        track.filePath.isNotEmpty &&
        !track.filePath.startsWith('http')) {
      return track;
    }

    final mode = _ref.read(sourceSelectionProvider);

    if (mode == 'preferLocal' || mode == 'smart' || mode == 'alwaysLocal') {
      if (!track.isYoutube) return track;
      final localMatch = _findLocalVersion(
        track.title,
        track.artist,
        expectedDuration: track.duration,
      );
      if (localMatch != null) return localMatch;
      return track;
    }

    if (mode == 'preferYouTube' || mode == 'alwaysYouTube') {
      if (track.isYoutube) return track;
      final ytMatch = await _findYouTubeVersion(track.title, track.artist);
      if (ytMatch != null) return ytMatch;
      return track;
    }

    // Default: prefer local
    final localMatch = _findLocalVersion(
      track.title,
      track.artist,
      expectedDuration: track.duration,
    );
    if (localMatch != null) return localMatch;
    return track;
  }

  MediaSong? _findLocalVersion(
    String title,
    String artist, {
    String? expectedDuration,
  }) {
    try {
      final localSongs = _ref.read(songsProvider);
      if (localSongs.isEmpty) return null;
      final cleanTitle = title.trim().toLowerCase();
      final cleanArtist = artist.trim().toLowerCase();
      final checkDuration = expectedDuration != null &&
          PlaybackSourceResolver.hasConcreteDuration(expectedDuration);
      for (final song in localSongs) {
        if (song.title.trim().toLowerCase() == cleanTitle &&
            song.artist.trim().toLowerCase() == cleanArtist) {
          if (checkDuration &&
              !PlaybackSourceResolver.isDurationCompatible(
                targetDurationStr: expectedDuration,
                candidateDurationStr: song.duration,
              )) {
            continue;
          }
          return song;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<MusicItem?> _findYouTubeVersion(String title, String artist) async {
    try {
      final repo = _ref.read(youtubeRepositoryProvider);
      final results = await repo.search('$title $artist');
      for (final result in results) {
        if (MusicResultClassifier.isValidMusicTrack(result)) {
          return result;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Asynchronously resolves canonical studio album artwork and attaches it to the active track
  /// as well as the Android system MediaItem notification.
  Future<void> _resolveAndApplyStudioArtwork(MusicItem track, int token) async {
    try {
      final query = ArtworkQuery.fromMusicItem(track);
      final resolver = _ref.read(artworkResolverProvider);
      final resolved = await resolver.resolve(query);

      if (resolved.isValid &&
          !resolved.isNeutralFallback &&
          resolved.source != ArtworkSource.youtube &&
          !resolved.imageUrl.contains('ytimg.com') &&
          !resolved.imageUrl.contains('youtube.com')) {
        if (_playRequestToken != token) return; // Stale track race guard

        final current = state.currentTrack;
        if (current != null && isSameTrackId(current.id, track.id)) {
          final updatedTrack = (current is Track)
              ? current.copyWith(
                  albumArtworkUrl: resolved.imageUrl,
                  resolvedArtworkUrl: resolved.imageUrl,
                  artworkSource: resolved.source.name,
                  artworkMatchConfidence: resolved.confidence,
                )
              : current;

          state = state.copyWith(currentTrack: updatedTrack);
          _handler.updateActiveMediaItemArtwork(track.id, resolved.imageUrl);
          debugPrint(
              '[PlayerController] Successfully applied resolved album cover: ${resolved.imageUrl} (${resolved.source.name})');
        }
      }
    } catch (e) {
      debugPrint(
          '[PlayerController] Artwork resolution background task failed: $e');
    }
  }

  Future<void> play() async {
    final trackMatchesLast = state.currentTrack != null &&
        (_handler.loadedAudioTrackId != null
            ? isSameTrackId(_handler.loadedAudioTrackId, state.currentTrack!.id)
            : (_handler.lastTrackId == null ||
                isSameTrackId(_handler.lastTrackId, state.currentTrack!.id)));
    final isResumableStatus = state.status != PlaybackStatus.completed &&
        state.status != PlaybackStatus.error;
    final resumePos = (trackMatchesLast && isResumableStatus)
        ? (state.position > Duration.zero
            ? state.position
            : (_handler.lastValidPosition > Duration.zero
                ? _handler.lastValidPosition
                : null))
        : null;

    if (_handler.isLoadingTrack) {
      await _handler.play();
      return;
    }

    if ((state.status == PlaybackStatus.idle ||
            state.status == PlaybackStatus.error) &&
        state.currentTrack != null) {
      await playTrack(state.currentTrack!, initialPosition: resumePos);
    } else if (_handler.loadedAudioTrackId == null &&
        state.currentTrack != null) {
      await playTrack(state.currentTrack!, initialPosition: resumePos);
    } else {
      await _handler.play();
    }
  }

  Future<void> pause() async {
    await _handler.pause();
    if (state.loadingTrackId != null) {
      state = state.copyWith(clearLoadingTrackId: true);
    }
  }

  Future<void> togglePlayPause() async {
    if (state.status == PlaybackStatus.playing) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> stop() async {
    await _handler.stop();
    state = state.copyWith(
      status: PlaybackStatus.idle,
      position: Duration.zero,
      clearLoadingTrackId: true,
    );
  }

  Future<void> seek(Duration position) async {
    await _handler.seek(position);
    state = state.copyWith(position: position);
  }

  Future<void> setVolume(double volume) async {
    await _handler.setVolume(volume);
    state = state.copyWith(volume: volume.clamp(0.0, 1.0));
  }

  bool _isLongCompilationDuration(String duration) {
    final parts = duration.trim().split(':');
    int seconds = 0;
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = int.tryParse(parts[1]) ?? 0;
      seconds = m * 60 + s;
    } else if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final s = int.tryParse(parts[2]) ?? 0;
      seconds = h * 3600 + m * 60 + s;
    }
    return seconds > 900; // > 15 minutes (compilation/jukebox mixes)
  }

  bool _isPlayableMusicItem(MusicItem track) {
    if (!track.isYoutube) return true;
    if (track is Track &&
        ((track.albumName != null && track.albumName!.isNotEmpty) ||
            track.metadataProvider == 'itunes' ||
            track.metadataProvider == 'musicbrainz')) {
      return true;
    }
    final candidate = YouTubeVideo(
      id: track.id.replaceFirst('youtube_', ''),
      title: track.title,
      channelTitle: track.artist,
      thumbnailUrl: track.imageUrl,
      duration: track.duration,
      viewCount: '',
      rawTitle:
          (track is Track) ? (track.rawTitle ?? track.title) : track.title,
      rawChannelTitle:
          (track is Track) ? (track.rawArtist ?? track.artist) : track.artist,
    );
    return MusicResultClassifier.isValidIndividualSong(
      candidate,
      query: '${track.title} ${track.artist}'.trim(),
    );
  }

  // ── Navigation ─────────────────────────────────────────────────────────────

  Future<void> next() async {
    final activeBeforeSkip = _queueManager.currentTrack;
    if (activeBeforeSkip != null &&
        state.status == PlaybackStatus.playing &&
        state.position.inSeconds < 20 &&
        state.duration.inSeconds > 0 &&
        (state.position.inSeconds / state.duration.inSeconds) < 0.20) {
      try {
        _ref
            .read(recommendationServiceProvider)
            .recordSessionSkip(activeBeforeSkip, isInterruption: false);
      } catch (_) {}
    }

    // If approaching the end of the queue and repeat is disabled, begin expansion in background
    if (state.repeatMode == RepeatMode.off &&
        _queueManager.currentIndex >= _queueManager.queue.length - 3) {
      unawaited(expandQueueIfNeeded());
    }

    MusicItem? nextTrack = _queueManager.next();
    // Validate that candidate in queue is a legitimate music track.
    // If an invalid non-music item was somehow in queue, skip it cleanly.
    while (nextTrack != null && !_isPlayableMusicItem(nextTrack)) {
      debugLog(
          '[Playback] Skipping non-music upload in queue on Next: "${nextTrack.title}"');
      nextTrack = _queueManager.next();
    }

    if (nextTrack != null) {
      await playTrack(nextTrack, initialPosition: Duration.zero);
    } else if (state.repeatMode == RepeatMode.all &&
        _queueManager.queue.isNotEmpty) {
      _queueManager.setIndex(0);
      final firstTrack = _queueManager.currentTrack;
      if (firstTrack != null) {
        await playTrack(firstTrack, initialPosition: Duration.zero);
      }
    } else if (!_handler.isRoomListener) {
      // Reached queue end in non-repeat mode: attempt replenishment before stopping
      await expandQueueIfNeeded();
      MusicItem? expandedTrack = _queueManager.next();
      while (expandedTrack != null && !_isPlayableMusicItem(expandedTrack)) {
        debugLog(
            '[Playback] Skipping non-music upload in expanded queue: "${expandedTrack.title}"');
        expandedTrack = _queueManager.next();
      }
      if (expandedTrack != null) {
        await playTrack(expandedTrack, initialPosition: Duration.zero);
      }
    }
  }

  Future<void> previous() async {
    if (state.position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }

    MusicItem? prevTrack = _queueManager.previous();
    while (prevTrack != null && !_isPlayableMusicItem(prevTrack)) {
      debugLog(
          '[Playback] Skipping non-music upload in queue on Previous: "${prevTrack.title}"');
      prevTrack = _queueManager.previous();
    }

    if (prevTrack != null) {
      await playTrack(prevTrack, initialPosition: Duration.zero);
    } else if (state.repeatMode == RepeatMode.all &&
        _queueManager.queue.isNotEmpty) {
      final lastIdx = _queueManager.queue.length - 1;
      _queueManager.setIndex(lastIdx);
      final lastTrack = _queueManager.currentTrack;
      if (lastTrack != null) {
        await playTrack(lastTrack, initialPosition: Duration.zero);
      }
    } else {
      await seek(Duration.zero);
    }
  }

  // ── Modes ──────────────────────────────────────────────────────────────────

  Future<void> toggleShuffle() async {
    final isShuffle = !state.isShuffleEnabled;
    if (isShuffle) {
      _queueManager.enableShuffle();
    } else {
      _queueManager.disableShuffle();
    }
    state = state.copyWith(
      isShuffleEnabled: isShuffle,
      queueVersion: state.queueVersion + 1,
    );
    await _handler.syncQueueOrder(
      _queueManager.queue,
      _queueManager.currentIndex,
    );
    await _handler.setShuffleMode(
      isShuffle ? AudioServiceShuffleMode.all : AudioServiceShuffleMode.none,
    );
    _persistQueueSnapshot();
    debugLog('[Playback] Shuffle toggled: $isShuffle');
  }

  AudioServiceRepeatMode _toServiceRepeatMode(RepeatMode mode) {
    switch (mode) {
      case RepeatMode.off:
        return AudioServiceRepeatMode.none;
      case RepeatMode.one:
        return AudioServiceRepeatMode.one;
      case RepeatMode.all:
        return AudioServiceRepeatMode.all;
    }
  }

  RepeatMode _fromServiceRepeatMode(AudioServiceRepeatMode mode) {
    switch (mode) {
      case AudioServiceRepeatMode.one:
        return RepeatMode.one;
      case AudioServiceRepeatMode.all:
      case AudioServiceRepeatMode.group:
        return RepeatMode.all;
      case AudioServiceRepeatMode.none:
        return RepeatMode.off;
    }
  }

  Future<void> _enqueueHandlerRepeatMode(AudioServiceRepeatMode serviceMode) {
    _repeatPendingCount++;
    final chained = _repeatSyncChain.catchError((_) {}).then((_) async {
      try {
        await _handler.setRepeatMode(serviceMode);
      } finally {
        if (_repeatPendingCount > 0) {
          _repeatPendingCount--;
        }
      }
    });
    _repeatSyncChain = chained;
    return chained;
  }

  Future<void> toggleRepeatMode() async {
    final nextMode = nextRepeatMode(state.repeatMode);
    final serviceMode = _toServiceRepeatMode(nextMode);

    state = state.copyWith(repeatMode: nextMode);
    _persistQueueSnapshot();
    await _enqueueHandlerRepeatMode(serviceMode);
    debugLog('[Playback] Repeat mode toggled: $nextMode');
  }

  Future<void> addTrackToQueue(MusicItem track) async {
    final indexBefore = _queueManager.queue.length;
    _queueManager.addTrack(track);
    _persistQueueSnapshot();
    state = state.copyWith(
      queueVersion: state.queueVersion + 1,
      queueGenerationStatus: _queueManager.queue.length > 1
          ? QueueGenerationStatus.ready
          : state.queueGenerationStatus,
    );
    await _handler.appendTrack(track);
    try {
      _ref.read(recommendationServiceProvider).recordManualQueueAddition(track);
    } catch (_) {}
    QueueDiagnostics.logTrackInsertion(
      track: track,
      reason: 'User explicitly added to queue',
      userInitiated: true,
      indexBefore: indexBefore,
      indexAfter: _queueManager.queue.length,
    );
    if (state.currentTrack == null) {
      await playTrack(track);
    }
  }

  /// Inserts a track immediately after the active track in the queue.
  Future<void> playNext(MusicItem track) async {
    if (state.currentTrack == null || _queueManager.queue.isEmpty) {
      await addTrackToQueue(track);
      return;
    }
    final indexBefore = _queueManager.queue.length;
    final insertIndex = (_queueManager.currentIndex >= 0 &&
            _queueManager.currentIndex < _queueManager.queue.length)
        ? _queueManager.currentIndex + 1
        : _queueManager.queue.length;

    _queueManager.insertTrack(insertIndex, track);
    _persistQueueSnapshot();
    state = state.copyWith(
      queueVersion: state.queueVersion + 1,
      queueGenerationStatus: QueueGenerationStatus.ready,
    );
    await _handler.insertTrack(insertIndex, track);
    QueueDiagnostics.logTrackInsertion(
      track: track,
      reason: 'User explicitly selected play next',
      userInitiated: true,
      indexBefore: indexBefore,
      indexAfter: _queueManager.queue.length,
    );
  }

  Future<void> removeTrackAt(int index) async {
    final removedTrack = (index >= 0 && index < _queueManager.queue.length)
        ? _queueManager.queue[index]
        : null;
    _queueManager.removeTrackAt(index);
    _persistQueueSnapshot();
    if (_queueManager.queue.isEmpty) {
      clearQueue();
    } else {
      final current = _queueManager.currentTrack;
      state = state.copyWith(
        currentTrack: current,
        queueVersion:
            removedTrack != null ? state.queueVersion + 1 : state.queueVersion,
      );
    }
    await _handler.removeTrackAt(index);
    if (removedTrack != null) {
      QueueDiagnostics.logTrackRemoved(
        index: index,
        removedTrack: removedTrack,
        remainingSize: _queueManager.queue.length,
      );
    }
  }

  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    _queueManager.reorder(oldIndex, newIndex);
    _persistQueueSnapshot();
    state = state.copyWith(
      currentTrack: _queueManager.currentTrack,
      queueVersion: state.queueVersion + 1,
    );
    await _handler.reorderQueue(oldIndex, newIndex);
    QueueDiagnostics.logQueueReorder(
      oldIndex: oldIndex,
      newIndex: newIndex,
      queueLength: _queueManager.queue.length,
    );
  }

  void clearQueue() {
    _queueManager.clear();
    unawaited(_handler.syncQueueOrder(const [], -1));
    try {
      _ref.read(queueStateRepositoryProvider).clear();
    } catch (_) {}
    state = state.copyWith(
      currentTrack: null,
      status: PlaybackStatus.idle,
      position: Duration.zero,
      duration: Duration.zero,
      queueVersion: state.queueVersion + 1,
      queueGenerationStatus: QueueGenerationStatus.idle,
      clearQueueGenerationError: true,
    );
  }

  void _persistQueueSnapshot() {
    try {
      final queueRepo = _ref.read(queueStateRepositoryProvider);
      queueRepo.saveSnapshot(
        queue: _queueManager.queue,
        currentIndex: _queueManager.currentIndex,
        positionMs: state.position.inMilliseconds,
        isShuffleEnabled: state.isShuffleEnabled,
        repeatMode: state.repeatMode.name,
      );
    } catch (e) {
      debugLog('[QueuePersistence] Save error: $e');
    }
  }

  void _recordRecentlyPlayed(MusicItem track) {
    try {
      String resolvedImage = track.imageUrl;
      if (!track.isYoutube && resolvedImage.isEmpty) {
        try {
          final localSongs = _ref.read(songsProvider);
          final match = localSongs
              .where((s) =>
                  s.id == track.id ||
                  (s.filePath.isNotEmpty && s.filePath == track.filePath))
              .firstOrNull;
          if (match != null && match.artworkPath.isNotEmpty) {
            resolvedImage = match.artworkPath;
          }
        } catch (_) {}
      }

      final Track trackToRecord;
      if (track is Track) {
        trackToRecord = track.copyWith(
          imageUrl: (track.albumArtworkUrl != null &&
                  track.albumArtworkUrl!.isNotEmpty)
              ? track.albumArtworkUrl!
              : resolvedImage,
        );
      } else {
        trackToRecord = Track(
          id: track.id,
          title: track.title,
          artist: track.artist,
          imageUrl: resolvedImage,
          duration: track.duration,
          filePath: track.filePath,
        );
      }
      _ref.read(recentlyPlayedRepositoryProvider).recordPlay(trackToRecord);
    } catch (e) {
      debugLog('[RecentlyPlayed] Record error: $e');
    }
  }

  /// Asynchronously resolves verified studio album artwork for the active playing track
  /// without blocking audio playback. When external artwork resolves with high confidence,
  /// updates PlayerController state, the active queue item, Android lockscreen MediaItem,
  /// and recently played repository.
  void _enrichActiveTrackArtwork(MusicItem item, int token) async {
    if (item is! Track) return;
    // If track already has verified external album artwork, skip
    if (item.albumArtworkUrl != null && item.albumArtworkUrl!.isNotEmpty) {
      debugPrint(
          '[ArtworkDiag] Active track "${item.title}" already carries external album art: ${item.albumArtworkUrl}');
      return;
    }

    try {
      final query = ArtworkQuery.fromMusicItem(item);
      final resolver = _ref.read(artworkResolverProvider);
      final resolved = await resolver.resolve(query);

      if (token != _playRequestToken) return;

      if (resolved.source == ArtworkSource.itunes ||
          resolved.source == ArtworkSource.deezer ||
          resolved.source == ArtworkSource.coverArtArchive ||
          resolved.confidence >= 0.80) {
        debugPrint(
            '[ArtworkDiag] Upgrading active playing track "${item.title}" with verified ${resolved.source.name} artwork: ${resolved.imageUrl}');

        final updatedTrack = item.copyWith(
          albumArtworkUrl: resolved.imageUrl,
          resolvedArtworkUrl: resolved.imageUrl,
          artworkSource: resolved.source.name,
          artworkMatchConfidence: resolved.confidence,
        );

        // 1. Update PlayerController state if still playing this track
        if (state.currentTrack?.id == item.id) {
          state = state.copyWith(currentTrack: updatedTrack);
        }

        // 2. Update queue manager
        final currentIdx = _queueManager.currentIndex;
        if (currentIdx >= 0 && currentIdx < _queueManager.queue.length) {
          if (_queueManager.queue[currentIdx].id == item.id) {
            _queueManager.replaceTrackAt(currentIdx, updatedTrack);
          }
        }

        // 3. Update Android system notification and lockscreen artwork dynamically
        _handler.updateActiveMediaItemArtwork(
            item.id, updatedTrack.effectiveArtworkUrl);

        // 4. Update Recently Played repository only if the track is genuinely playing
        if (state.status == PlaybackStatus.playing &&
            _handler.loadedAudioTrackId != null &&
            isSameTrackId(_handler.loadedAudioTrackId, item.id)) {
          _recordRecentlyPlayed(updatedTrack);
        }

        // 5. Persist queue snapshot
        _persistQueueSnapshot();
      }
    } catch (e) {
      debugPrint(
          '[ArtworkDiag] Background artwork enrichment error for "${item.title}": $e');
    }
  }

  /// Sets whether the current client is a listener in a listening room.
  /// When true, autonomous completion skips in AudioHandler are suppressed.
  void setRoomListener(bool value) {
    _handler.setRoomListener(value);
  }

  // ── Disposal ───────────────────────────────────────────────────────────────

  @override
  void dispose() {
    _analyticsTracker.dispose();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _bufferedSub?.cancel();
    _playerStateSub?.cancel();
    _mediaItemSub?.cancel();
    _errorSub?.cancel();
    _playbackStateSub?.cancel();
    super.dispose();
  }
}

// ignore: avoid_print
void debugLog(String msg) => print(msg);
