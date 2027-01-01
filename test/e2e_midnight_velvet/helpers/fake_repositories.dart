import 'dart:async';

import 'package:audio_service/audio_service.dart' hide PlaybackState;
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';
import 'package:just_audio/just_audio.dart';
import 'package:supabase_flutter/supabase_flutter.dart' as sb;

import 'package:Miee/core/audio/audio_handler.dart';
import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/preloading/next_track_preloader.dart';
import 'package:Miee/core/audio/queue_manager.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/core/sync/network_monitor.dart';
import 'package:Miee/core/sync/offline_operation.dart';
import 'package:Miee/core/sync/sync_manager.dart';
import 'package:Miee/core/sync/sync_state.dart';
import 'package:Miee/features/artwork/data/artwork_resolver_impl.dart';
import 'package:Miee/features/artwork/domain/artwork_query.dart';
import 'package:Miee/features/artwork/domain/resolved_artwork.dart';
import 'package:Miee/features/auth/domain/auth_repository.dart';
import 'package:Miee/features/auth/domain/auth_user.dart';
import 'package:Miee/features/auth/presentation/auth_controller.dart';
import 'package:Miee/features/auth/providers/auth_providers.dart';
import 'package:Miee/features/connect/domain/connect_device.dart';
import 'package:Miee/features/connect/providers/connect_providers.dart';
import 'package:Miee/features/history/domain/listening_event.dart';
import 'package:Miee/features/history/domain/listening_history_repository.dart';
import 'package:Miee/features/lyrics/data/lyrics_repository.dart';
import 'package:Miee/features/lyrics/domain/lyrics_model.dart';
import 'package:Miee/features/media/domain/library_filter_policy.dart';
import 'package:Miee/features/media/domain/media_repository.dart';
import 'package:Miee/features/media/domain/models.dart';
import 'package:Miee/features/onboarding/data/artist_discovery_repository.dart';
import 'package:Miee/features/onboarding/domain/artist_model.dart';
import 'package:Miee/features/profile/domain/profile_model.dart';
import 'package:Miee/features/profile/domain/profile_repository.dart';
import 'package:Miee/features/profile/domain/user_profile.dart';
import 'package:Miee/features/profile/domain/user_profile_repository.dart';
import 'package:Miee/features/recommendations/domain/daily_mix.dart';
import 'package:Miee/features/recommendations/providers/daily_mix_providers.dart';
import 'package:Miee/features/rooms/data/room_repository.dart';
import 'package:Miee/features/rooms/domain/room_models.dart';
import 'package:Miee/features/search/data/local_search_service.dart';
import 'package:Miee/features/search/data/playback_source_resolver.dart';
import 'package:Miee/features/search/data/search_repository.dart';
import 'package:Miee/features/search/domain/music_suggestion.dart';
import 'package:Miee/features/search/domain/online_playlist.dart';
import 'package:Miee/features/search/domain/search_deduplicator.dart';
import 'package:Miee/features/sleep_timer/domain/sleep_timer_state.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/shared/models/music_item.dart';

import 'fixtures.dart';

/// Deterministic in-memory [MieeAudioHandler] replacement with zero native
/// audio engine or background timer leaks.
class FakeMieeAudioHandler extends BaseAudioHandler
    with SeekHandler
    implements MieeAudioHandler {
  final StreamController<PlayerState> _playerStateController =
      StreamController<PlayerState>.broadcast();
  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _durationController =
      StreamController<Duration?>.broadcast();
  final StreamController<Duration> _bufferedController =
      StreamController<Duration>.broadcast();
  final StreamController<String> _errorController =
      StreamController<String>.broadcast();
  final StreamController<SleepTimerState> _sleepTimerController =
      StreamController<SleepTimerState>.broadcast();

  final List<MusicItem> _queue = <MusicItem>[];
  int _currentIndex = -1;
  bool _isPlaying = false;
  bool _isRoomListener = false;
  Duration _position = Duration.zero;
  double _volume = 1.0;
  String? _loadedAudioTrackId;
  String? _lastTrackId;
  SleepTimerState _sleepTimerState = const SleepTimerState.inactive();

  @override
  Future<void> Function()? onQueueApproachingEnd;

  @override
  void Function(String trackId, String resolvedVideoId)?
      onPlaybackSourceResolved;

  @override
  String? get loadedAudioTrackId => _loadedAudioTrackId;

  @override
  Duration get lastValidPosition => _position;

  @override
  String? get lastTrackId => _lastTrackId;

  @override
  bool get userExplicitlyPaused => !_isPlaying;

  @override
  bool get isLoadingTrack => false;

  @override
  bool get isRecovering => false;

  @override
  bool get isRoomListener => _isRoomListener;

  @override
  Stream<String> get errorStream => _errorController.stream;

  @override
  SleepTimerState get sleepTimerState => _sleepTimerState;

  @override
  Stream<SleepTimerState> get sleepTimerStateStream =>
      _sleepTimerController.stream;

  @override
  Stream<PlayerState> get playerStateStream => _playerStateController.stream;

  @override
  Stream<Duration> get positionStream => _positionController.stream;

  @override
  Stream<Duration?> get durationStream => _durationController.stream;

  @override
  Stream<Duration> get bufferedPositionStream => _bufferedController.stream;

  @override
  bool get isPlaying => _isPlaying;

  @override
  Duration get position => _position;

  @override
  int get currentIndex => _currentIndex;

  @override
  List<MusicItem> get currentQueue => List<MusicItem>.unmodifiable(_queue);

  @override
  void setRoomListener(bool value) {
    _isRoomListener = value;
  }

  @override
  void setCrossfade(bool enabled) {}

  @override
  Future<void> initialize() async {}

  @override
  void startSleepTimer(Duration duration) {
    if (duration <= Duration.zero) return;
    _sleepTimerState = SleepTimerState(
      mode: SleepTimerMode.countdown,
      totalDuration: duration,
      targetEndTime: DateTime.now().add(duration),
      remainingDuration: duration,
    );
    _sleepTimerController.add(_sleepTimerState);
  }

  @override
  void startSleepTimerEndOfTrack() {
    _sleepTimerState = const SleepTimerState.endOfTrack();
    _sleepTimerController.add(_sleepTimerState);
  }

  @override
  void cancelSleepTimer() {
    _sleepTimerState = const SleepTimerState.cancelled();
    _sleepTimerController.add(_sleepTimerState);
  }

  @override
  Future<void> loadQueue(
    List<MusicItem> tracks, {
    int startIndex = 0,
    Duration? initialPosition,
  }) async {
    _queue
      ..clear()
      ..addAll(tracks);
    _currentIndex =
        _queue.isEmpty ? -1 : startIndex.clamp(0, _queue.length - 1);
    if (_currentIndex >= 0) {
      _loadedAudioTrackId = _queue[_currentIndex].id;
      _lastTrackId = _loadedAudioTrackId;
    }
    _position = initialPosition ?? Duration.zero;
  }

  @override
  Future<void> appendTrack(MusicItem track) async {
    _queue.add(track);
  }

  @override
  Future<void> insertTrack(int index, MusicItem track) async {
    _queue.insert(index.clamp(0, _queue.length), track);
  }

  @override
  Future<void> appendTracks(List<MusicItem> tracks) async {
    _queue.addAll(tracks);
  }

  @override
  Future<void> removeTrackAt(int index) async {
    if (index < 0 || index >= _queue.length) return;
    _queue.removeAt(index);
    if (_queue.isEmpty) {
      _currentIndex = -1;
    } else if (_currentIndex >= _queue.length) {
      _currentIndex = _queue.length - 1;
    }
  }

  @override
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _queue.length) return;
    var target = newIndex;
    if (oldIndex < target) target -= 1;
    target = target.clamp(0, _queue.length - 1);
    final item = _queue.removeAt(oldIndex);
    _queue.insert(target, item);
  }

  @override
  Future<void> syncQueueOrder(List<MusicItem> tracks, int currentIndex) async {
    _queue
      ..clear()
      ..addAll(tracks);
    _currentIndex = currentIndex;
  }

  @override
  Future<void> play() async {
    _isPlaying = true;
    _playerStateController.add(PlayerState(true, ProcessingState.ready));
  }

  @override
  Future<void> pause() async {
    _isPlaying = false;
    _playerStateController.add(PlayerState(false, ProcessingState.ready));
  }

  @override
  Future<void> stop() async {
    _isPlaying = false;
    _position = Duration.zero;
    _playerStateController.add(PlayerState(false, ProcessingState.idle));
  }

  @override
  Future<void> seek(Duration position) async {
    _position = position < Duration.zero ? Duration.zero : position;
    _positionController.add(_position);
  }

  @override
  Future<void> setVolume(double volume) async {
    _volume = volume.clamp(0.0, 1.0);
  }

  @override
  double get volume => _volume;

  @override
  Future<void> fadeOutAndPause({
    Duration duration = const Duration(milliseconds: 180),
  }) async {
    await pause();
  }

  @override
  Future<void> skipToNext({bool fromCompletion = false}) async {
    if (_currentIndex < _queue.length - 1) {
      _currentIndex++;
    }
  }

  @override
  Future<void> skipToPrevious() async {
    if (_currentIndex > 0) {
      _currentIndex--;
    }
  }

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index >= 0 && index < _queue.length) {
      _currentIndex = index;
    }
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {}

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {}

  @override
  void updateActiveMediaItemArtwork(String trackId, String artworkUrl) {}

  @override
  void jumpToIndex(int index) {
    if (index >= 0 && index < _queue.length) {
      _currentIndex = index;
    }
  }

  @override
  Future<void> disposeHandler() async {
    await _playerStateController.close();
    await _positionController.close();
    await _durationController.close();
    await _bufferedController.close();
    await _errorController.close();
    await _sleepTimerController.close();
  }

  @override
  NextTrackPreloader get preloader => throw UnimplementedError();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Deterministic [PlayerController] replacement driven synchronously/cleanly
/// in memory without native audio plugins or network calls.
class FakePlayerController extends StateNotifier<PlaybackState>
    implements PlayerController {
  final FakeMieeAudioHandler _handler;
  final QueueManager _queueManager;
  final List<MusicItem> recordedPlays = <MusicItem>[];

  int _queueGenerationToken = 0;

  FakePlayerController(
    this._handler,
    this._queueManager, {
    PlaybackState? initialState,
    List<MusicItem>? initialQueue,
    int startIndex = 0,
  }) : super(initialState ?? PlaybackState.initial()) {
    if (initialQueue != null && initialQueue.isNotEmpty) {
      _queueManager.setQueue(initialQueue, startIndex: startIndex);
      final current = _queueManager.currentTrack;
      if (state.currentTrack == null && current != null) {
        state = state.copyWith(
          currentTrack: current,
          duration: _parseDuration(current.duration),
        );
      }
    }
  }

  @override
  int get queueGenerationToken => _queueGenerationToken;

  @override
  String? get activeArtistContext => null;

  @override
  int get artistContinuationPage => 1;

  @override
  bool get hasMoreArtistTracks => false;

  void emitError(String message) {
    state = state.copyWith(
      status: PlaybackStatus.error,
      errorMessage: message,
      clearLoadingTrackId: true,
    );
  }

  void setPosition(Duration position) {
    state = state.copyWith(position: position);
  }

  static Duration _parseDuration(String raw) {
    final parts = raw.trim().split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final s = int.tryParse(parts[1]) ?? 0;
      return Duration(minutes: m, seconds: s);
    }
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final s = int.tryParse(parts[2]) ?? 0;
      return Duration(hours: h, minutes: m, seconds: s);
    }
    return const Duration(minutes: 3, seconds: 20);
  }

  @override
  void setQueue(
    List<MusicItem> tracks, {
    int startIndex = 0,
    String? playingFrom,
  }) {
    _queueGenerationToken++;
    _queueManager.setQueue(tracks, startIndex: startIndex);
    final current = _queueManager.currentTrack;
    state = state.copyWith(
      queueVersion: state.queueVersion + 1,
      playingFrom: playingFrom ?? state.playingFrom,
      currentTrack: current,
      status: current != null ? PlaybackStatus.playing : PlaybackStatus.idle,
      position: Duration.zero,
      duration:
          current != null ? _parseDuration(current.duration) : Duration.zero,
      clearErrorMessage: true,
      clearLoadingTrackId: true,
    );
    if (current != null) {
      recordedPlays.add(current);
      unawaited(_handler.loadQueue(_queueManager.queue,
          startIndex: _queueManager.currentIndex));
      unawaited(_handler.play());
    }
  }

  @override
  void selectTrack(
    MusicItem track,
    List<MusicItem> currentList, {
    String? playingFrom,
  }) {
    if (currentList.isEmpty) return;
    final idx = currentList.indexWhere((t) => isSameTrackId(t.id, track.id));
    setQueue(currentList,
        startIndex: idx >= 0 ? idx : 0, playingFrom: playingFrom);
  }

  @override
  int startNewQueue(MusicItem track, {String? playingFrom}) {
    final token = ++_queueGenerationToken;
    setQueue(<MusicItem>[track], startIndex: 0, playingFrom: playingFrom);
    return token;
  }

  @override
  Future<void> appendUpcomingTracks(
    List<MusicItem> tracks, {
    required int token,
    required String forTrackId,
  }) async {
    if (token != _queueGenerationToken) return;
    _queueManager.addTracks(tracks);
    state = state.copyWith(queueVersion: state.queueVersion + 1);
  }

  @override
  Future<void> expandQueueIfNeeded() async {}

  @override
  Future<void> skipToQueueItem(int index) async {
    if (index < 0 || index >= _queueManager.queue.length) return;
    _queueManager.setIndex(index);
    final target = _queueManager.currentTrack;
    if (target != null) {
      await playTrack(target, initialPosition: Duration.zero);
    }
  }

  @override
  Future<void> playTrack(
    MusicItem track, {
    String? playingFrom,
    Duration? initialPosition,
  }) async {
    var idx =
        _queueManager.queue.indexWhere((t) => isSameTrackId(t.id, track.id));
    if (idx < 0) {
      if (_queueManager.queue.isEmpty) {
        _queueManager.setQueue(<MusicItem>[track], startIndex: 0);
        idx = 0;
      } else {
        _queueManager.addTrack(track);
        idx = _queueManager.queue.length - 1;
        _queueManager.setIndex(idx);
      }
    } else {
      _queueManager.setIndex(idx);
    }

    final dur = _parseDuration(track.duration);
    recordedPlays.add(track);
    state = state.copyWith(
      status: PlaybackStatus.playing,
      currentTrack: track,
      position: initialPosition ?? Duration.zero,
      duration:
          dur > Duration.zero ? dur : const Duration(minutes: 3, seconds: 20),
      playingFrom: playingFrom ?? state.playingFrom,
      queueVersion: state.queueVersion + 1,
      clearErrorMessage: true,
      clearLoadingTrackId: true,
    );
    await _handler.loadQueue(_queueManager.queue, startIndex: idx);
    await _handler.play();
  }

  @override
  Future<void> play() async {
    if (state.currentTrack == null && _queueManager.currentTrack == null)
      return;
    final target = state.currentTrack ?? _queueManager.currentTrack!;
    final dur = state.duration > Duration.zero
        ? state.duration
        : _parseDuration(target.duration);
    state = state.copyWith(
      status: PlaybackStatus.playing,
      currentTrack: target,
      duration: dur,
      clearErrorMessage: true,
    );
    await _handler.play();
  }

  @override
  Future<void> pause() async {
    state = state.copyWith(status: PlaybackStatus.paused);
    await _handler.pause();
  }

  @override
  Future<void> togglePlayPause() async {
    if (state.status == PlaybackStatus.playing) {
      await pause();
    } else {
      await play();
    }
  }

  @override
  Future<void> stop() async {
    await _handler.stop();
    state = state.copyWith(
      status: PlaybackStatus.idle,
      position: Duration.zero,
      clearLoadingTrackId: true,
    );
  }

  @override
  Future<void> seek(Duration position) async {
    final maxDur = state.duration > Duration.zero
        ? state.duration
        : const Duration(minutes: 5);
    final clamped = position < Duration.zero
        ? Duration.zero
        : (position > maxDur ? maxDur : position);
    await _handler.seek(clamped);
    state = state.copyWith(position: clamped);
  }

  @override
  Future<void> setVolume(double volume) async {
    final clamped = volume.clamp(0.0, 1.0);
    await _handler.setVolume(clamped);
    state = state.copyWith(volume: clamped);
  }

  @override
  Future<void> next() async {
    final nextTrack = _queueManager.next();
    if (nextTrack != null) {
      await playTrack(nextTrack, initialPosition: Duration.zero);
    } else if (state.repeatMode == RepeatMode.all &&
        _queueManager.queue.isNotEmpty) {
      _queueManager.setIndex(0);
      final first = _queueManager.currentTrack;
      if (first != null) {
        await playTrack(first, initialPosition: Duration.zero);
      }
    }
  }

  @override
  Future<void> previous() async {
    if (state.position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }
    final prevTrack = _queueManager.previous();
    if (prevTrack != null) {
      await playTrack(prevTrack, initialPosition: Duration.zero);
    } else if (state.repeatMode == RepeatMode.all &&
        _queueManager.queue.isNotEmpty) {
      _queueManager.setIndex(_queueManager.queue.length - 1);
      final last = _queueManager.currentTrack;
      if (last != null) {
        await playTrack(last, initialPosition: Duration.zero);
      }
    } else {
      await seek(Duration.zero);
    }
  }

  @override
  Future<void> toggleShuffle() async {
    final nextShuffle = !state.isShuffleEnabled;
    if (nextShuffle) {
      _queueManager.enableShuffle();
    } else {
      _queueManager.disableShuffle();
    }
    state = state.copyWith(
      isShuffleEnabled: nextShuffle,
      queueVersion: state.queueVersion + 1,
    );
  }

  @override
  Future<void> toggleRepeatMode() async {
    state = state.copyWith(repeatMode: nextRepeatMode(state.repeatMode));
  }

  @override
  Future<void> addTrackToQueue(MusicItem track) async {
    _queueManager.addTrack(track);
    await _handler.appendTrack(track);
    state = state.copyWith(
      queueVersion: state.queueVersion + 1,
      queueGenerationStatus: QueueGenerationStatus.ready,
    );
    if (state.currentTrack == null) {
      await playTrack(track);
    }
  }

  @override
  Future<void> playNext(MusicItem track) async {
    if (state.currentTrack == null || _queueManager.queue.isEmpty) {
      await addTrackToQueue(track);
      return;
    }
    final idx =
        (_queueManager.currentIndex + 1).clamp(0, _queueManager.queue.length);
    _queueManager.insertTrack(idx, track);
    await _handler.insertTrack(idx, track);
    state = state.copyWith(queueVersion: state.queueVersion + 1);
  }

  @override
  Future<void> removeTrackAt(int index) async {
    _queueManager.removeTrackAt(index);
    await _handler.removeTrackAt(index);
    if (_queueManager.queue.isEmpty) {
      clearQueue();
    } else {
      state = state.copyWith(
        currentTrack: _queueManager.currentTrack,
        queueVersion: state.queueVersion + 1,
      );
    }
  }

  @override
  Future<void> reorderQueue(int oldIndex, int newIndex) async {
    _queueManager.reorder(oldIndex, newIndex);
    await _handler.reorderQueue(oldIndex, newIndex);
    state = state.copyWith(
      currentTrack: _queueManager.currentTrack,
      queueVersion: state.queueVersion + 1,
    );
  }

  @override
  void clearQueue() {
    _queueManager.clear();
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

  @override
  void setRoomListener(bool value) {
    _handler.setRoomListener(value);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Deterministic local media repository backed by in-memory fixtures.
class FakeMediaRepository implements MediaRepository {
  List<MediaSong> songs;
  List<MediaAlbum> albums;
  List<MediaArtist> artists;
  List<MediaGenre> genres;
  List<MediaPlaylist> playlists;
  List<MediaFolder> folders;
  LibraryFolderPreferences preferences;
  bool hasPermission;
  String? scanError;
  Duration? scanDelay;
  int scanCount = 0;

  FakeMediaRepository({
    List<MediaSong>? songs,
    List<MediaAlbum>? albums,
    List<MediaArtist>? artists,
    this.genres = const <MediaGenre>[],
    this.playlists = const <MediaPlaylist>[],
    List<MediaFolder>? folders,
    this.preferences = const LibraryFolderPreferences(),
    this.hasPermission = true,
    this.scanError,
    this.scanDelay,
  })  : songs = List<MediaSong>.from(songs ?? TestFixtures.sampleLocalSongs),
        albums = List<MediaAlbum>.from(albums ?? TestFixtures.sampleAlbums),
        artists =
            List<MediaArtist>.from(artists ?? TestFixtures.sampleMediaArtists),
        folders = List<MediaFolder>.from(folders ?? TestFixtures.sampleFolders);

  @override
  Future<bool> checkAndRequestPermissions() async => hasPermission;

  Future<void> _maybeDelayOrThrow() async {
    if (scanDelay != null) {
      await Future<void>.delayed(scanDelay!);
    }
    if (scanError != null) {
      throw Exception(scanError);
    }
  }

  @override
  Future<List<MediaSong>> getSongs({bool forceRefresh = false}) async {
    scanCount++;
    await _maybeDelayOrThrow();
    return List<MediaSong>.unmodifiable(songs);
  }

  @override
  Future<List<MediaAlbum>> getAlbums({bool forceRefresh = false}) async {
    await _maybeDelayOrThrow();
    return List<MediaAlbum>.unmodifiable(albums);
  }

  @override
  Future<List<MediaArtist>> getArtists({bool forceRefresh = false}) async {
    await _maybeDelayOrThrow();
    return List<MediaArtist>.unmodifiable(artists);
  }

  @override
  Future<List<MediaGenre>> getGenres({bool forceRefresh = false}) async =>
      List<MediaGenre>.unmodifiable(genres);

  @override
  Future<List<MediaPlaylist>> getPlaylists({bool forceRefresh = false}) async =>
      List<MediaPlaylist>.unmodifiable(playlists);

  @override
  Future<List<MediaFolder>> getFolders({bool forceRefresh = false}) async =>
      List<MediaFolder>.unmodifiable(folders);

  @override
  Future<LibraryFolderPreferences> getFolderPreferences() async => preferences;

  @override
  Future<void> saveFolderPreferences(LibraryFolderPreferences updated) async {
    preferences = updated;
    for (final path in updated.includedFolders) {
      if (!folders.any((f) => f.path.toLowerCase() == path.toLowerCase())) {
        final name = path
                .split(RegExp(r'[/\\]'))
                .where((s) => s.isNotEmpty)
                .lastOrNull ??
            path;
        folders.add(MediaFolder(name: name, path: path, trackCount: 0));
      }
    }
  }
}

/// In-memory [AuthRepository] avoiding Supabase initialization/network calls.
class FakeAuthRepository implements AuthRepository {
  final StreamController<AuthUser?> _controller =
      StreamController<AuthUser?>.broadcast();
  AuthUser? _currentUser;
  String? signInError;
  String? signUpError;

  FakeAuthRepository({AuthUser? initialUser}) : _currentUser = initialUser;

  void emitUser(AuthUser? user) {
    _currentUser = user;
    if (!_controller.isClosed) {
      _controller.add(user);
    }
  }

  @override
  Stream<AuthUser?> get authStateChanges => _controller.stream;

  @override
  AuthUser? get currentUser => _currentUser;

  @override
  Future<AuthUser> signInWithEmailAndPassword({
    required String email,
    required String password,
  }) async {
    if (signInError != null) {
      throw Exception(signInError);
    }
    final user = AuthUser(
      uid: TestFixtures.sampleAuthUser.uid,
      email: email,
      displayName: TestFixtures.sampleAuthUser.displayName,
      isEmailVerified: true,
    );
    emitUser(user);
    return user;
  }

  @override
  Future<AuthUser> signUpWithEmailAndPassword({
    required String email,
    required String password,
    required String displayName,
    String? emailRedirectTo,
  }) async {
    if (signUpError != null) {
      throw Exception(signUpError);
    }
    final user = AuthUser(
      uid: 'user_new_${email.hashCode.abs()}',
      email: email,
      displayName: displayName,
      isEmailVerified: true,
    );
    emitUser(user);
    return user;
  }

  @override
  Future<void> resendVerificationEmail(
    String email, {
    String? redirectTo,
  }) async {}

  @override
  Future<AuthUser?> refreshCurrentUser() async => _currentUser;

  @override
  Future<void> reauthenticateWithPassword({
    required String email,
    required String password,
  }) async {}

  @override
  Future<void> deleteAccount() async {
    emitUser(null);
  }

  @override
  Future<void> sendPasswordResetEmail(String email,
      {String? redirectTo}) async {}

  @override
  Future<void> updatePassword(String newPassword) async {}

  @override
  Future<void> signOut() async {
    emitUser(null);
  }
}

/// Deterministic [AuthController] replacement that never touches Supabase.
class FakeAuthController extends StateNotifier<AuthState>
    implements AuthController {
  final Ref _ref;
  final FakeAuthRepository _authRepo;
  bool signedOutCalled = false;

  FakeAuthController(this._ref, this._authRepo, {AuthState? initialState})
      : super(initialState ?? const AuthState());

  @override
  bool get isAuthenticated => state.user != null || state.isOfflineMock;

  @override
  String? get currentUserId =>
      _authRepo.currentUser?.uid ??
      (state.isOfflineMock ? 'offline_guest_user' : null);

  @override
  Future<bool> signIn(String email, String password) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      _ref.read(guestModeProvider.notifier).state = false;
      await _authRepo.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      state = const AuthState(isLoading: false, isOfflineMock: true);
      return true;
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString().replaceFirst('Exception: ', ''),
      );
      return false;
    }
  }

  @override
  Future<bool> signUp(String email, String password, String displayName) async {
    state = state.copyWith(isLoading: true, errorMessage: null);
    try {
      _ref.read(guestModeProvider.notifier).state = false;
      await _authRepo.signUpWithEmailAndPassword(
        email: email,
        password: password,
        displayName: displayName,
      );
      state = const AuthState(isLoading: false, isOfflineMock: true);
      return true;
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        errorMessage: e.toString().replaceFirst('Exception: ', ''),
      );
      return false;
    }
  }

  @override
  Future<void> signOut() async {
    signedOutCalled = true;
    _ref.read(guestModeProvider.notifier).state = false;
    await _authRepo.signOut();
    state = const AuthState(user: null, isLoading: false, isOfflineMock: false);
  }

  @override
  Future<void> handleAuthenticatedUserForTesting(String userId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class FakeUserProfileRepository implements UserProfileRepository {
  final Map<String, UserProfile> _profiles = <String, UserProfile>{};
  String? errorOnSave;

  FakeUserProfileRepository({UserProfile? initialProfile}) {
    if (initialProfile != null) {
      _profiles[initialProfile.uid] = initialProfile;
    }
  }

  @override
  Future<UserProfile?> getUserProfile(String uid) async => _profiles[uid];

  @override
  Future<void> saveUserProfile(UserProfile profile) async {
    if (errorOnSave != null) {
      throw Exception(errorOnSave);
    }
    _profiles[profile.uid] = profile;
  }

  @override
  Future<UserProfile> completeOnboarding({
    required String uid,
    required List<ArtistSummary> artists,
    String? displayName,
    String? email,
  }) async {
    final existing = _profiles[uid] ??
        UserProfile.initial(
          uid: uid,
          email: email ?? 'listener@miee.app',
          displayName: displayName ?? 'Revanth',
        );
    final updated = existing.copyWith(
      displayName: displayName ?? existing.displayName,
      email: email ?? existing.email,
      onboardingCompleted: true,
      selectedArtistIds: artists.map((a) => a.id).toList(),
      selectedArtists: artists,
      preferredLanguages: artists.expand((a) => a.languages).toSet().toList(),
    );
    _profiles[uid] = updated;
    return updated;
  }

  @override
  Future<void> clearCache(String uid) async {
    _profiles.remove(uid);
  }
}

class FakeProfileRepository implements ProfileRepository {
  ProfileModel _profile;

  FakeProfileRepository({ProfileModel? initialProfile})
      : _profile = initialProfile ?? ProfileModel.guestProfile();

  @override
  Future<ProfileModel> getProfile(
          {String? userId, bool isGuest = false}) async =>
      _profile;

  @override
  Future<void> saveProfile(ProfileModel profile) async {
    _profile = profile;
  }
}

class FakeArtistRepository implements ArtistRepository {
  List<ArtistModel> artists;
  List<ArtistAlbum> albums;
  List<ArtistTopTrack> topTracks;
  String? errorMessage;
  bool throwOnceThenRecover;
  int _detailCalls = 0;

  FakeArtistRepository({
    List<ArtistModel>? artists,
    List<ArtistAlbum>? albums,
    List<ArtistTopTrack>? topTracks,
    this.errorMessage,
    this.throwOnceThenRecover = false,
  })  : artists = List<ArtistModel>.from(
          artists ?? TestFixtures.sampleOnlineArtists,
        ),
        albums = List<ArtistAlbum>.from(
          albums ?? TestFixtures.sampleArtistAlbums,
        ),
        topTracks = List<ArtistTopTrack>.from(
          topTracks ??
              const <ArtistTopTrack>[
                ArtistTopTrack(
                  id: 'dQw4w9WgXcQ',
                  title: 'Midnight Echo',
                  artistName: 'Velvet Ensemble',
                  durationSeconds: 200,
                  albumCover: 'https://example.com/art1.png',
                  albumTitle: 'Garnet Tapes',
                ),
                ArtistTopTrack(
                  id: 'kJQP7kiw5Fk',
                  title: 'Garnet Horizon',
                  artistName: 'Velvet Ensemble',
                  durationSeconds: 250,
                  albumCover: 'https://example.com/art2.png',
                  albumTitle: 'Velvet Nights',
                ),
              ],
        );

  void _maybeThrowForDetail() {
    _detailCalls++;
    if (errorMessage != null) {
      if (throwOnceThenRecover && _detailCalls > 1) {
        errorMessage = null;
      } else {
        throw Exception(errorMessage);
      }
    }
  }

  @override
  Future<List<ArtistModel>> getPopularArtists({String? language}) async {
    if (errorMessage != null) throw Exception(errorMessage);
    if (language == null || language == 'All') return artists;
    return artists.where((a) => a.matchesLanguage(language)).toList();
  }

  @override
  Future<List<ArtistModel>> searchArtists(
    String query, {
    String? language,
  }) async {
    if (errorMessage != null) throw Exception(errorMessage);
    final q = query.trim().toLowerCase();
    return artists
        .where(
          (a) =>
              a.name.toLowerCase().contains(q) &&
              (language == null ||
                  language == 'All' ||
                  a.matchesLanguage(language)),
        )
        .toList();
  }

  @override
  Future<List<ArtistModel>> getRelatedArtists(String artistId) async {
    if (errorMessage != null) throw Exception(errorMessage);
    return artists.where((a) => a.id != artistId).toList();
  }

  @override
  Future<ArtistModel?> getArtistDetails(String artistId) async {
    _maybeThrowForDetail();
    return artists.where((a) => a.id == artistId).firstOrNull;
  }

  @override
  Future<List<ArtistAlbum>> getArtistAlbums(String artistId) async {
    if (errorMessage != null) throw Exception(errorMessage);
    return albums;
  }

  @override
  Future<List<ArtistTopTrack>> getArtistTopTracks(String artistId) async {
    if (errorMessage != null) throw Exception(errorMessage);
    return topTracks;
  }

  @override
  List<String> getSupportedLanguages() => const <String>[
        'All',
        'Tamil',
        'Hindi',
        'English',
        'Telugu',
        'Malayalam',
        'Kannada',
      ];
}

class FakeYouTubeRepository extends YouTubeRepository {
  List<YouTubeVideo> videos;
  List<OnlinePlaylist> playlists;
  String? errorMessage;
  bool throwOnceThenRecover;
  int _playlistCalls = 0;

  FakeYouTubeRepository({
    List<YouTubeVideo>? videos,
    List<OnlinePlaylist>? playlists,
    this.errorMessage,
    this.throwOnceThenRecover = false,
  })  : videos = List<YouTubeVideo>.from(
          videos ?? TestFixtures.sampleYouTubeVideos,
        ),
        playlists = List<OnlinePlaylist>.from(
          playlists ?? TestFixtures.sampleOnlinePlaylists,
        );

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    dynamic cancelToken,
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async {
    if (errorMessage != null) throw Exception(errorMessage);
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const <YouTubeVideo>[];
    return videos
        .where(
          (v) =>
              v.title.toLowerCase().contains(q) ||
              v.artist.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Future<List<YouTubeVideo>> getArtistTracks(
    String artistName, {
    int page = 1,
    int limit = 15,
    List<String> preferredLanguages = const <String>[],
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async {
    if (errorMessage != null) throw Exception(errorMessage);
    return videos.take(limit).toList();
  }

  @override
  Future<List<OnlinePlaylist>> searchPlaylists(String query) async {
    final q = query.trim().toLowerCase();
    return playlists
        .where(
          (p) =>
              p.title.toLowerCase().contains(q) ||
              p.author.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Future<List<YouTubeVideo>> getPlaylistVideos(
    String playlistId, {
    int limit = 50,
  }) async {
    _playlistCalls++;
    if (errorMessage != null) {
      if (throwOnceThenRecover && _playlistCalls > 1) {
        errorMessage = null;
      } else {
        throw Exception(errorMessage);
      }
    }
    if (playlistId == 'missing_id') return const <YouTubeVideo>[];
    return videos.take(limit).toList();
  }

  @override
  Future<List<String>> getSuggestions(String query) async {
    final q = query.trim().toLowerCase();
    return videos
        .map((v) => v.title)
        .where((t) => t.toLowerCase().contains(q))
        .toList();
  }
}

class FakeSearchRepository extends SearchRepository {
  List<YouTubeVideo> onlineVideos;
  List<ArtistModel> onlineArtists;
  List<ArtistAlbum> onlineAlbums;
  List<OnlinePlaylist> onlinePlaylists;
  final List<String> _recentSearches;
  bool shouldThrowError;
  bool throwOnceThenRecover;
  Duration? artificialDelay;
  int searchCallCount = 0;

  FakeSearchRepository({
    List<YouTubeVideo>? onlineVideos,
    List<ArtistModel>? onlineArtists,
    List<ArtistAlbum>? onlineAlbums,
    List<OnlinePlaylist>? onlinePlaylists,
    List<String>? recentSearches,
    this.shouldThrowError = false,
    this.throwOnceThenRecover = false,
    this.artificialDelay,
  })  : onlineVideos = List<YouTubeVideo>.from(
          onlineVideos ?? TestFixtures.sampleYouTubeVideos,
        ),
        onlineArtists = List<ArtistModel>.from(
          onlineArtists ?? TestFixtures.sampleOnlineArtists,
        ),
        onlineAlbums = List<ArtistAlbum>.from(
          onlineAlbums ?? TestFixtures.sampleArtistAlbums,
        ),
        onlinePlaylists = List<OnlinePlaylist>.from(
          onlinePlaylists ?? TestFixtures.sampleOnlinePlaylists,
        ),
        _recentSearches = List<String>.from(recentSearches ?? const <String>[]),
        super(
          localSearch: LocalSearchService(),
          youtubeRepository: FakeYouTubeRepository(
            videos: onlineVideos,
            playlists: onlinePlaylists,
          ),
          artistRepository: FakeArtistRepository(
            artists: onlineArtists,
            albums: onlineAlbums,
          ),
          playbackSourceResolver: PlaybackSourceResolver(),
        );

  List<String> get initialRecentSearches =>
      List<String>.unmodifiable(_recentSearches);

  @override
  List<String> getRecentSearches() {
    if (Hive.isBoxOpen(HiveBoxes.searchHistory)) {
      return List<String>.unmodifiable(
        Hive.box<String>(HiveBoxes.searchHistory).values.toList().reversed,
      );
    }
    return List<String>.unmodifiable(_recentSearches);
  }

  @override
  Future<void> addRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    _recentSearches
      ..removeWhere((q) => q.toLowerCase() == trimmed.toLowerCase())
      ..insert(0, trimmed);
    if (Hive.isBoxOpen(HiveBoxes.searchHistory)) {
      final box = Hive.box<String>(HiveBoxes.searchHistory);
      final existingKey = box.keys.cast<dynamic>().firstWhere(
            (k) => box.get(k)?.toLowerCase() == trimmed.toLowerCase(),
            orElse: () => null,
          );
      if (existingKey != null) {
        await box.delete(existingKey);
      }
      await box.add(trimmed);
    }
  }

  @override
  Future<void> removeRecentSearch(String query) async {
    _recentSearches.removeWhere((q) => q == query);
    if (Hive.isBoxOpen(HiveBoxes.searchHistory)) {
      final box = Hive.box<String>(HiveBoxes.searchHistory);
      final existingKey = box.keys.cast<dynamic>().firstWhere(
            (k) => box.get(k) == query,
            orElse: () => null,
          );
      if (existingKey != null) {
        await box.delete(existingKey);
      }
    }
  }

  @override
  Future<void> clearRecentSearches() async {
    _recentSearches.clear();
    if (Hive.isBoxOpen(HiveBoxes.searchHistory)) {
      await Hive.box<String>(HiveBoxes.searchHistory).clear();
    }
  }

  @override
  Future<List<YouTubeVideo>> searchYouTube(
    String query, {
    SearchRankingConfig? config,
    bool enrichSynchronously = false,
    CancelToken? cancelToken,
    void Function(List<YouTubeVideo>)? onPartialResults,
    List<String> preferredLanguages = const [],
  }) async {
    searchCallCount++;
    if (artificialDelay != null) {
      await Future<void>.delayed(artificialDelay!);
    }
    if (shouldThrowError) {
      if (throwOnceThenRecover && searchCallCount > 1) {
        shouldThrowError = false;
      } else {
        throw Exception('Network error: unable to reach search service');
      }
    }
    final q = query.trim().toLowerCase();
    return onlineVideos
        .where(
          (v) =>
              v.title.toLowerCase().contains(q) ||
              v.artist.toLowerCase().contains(q) ||
              (v.albumName?.toLowerCase().contains(q) ?? false),
        )
        .toList();
  }

  @override
  Future<List<YouTubeVideo>> enrichYouTubeResults(
    List<YouTubeVideo> videos,
  ) async =>
      videos;

  @override
  Future<List<ArtistModel>> searchArtists(
    String query, {
    CancelToken? cancelToken,
  }) async {
    final q = query.trim().toLowerCase();
    return onlineArtists
        .where((a) => a.name.toLowerCase().contains(q))
        .toList();
  }

  @override
  Future<List<ArtistAlbum>> searchAlbums(
    String query, {
    List<ArtistModel>? matchedArtists,
    CancelToken? cancelToken,
  }) async {
    final q = query.trim().toLowerCase();
    return onlineAlbums
        .where(
          (a) =>
              a.title.toLowerCase().contains(q) ||
              a.artistName.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Future<List<OnlinePlaylist>> searchPlaylists(
    String query, {
    CancelToken? cancelToken,
  }) async {
    final q = query.trim().toLowerCase();
    return onlinePlaylists
        .where(
          (p) =>
              p.title.toLowerCase().contains(q) ||
              p.author.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Future<List<MusicSuggestion>> getLiveMusicSuggestions({
    required String query,
    List<MediaSong> localSongs = const <MediaSong>[],
    List<MediaArtist> localArtists = const <MediaArtist>[],
    List<MediaAlbum> localAlbums = const <MediaAlbum>[],
    List<MediaPlaylist> localPlaylists = const <MediaPlaylist>[],
    CancelToken? cancelToken,
  }) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const <MusicSuggestion>[];
    final suggestions = <MusicSuggestion>[];
    for (final a
        in onlineArtists.where((a) => a.name.toLowerCase().contains(q))) {
      suggestions.add(
        MusicSuggestion(
          id: a.id,
          title: a.name,
          imageUrl: a.imageUrl,
          type: SuggestionType.artist,
          isOnline: true,
          source: 'YouTube',
          entity: a,
        ),
      );
    }
    for (final v
        in onlineVideos.where((v) => v.title.toLowerCase().contains(q))) {
      suggestions.add(
        MusicSuggestion(
          id: v.id,
          title: v.title,
          subtitle: v.artist,
          imageUrl: v.imageUrl,
          type: SuggestionType.song,
          isOnline: true,
          source: 'YouTube',
          entity: v,
        ),
      );
    }
    for (final s
        in localSongs.where((s) => s.title.toLowerCase().contains(q))) {
      suggestions.add(
        MusicSuggestion(
          id: s.id,
          title: s.title,
          subtitle: s.artist,
          imageUrl: s.artworkPath,
          type: SuggestionType.song,
          isOnline: false,
          source: 'Local',
          entity: s,
        ),
      );
    }
    suggestions.add(
      MusicSuggestion(
        id: 'search_query_$query',
        title: 'Search for "$query"',
        type: SuggestionType.searchQuery,
        entity: query.trim(),
      ),
    );
    return suggestions;
  }

  @override
  Future<List<String>> getSuggestions(String query) async {
    final q = query.trim().toLowerCase();
    return onlineVideos
        .map((v) => v.title)
        .where((t) => t.toLowerCase().contains(q))
        .toList();
  }
}

class FakeLyricsRepository implements LyricsRepository {
  LyricsData lyrics;
  String? errorMessage;

  FakeLyricsRepository({
    this.lyrics = TestFixtures.sampleSyncedLyrics,
    this.errorMessage,
  });

  @override
  Future<LyricsData> getLyrics(MusicItem track) async {
    if (errorMessage != null) {
      throw Exception(errorMessage);
    }
    return lyrics;
  }

  @override
  void clearCache() {}
}

class FakeArtworkResolver extends ArtworkResolver {
  FakeArtworkResolver() : super(cacheImagesLocally: false);

  @override
  Future<ResolvedArtwork> resolve(
    ArtworkQuery query, {
    bool forceRefresh = false,
  }) async {
    return ResolvedArtwork.neutralFallback();
  }
}

class FakeListeningHistoryRepository implements ListeningHistoryRepository {
  final List<ListeningEvent> events;
  String? errorMessage;

  FakeListeningHistoryRepository({
    List<ListeningEvent>? events,
    this.errorMessage,
  }) : events = List<ListeningEvent>.from(events ?? const <ListeningEvent>[]);

  @override
  Future<void> recordListeningEvent({
    required String? uid,
    required MusicItem track,
    required int listenedSec,
    required int durationSec,
  }) async {
    events.insert(
      0,
      ListeningEvent(
        id: 'ev_${events.length + 1}',
        trackId: track.id,
        title: track.title,
        artist: track.artist,
        source: track.isYoutube ? 'youtube' : 'local',
        timestamp: DateTime.now(),
        durationSec: durationSec,
        listenedSec: listenedSec,
        completionRatio: durationSec > 0 ? listenedSec / durationSec : 0.0,
      ),
    );
  }

  @override
  Future<List<ListeningEvent>> getRecentHistory({
    required String? uid,
    int limit = 30,
  }) async {
    return events.take(limit).toList();
  }

  @override
  Future<void> clearHistory(String? uid) async {
    events.clear();
  }
}

class FakeRoomRepository extends RoomRepository {
  final Map<String, ListeningRoom> _rooms = <String, ListeningRoom>{};
  final Map<String, List<RoomMessage>> _messages =
      <String, List<RoomMessage>>{};
  String? joinError;

  FakeRoomRepository({this.joinError});

  @override
  Future<ListeningRoom> createRoom({
    required String name,
    int capacity = 5,
  }) async {
    final room = ListeningRoom(
      id: 'room_${_rooms.length + 1}',
      hostId: TestFixtures.sampleAuthUser.uid,
      joinCode: 'VELVET',
      name: name.trim().isEmpty ? 'Miee Jam' : name.trim(),
      capacity: capacity,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    _rooms[room.id] = room;
    _messages[room.id] = <RoomMessage>[];
    return room;
  }

  @override
  Future<Map<String, dynamic>> joinRoom(String joinCode) async {
    if (joinError != null) {
      throw Exception(joinError);
    }
    final cleaned = joinCode.trim().toUpperCase();
    if (cleaned.length != 6) {
      throw ArgumentError('Join code must be 6 characters.');
    }
    final existing =
        _rooms.values.where((r) => r.joinCode == cleaned).firstOrNull;
    final room = existing ??
        ListeningRoom(
          id: 'room_joined_1',
          hostId: 'host_other',
          joinCode: cleaned,
          name: 'Joined Velvet Room',
          createdAt: DateTime.now(),
          updatedAt: DateTime.now(),
        );
    _rooms[room.id] = room;
    _messages.putIfAbsent(room.id, () => <RoomMessage>[]);
    return <String, dynamic>{
      'success': true,
      'room_id': room.id,
      'role': 'listener',
    };
  }

  @override
  Future<ListeningRoom?> getRoom(String roomId) async => _rooms[roomId];

  @override
  Future<List<RoomMember>> getRoomMembers(String roomId) async => <RoomMember>[
        RoomMember(
          id: 'mem_1',
          roomId: roomId,
          userId: TestFixtures.sampleAuthUser.uid,
          role: 'host',
          displayName: 'Revanth',
          joinedAt: DateTime.now(),
          lastSeenAt: DateTime.now(),
        ),
      ];

  @override
  Future<RoomPlaybackState?> getRoomState(String roomId) async =>
      RoomPlaybackState(
        roomId: roomId,
        updatedAt: DateTime.now(),
      );

  @override
  Future<void> updatePlaybackState(RoomPlaybackState state) async {}

  @override
  Future<List<RoomMessage>> getRoomMessages(
    String roomId, {
    int limit = 100,
  }) async =>
      List<RoomMessage>.from(_messages[roomId] ?? const <RoomMessage>[]);

  @override
  Future<RoomMessage> sendMessage({
    required String roomId,
    required String content,
    String type = 'text',
    String? trackId,
    String? trackTitle,
    String? trackArtist,
    String? trackImageUrl,
    bool isYoutube = true,
  }) async {
    final msg = RoomMessage(
      id: 'msg_${DateTime.now().microsecondsSinceEpoch}',
      roomId: roomId,
      userId: TestFixtures.sampleAuthUser.uid,
      userName: 'Revanth',
      content: content.trim(),
      type: type,
      trackId: trackId,
      trackTitle: trackTitle,
      trackArtist: trackArtist,
      trackImageUrl: trackImageUrl,
      isYoutube: isYoutube,
      createdAt: DateTime.now(),
    );
    _messages.putIfAbsent(roomId, () => <RoomMessage>[]).add(msg);
    return msg;
  }

  @override
  sb.RealtimeChannel? subscribeToRoom({
    required String roomId,
    required void Function(RoomPlaybackState state) onStateChanged,
    required void Function() onMembersChanged,
    void Function(RoomMessage message)? onMessageReceived,
    void Function()? onRoomEnded,
  }) =>
      null;

  @override
  Future<void> unsubscribeChannel(String roomId) async {}

  @override
  Future<void> leaveRoom(String roomId) async {}

  @override
  Future<void> endRoom(String roomId) async {}
}

class FakeDailyMixNotifier extends DailyMixNotifier {
  final Future<DailyMixSnapshot> Function()? _loader;
  final DailyMixSnapshot _initial;

  FakeDailyMixNotifier({
    DailyMixSnapshot? initial,
    Future<DailyMixSnapshot> Function()? loader,
  })  : _initial = initial ?? DailyMixSnapshot.empty('guest'),
        _loader = loader;

  @override
  Future<DailyMixSnapshot> build() async {
    final loader = _loader;
    if (loader != null) {
      return loader();
    }
    return _initial;
  }

  @override
  Future<void> refresh() async {
    state = AsyncValue<DailyMixSnapshot>.data(await build());
  }
}

class FakeConnectNotifier extends StateNotifier<ConnectState>
    implements ConnectNotifier {
  static final ConnectDevice _thisDevice = ConnectDevice(
    id: 'local_desktop_1',
    name: 'WINDOWS PC (Miee)',
    type: DeviceType.desktop,
    protocol: DeviceProtocol.thisDevice,
    isCurrent: true,
    lastSeen: DateTime(2026, 11, 30),
  );

  FakeConnectNotifier({List<ConnectDevice>? extraDevices})
      : super(
          ConnectState(
            currentDevice: _thisDevice,
            activeDevice: _thisDevice,
            availableDevices: <ConnectDevice>[
              _thisDevice,
              ...?extraDevices,
            ],
          ),
        );

  @override
  Future<void> selectDevice(ConnectDevice device) async {
    state = state.copyWith(activeDevice: device, remoteVolume: device.volume);
  }

  @override
  Future<void> remoteSetVolume(double volume) async {
    state = state.copyWith(remoteVolume: volume.clamp(0.0, 1.0));
  }

  @override
  Future<void> disconnectToThisDevice() async {
    state = state.copyWith(activeDevice: state.currentDevice);
  }

  @override
  Future<void> remotePlay() async {}

  @override
  Future<void> remotePause() async {}

  @override
  Future<void> remoteSeek(Duration position) async {}

  @override
  Future<void> remoteNext() async {}

  @override
  Future<void> remotePrevious() async {}
}

class FakeNetworkMonitor implements NetworkMonitor {
  @override
  Stream<bool> get onConnectivityChanged => const Stream<bool>.empty();

  @override
  Future<bool> get isConnected async => false;
}

class FakeSyncManager implements SyncManager {
  @override
  final Duration reconnectDebounceDuration = const Duration(milliseconds: 750);

  SyncState get currentState => SyncState.initial();

  Stream<SyncState> get stateStream => const Stream<SyncState>.empty();

  @override
  Future<void> queueOperation(OfflineOperation op) async {}

  @override
  Future<void> triggerSync({bool force = false}) async {}

  @override
  Future<void> migrateGuestPlaylists(String userId) async {}

  @override
  void dispose() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
