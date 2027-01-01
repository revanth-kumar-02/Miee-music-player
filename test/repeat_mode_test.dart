import 'dart:async';

import 'package:audio_service/audio_service.dart' hide PlaybackState;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'package:Miee/app/theme/app_colors.dart';
import 'package:Miee/core/audio/audio_handler.dart';
import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/audio/youtube_audio_service.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/core/storage/adapters/queue_snapshot.dart';
import 'package:Miee/core/storage/adapters/track_hive_model.dart';
import 'package:Miee/features/artwork/data/artwork_resolver_impl.dart';
import 'package:Miee/features/artwork/domain/artwork_query.dart';
import 'package:Miee/features/artwork/domain/resolved_artwork.dart';
import 'package:Miee/features/artwork/presentation/artwork_providers.dart';
import 'package:Miee/features/history/domain/listening_event.dart';
import 'package:Miee/features/history/domain/listening_history_repository.dart';
import 'package:Miee/features/history/providers/history_providers.dart';
import 'package:Miee/features/library/data/preferences_repository.dart';
import 'package:Miee/features/library/data/queue_state_repository.dart';
import 'package:Miee/features/library/data/recently_played_repository.dart';
import 'package:Miee/features/library/providers/library_providers.dart';
import 'package:Miee/features/media/providers/media_providers.dart';
import 'package:Miee/features/player/presentation/player_page.dart';
import 'package:Miee/features/playlists/providers/playlist_providers.dart';
import 'package:Miee/features/rooms/providers/room_providers.dart';
import 'package:Miee/features/search/data/playback_source_resolver.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
import 'package:Miee/features/youtube/providers/youtube_providers.dart';
import 'package:Miee/shared/models/music_item.dart';
import 'package:Miee/shared/models/track.dart';

class _StubYouTubeRepository extends YouTubeRepository {
  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    dynamic cancelToken,
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async =>
      const [];
}

class _RepeatFakeAudioPlayer extends AudioPlayer {
  bool _playing = false;
  ProcessingState _procState = ProcessingState.idle;
  LoopMode _loopMode = LoopMode.off;
  bool _shuffleEnabled = false;
  Duration _pos = Duration.zero;
  double _volume = 1.0;

  final List<LoopMode> setLoopModeHistory = [];
  final List<Completer<void>> loopModeGates = [];
  int setAudioSourceCalls = 0;

  final _stateCtrl = StreamController<PlayerState>.broadcast();
  final _posCtrl = StreamController<Duration>.broadcast();
  final _durCtrl = StreamController<Duration?>.broadcast();
  final _bufCtrl = StreamController<Duration>.broadcast();
  final _eventCtrl = StreamController<PlaybackEvent>.broadcast();
  final _errCtrl = StreamController<PlayerException>.broadcast();

  _RepeatFakeAudioPlayer() : super(handleInterruptions: false);

  @override
  bool get playing => _playing;
  @override
  ProcessingState get processingState => _procState;
  @override
  LoopMode get loopMode => _loopMode;
  @override
  bool get shuffleModeEnabled => _shuffleEnabled;
  @override
  Duration get position => _pos;
  @override
  Duration get bufferedPosition => _pos;
  @override
  Duration? get duration => const Duration(minutes: 3);
  @override
  double get volume => _volume;

  @override
  Stream<PlayerState> get playerStateStream => _stateCtrl.stream;
  @override
  Stream<Duration> get positionStream => _posCtrl.stream;
  @override
  Stream<Duration?> get durationStream => _durCtrl.stream;
  @override
  Stream<Duration> get bufferedPositionStream => _bufCtrl.stream;
  @override
  Stream<PlaybackEvent> get playbackEventStream => _eventCtrl.stream;
  @override
  Stream<PlayerException> get errorStream => _errCtrl.stream;

  void simulatePosition(Duration pos) {
    _pos = pos;
    _posCtrl.add(pos);
  }

  /// Mimics real ExoPlayer completion behavior:
  /// - In `LoopMode.one`, ExoPlayer loops internally without firing `STATE_ENDED`
  ///   (position resets to 0 and playback continues).
  /// - In `LoopMode.off` (including our handler's Repeat All engine mode),
  ///   ExoPlayer emits `ProcessingState.completed`.
  void simulateTrackEnd() {
    if (_loopMode == LoopMode.one) {
      _pos = Duration.zero;
      _posCtrl.add(Duration.zero);
      return;
    }
    _pos = const Duration(minutes: 3);
    _posCtrl.add(_pos);
    _procState = ProcessingState.completed;
    _stateCtrl.add(PlayerState(_playing, ProcessingState.completed));
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    Duration? initialPosition,
    int? initialIndex,
  }) async {
    setAudioSourceCalls++;
    _pos = initialPosition ?? Duration.zero;
    _posCtrl.add(_pos);
    _durCtrl.add(const Duration(minutes: 3));
    _procState = ProcessingState.ready;
    _stateCtrl.add(PlayerState(_playing, _procState));
    return const Duration(minutes: 3);
  }

  @override
  Future<Duration?> setUrl(
    String url, {
    Map<String, String>? headers,
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) =>
      setAudioSource(
        AudioSource.uri(Uri.parse(url), headers: headers, tag: tag),
        initialPosition: initialPosition,
        preload: preload,
      );

  @override
  Future<void> play() async {
    _playing = true;
    _procState = ProcessingState.ready;
    _stateCtrl.add(PlayerState(true, _procState));
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _stateCtrl.add(PlayerState(false, _procState));
  }

  @override
  Future<void> stop() async {
    _playing = false;
    _procState = ProcessingState.idle;
    _stateCtrl.add(PlayerState(false, _procState));
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    if (position != null) {
      _pos = position;
      _posCtrl.add(position);
    }
  }

  @override
  Future<void> setVolume(double volume) async => _volume = volume;

  @override
  Future<void> setLoopMode(LoopMode mode) async {
    if (loopModeGates.isNotEmpty) {
      final gate = loopModeGates.removeAt(0);
      await gate.future;
    }
    _loopMode = mode;
    setLoopModeHistory.add(mode);
  }

  @override
  Future<void> setShuffleModeEnabled(bool enabled) async {
    _shuffleEnabled = enabled;
  }

  @override
  Future<void> dispose() async {
    await _stateCtrl.close();
    await _posCtrl.close();
    await _durCtrl.close();
    await _bufCtrl.close();
    await _eventCtrl.close();
    await _errCtrl.close();
  }
}

class _InMemoryQueueStateRepo implements QueueStateRepository {
  QueueSnapshot? snapshot;

  _InMemoryQueueStateRepo([this.snapshot]);

  @override
  List<MusicItem>? loadQueueTracks() =>
      snapshot?.queue.map((e) => e.toTrack()).toList();

  @override
  QueueSnapshot? loadSnapshot() => snapshot;

  @override
  Future<void> saveSnapshot({
    required List<MusicItem> queue,
    required int currentIndex,
    required int positionMs,
    required bool isShuffleEnabled,
    required String repeatMode,
  }) async {
    snapshot = QueueSnapshot(
      queue: queue
          .map((t) => TrackHiveModel(
                id: t.id,
                title: t.title,
                artist: t.artist,
                imageUrl: t.imageUrl,
                duration: t.duration,
                filePath: t.filePath,
              ))
          .toList(),
      currentIndex: currentIndex,
      positionMs: positionMs,
      isShuffleEnabled: isShuffleEnabled,
      repeatMode: repeatMode,
    );
  }

  @override
  Future<void> clear() async => snapshot = null;
}

class _FakePreferencesRepo implements PreferencesRepository {
  @override
  double getPlaybackSpeed() => 1.0;
  @override
  String getRepeatMode() => 'off';
  @override
  bool getShuffle() => false;
  @override
  String getSourceSelectionMode() => 'smart';
  @override
  bool getResumePlayback() => false;
  @override
  bool getAutoPlayNext() => false;
  @override
  bool getShuffleDefault() => false;
  @override
  String getRepeatDefault() => 'off';
  @override
  bool getCrossfadeEnabled() => false;
  @override
  bool getGaplessPlaybackEnabled() => true;
  @override
  String? getLastScanTime() => null;
  @override
  bool getMediaNotificationEnabled() => true;
  @override
  bool getBackgroundPlaybackEnabled() => true;
  @override
  bool getLockScreenControlsEnabled() => true;
  @override
  String getAudioQuality() => 'high';
  @override
  int? getSleepTimerMinutes() => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeListeningHistoryRepo implements ListeningHistoryRepository {
  @override
  Future<void> clearHistory(String? uid) async {}
  @override
  Future<List<ListeningEvent>> getRecentHistory({
    required String? uid,
    int limit = 30,
  }) async =>
      const [];
  @override
  Future<void> recordListeningEvent({
    required String? uid,
    required MusicItem track,
    required int listenedSec,
    required int durationSec,
  }) async {}
}

class _FakeRecentlyPlayedRepo implements RecentlyPlayedRepository {
  @override
  Future<void> recordPlay(Track track) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeArtworkResolver extends ArtworkResolver {
  @override
  Future<ResolvedArtwork> resolve(
    ArtworkQuery query, {
    bool forceRefresh = false,
  }) async =>
      ResolvedArtwork.neutralFallback();
}

class _MockFavoritesNotifier extends StateNotifier<List<Track>>
    implements FavoritesNotifier {
  _MockFavoritesNotifier() : super(const []);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakePlaylistController extends StateNotifier<PlaylistsState>
    implements PlaylistController {
  _FakePlaylistController() : super(const PlaylistsState(playlists: []));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Track _localTrack(String id, String title) => Track(
      id: id,
      title: title,
      artist: 'Local Artist',
      imageUrl: '',
      filePath: '/storage/music/$id.mp3',
      duration: '3:00',
    );

Track _onlineTrack(String vidId, String title) => Track(
      id: 'youtube_$vidId',
      title: title,
      artist: 'Online Artist',
      albumName: 'Online Album',
      imageUrl: '',
      filePath: 'youtube_$vidId',
      sourceProvider: 'youtube',
      sourceId: vidId,
      duration: '3:00',
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.ryanheise.android_audio_manager');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async => null);

  setUp(() {
    YouTubeAudioService().resetTestingHooks();
    YouTubeAudioService().clearCache();
  });

  tearDown(() {
    YouTubeAudioService().resetTestingHooks();
    YouTubeAudioService().clearCache();
  });

  ProviderContainer buildContainer({
    required MieeAudioHandler handler,
    _InMemoryQueueStateRepo? queueRepo,
  }) {
    final resolver =
        PlaybackSourceResolver.withRepository(_StubYouTubeRepository());
    return ProviderContainer(overrides: [
      audioHandlerProvider.overrideWithValue(handler),
      preferencesRepositoryProvider.overrideWithValue(_FakePreferencesRepo()),
      queueStateRepositoryProvider
          .overrideWithValue(queueRepo ?? _InMemoryQueueStateRepo()),
      listeningHistoryRepositoryProvider
          .overrideWithValue(_FakeListeningHistoryRepo()),
      recentlyPlayedRepositoryProvider
          .overrideWithValue(_FakeRecentlyPlayedRepo()),
      artworkResolverProvider.overrideWithValue(_FakeArtworkResolver()),
      songsProvider.overrideWithValue(const []),
      sourceSelectionProvider.overrideWithValue('smart'),
      youtubeRepositoryProvider.overrideWithValue(_StubYouTubeRepository()),
      favoritesProvider.overrideWith((ref) => _MockFavoritesNotifier()),
      allPlaylistsProvider.overrideWith((ref) => []),
      playlistControllerProvider
          .overrideWith((ref) => _FakePlaylistController()),
      activeRoomProvider.overrideWith((ref) => null),
      playerControllerProvider.overrideWith((ref) => PlayerController(
            handler,
            ref.watch(queueManagerProvider),
            ref,
            sourceResolver: resolver,
          )),
    ]);
  }

  group('Repeat Mode State Machine & Playback Engine Synchronization', () {
    test(
        'Cycle order is strictly Off -> One -> All -> Off and engine keeps Repeat All progression enabled',
        () async {
      final player = _RepeatFakeAudioPlayer();
      final handler = MieeAudioHandler(
        player: player,
        sourceResolver:
            PlaybackSourceResolver.withRepository(_StubYouTubeRepository()),
      );
      final container = buildContainer(handler: handler);
      addTearDown(container.dispose);

      final ctrl = container.read(playerControllerProvider.notifier);
      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.off);

      // 1. Off -> One
      await ctrl.toggleRepeatMode();
      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.one);
      expect(handler.loopMode, LoopMode.one);
      expect(player.loopMode, LoopMode.one);
      expect(
        handler.playbackState.value.repeatMode,
        AudioServiceRepeatMode.one,
      );

      // 2. One -> All
      await ctrl.toggleRepeatMode();
      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.all);
      expect(handler.loopMode, LoopMode.all);
      // Native player receives LoopMode.off so multi-track progression fires STATE_ENDED!
      expect(player.loopMode, LoopMode.off);
      expect(
        handler.playbackState.value.repeatMode,
        AudioServiceRepeatMode.all,
      );

      // 3. All -> Off
      await ctrl.toggleRepeatMode();
      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.off);
      expect(handler.loopMode, LoopMode.off);
      expect(player.loopMode, LoopMode.off);
      expect(
        handler.playbackState.value.repeatMode,
        AudioServiceRepeatMode.none,
      );
    });

    test(
        'Notification customAction(cycleRepeat) cycles Off -> One -> All -> Off and syncs UI state',
        () async {
      final player = _RepeatFakeAudioPlayer();
      final handler = MieeAudioHandler(
        player: player,
        sourceResolver:
            PlaybackSourceResolver.withRepository(_StubYouTubeRepository()),
      );
      final container = buildContainer(handler: handler);
      addTearDown(container.dispose);

      container.read(playerControllerProvider);

      await handler.customAction('cycleRepeat');
      await pumpEventQueue(times: 4);
      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.one);

      await handler.customAction('cycleRepeat');
      await pumpEventQueue(times: 4);
      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.all);

      await handler.customAction('cycleRepeat');
      await pumpEventQueue(times: 4);
      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.off);
    });

    test(
        'Off -> One repeats current track continuously; One -> All advances queue and wraps last -> first; All -> Off stops at queue end',
        () async {
      final player = _RepeatFakeAudioPlayer();
      final handler = MieeAudioHandler(
        player: player,
        sourceResolver:
            PlaybackSourceResolver.withRepository(_StubYouTubeRepository()),
      );
      final container = buildContainer(handler: handler);
      addTearDown(container.dispose);

      final ctrl = container.read(playerControllerProvider.notifier);
      final tracks = [
        _localTrack('l1', 'Track 1'),
        _localTrack('l2', 'Track 2')
      ];
      ctrl.setQueue(tracks, startIndex: 0);
      await pumpEventQueue(times: 8);

      // 1. Tap 1 (Off -> One): repeating current track
      await ctrl.toggleRepeatMode();
      player.simulatePosition(const Duration(minutes: 2, seconds: 50));
      player.simulateTrackEnd();
      await pumpEventQueue(times: 6);
      expect(handler.currentIndex, 0);
      expect(container.read(playerControllerProvider).currentTrack?.id, 'l1');

      // 2. Tap 2 (One -> All): advances 0 -> 1 normally, then wraps 1 -> 0
      await ctrl.toggleRepeatMode();
      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.all);
      player.simulateTrackEnd();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(handler.currentIndex, 1);
      expect(container.read(playerControllerProvider).currentTrack?.id, 'l2');

      player.simulateTrackEnd();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(handler.currentIndex, 0);
      expect(container.read(playerControllerProvider).currentTrack?.id, 'l1');

      // 3. Tap 3 (All -> Off): advances 0 -> 1, then stops after final track 1
      await ctrl.toggleRepeatMode();
      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.off);
      player.simulateTrackEnd();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(handler.currentIndex, 1);

      player.simulateTrackEnd();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(player.playing, isFalse);
      expect(handler.currentIndex, 1);
    });

    test('Repeat One and Repeat All both work on a single-track queue',
        () async {
      final player = _RepeatFakeAudioPlayer();
      final handler = MieeAudioHandler(
        player: player,
        sourceResolver:
            PlaybackSourceResolver.withRepository(_StubYouTubeRepository()),
      );
      final container = buildContainer(handler: handler);
      addTearDown(container.dispose);

      final ctrl = container.read(playerControllerProvider.notifier);
      final single = [_localTrack('solo', 'Solo Track')];
      ctrl.setQueue(single, startIndex: 0);
      await pumpEventQueue(times: 8);

      // Repeat One loops solo cleanly
      await ctrl.toggleRepeatMode();
      player.simulatePosition(const Duration(minutes: 2, seconds: 45));
      player.simulateTrackEnd();
      await pumpEventQueue(times: 6);
      expect(handler.currentIndex, 0);
      expect(player.position, Duration.zero);
      expect(player.playing, isTrue);

      // Repeat All loops solo back to index 0 from 0:00
      await ctrl.toggleRepeatMode();
      player.simulatePosition(const Duration(minutes: 2, seconds: 55));
      player.simulateTrackEnd();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(handler.currentIndex, 0);
      expect(player.position, Duration.zero);
      expect(player.playing, isTrue);
    });

    test(
        'Repeat One and Repeat All work when shuffle is enabled and preserve manual next/previous',
        () async {
      final player = _RepeatFakeAudioPlayer();
      final handler = MieeAudioHandler(
        player: player,
        sourceResolver:
            PlaybackSourceResolver.withRepository(_StubYouTubeRepository()),
      );
      final container = buildContainer(handler: handler);
      addTearDown(container.dispose);

      final ctrl = container.read(playerControllerProvider.notifier);
      final queue = [
        _localTrack('t1', 'First'),
        _localTrack('t2', 'Second'),
        _localTrack('t3', 'Third'),
      ];
      ctrl.setQueue(queue, startIndex: 0);
      await pumpEventQueue(times: 8);

      await ctrl.toggleShuffle();
      expect(container.read(playerControllerProvider).isShuffleEnabled, isTrue);
      final shuffledIds = handler.currentQueue.map((e) => e.id).toList();
      expect(shuffledIds.length, 3);
      expect(shuffledIds.first, 't1');

      // Manual Next & Previous still move tracks while Repeat One is active
      await ctrl.toggleRepeatMode(); // Off -> One
      await ctrl.next();
      await pumpEventQueue(times: 8);
      expect(handler.currentIndex, 1);
      expect(container.read(playerControllerProvider).currentTrack?.id,
          shuffledIds[1]);

      // Track completion under Repeat One + Shuffle keeps index 1
      player.simulatePosition(const Duration(minutes: 2, seconds: 50));
      player.simulateTrackEnd();
      await pumpEventQueue(times: 6);
      expect(handler.currentIndex, 1);

      // Manual Previous returns to index 0 when position <= 3s
      player.simulatePosition(const Duration(seconds: 1));
      await ctrl.previous();
      await pumpEventQueue(times: 8);
      expect(handler.currentIndex, 0);

      // Repeat All + Shuffle advances through shuffled order and wraps back to index 0
      await ctrl.toggleRepeatMode(); // One -> All
      player.simulateTrackEnd();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(handler.currentIndex, 1);
      player.simulateTrackEnd();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(handler.currentIndex, 2);
      player.simulateTrackEnd();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(handler.currentIndex, 0);
      expect(container.read(playerControllerProvider).currentTrack?.id,
          shuffledIds[0]);
    });

    test(
        'Online YouTube tracks wrap cleanly in Repeat All & loop in Repeat One',
        () async {
      const vidA = 'vidA0000001';
      const vidB = 'vidB0000002';
      YouTubeAudioService().cacheUrlForTesting(
        vidA,
        'https://cdn.example.com/a.m4a',
      );
      YouTubeAudioService().cacheUrlForTesting(
        vidB,
        'https://cdn.example.com/b.m4a',
      );

      final player = _RepeatFakeAudioPlayer();
      final handler = MieeAudioHandler(
        player: player,
        sourceResolver:
            PlaybackSourceResolver.withRepository(_StubYouTubeRepository()),
      );
      final container = buildContainer(handler: handler);
      addTearDown(container.dispose);

      final ctrl = container.read(playerControllerProvider.notifier);
      ctrl.setQueue(
        [_onlineTrack(vidA, 'Online A'), _onlineTrack(vidB, 'Online B')],
        startIndex: 0,
      );
      await pumpEventQueue(times: 10);

      // Repeat One keeps vidA
      await ctrl.toggleRepeatMode();
      player.simulatePosition(const Duration(minutes: 2, seconds: 30));
      player.simulateTrackEnd();
      await pumpEventQueue(times: 6);
      expect(handler.loadedAudioTrackId, 'youtube_$vidA');

      // Repeat All advances vidA -> vidB -> vidA
      await ctrl.toggleRepeatMode();
      player.simulateTrackEnd();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(handler.loadedAudioTrackId, 'youtube_$vidB');

      player.simulateTrackEnd();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(handler.loadedAudioTrackId, 'youtube_$vidA');
    });

    test(
        'Rapid repeated taps serialize safely and settle in exact synchronized state',
        () async {
      final player = _RepeatFakeAudioPlayer();
      final gate1 = Completer<void>();
      final gate2 = Completer<void>();
      final gate3 = Completer<void>();
      player.loopModeGates.addAll([gate1, gate2, gate3]);

      final handler = MieeAudioHandler(
        player: player,
        sourceResolver:
            PlaybackSourceResolver.withRepository(_StubYouTubeRepository()),
      );
      final container = buildContainer(handler: handler);
      addTearDown(container.dispose);

      final ctrl = container.read(playerControllerProvider.notifier);

      // Fire 4 rapid taps without waiting for async engine calls:
      // Off -> One -> All -> Off -> One
      final f1 = ctrl.toggleRepeatMode();
      final f2 = ctrl.toggleRepeatMode();
      final f3 = ctrl.toggleRepeatMode();
      final f4 = ctrl.toggleRepeatMode();

      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.one);

      gate1.complete();
      gate2.complete();
      gate3.complete();
      await Future.wait([f1, f2, f3, f4]);
      await pumpEventQueue(times: 4);

      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.one);
      expect(handler.loopMode, LoopMode.one);
      expect(player.loopMode, LoopMode.one);
      expect(
        handler.playbackState.value.repeatMode,
        AudioServiceRepeatMode.one,
      );
    });

    test(
        'Restoring Repeat All from queue snapshot synchronizes PlayerController and MieeAudioHandler',
        () async {
      final repo = _InMemoryQueueStateRepo(
        QueueSnapshot(
          queue: [
            TrackHiveModel(
              id: 's1',
              title: 'Saved Song',
              artist: 'Saved Artist',
              imageUrl: '',
              duration: '3:00',
              filePath: '/music/s1.mp3',
            ),
          ],
          currentIndex: 0,
          positionMs: 12000,
          isShuffleEnabled: false,
          repeatMode: 'all',
        ),
      );
      final player = _RepeatFakeAudioPlayer();
      final handler = MieeAudioHandler(
        player: player,
        sourceResolver:
            PlaybackSourceResolver.withRepository(_StubYouTubeRepository()),
      );
      final container = buildContainer(handler: handler, queueRepo: repo);
      addTearDown(container.dispose);

      container.read(playerControllerProvider);
      await pumpEventQueue(times: 6);

      expect(
          container.read(playerControllerProvider).repeatMode, RepeatMode.all);
      expect(handler.loopMode, LoopMode.all);
      expect(
        handler.playbackState.value.repeatMode,
        AudioServiceRepeatMode.all,
      );
    });

    testWidgets(
        'Mobile Now Playing repeat button cycles visually: Off (grey repeat) -> One (cobalt #214ED6 repeat_1) -> All (cobalt #214ED6 repeat) -> Off',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final player = _RepeatFakeAudioPlayer();
      final handler = MieeAudioHandler(
        player: player,
        sourceResolver:
            PlaybackSourceResolver.withRepository(_StubYouTubeRepository()),
      );
      final resolver =
          PlaybackSourceResolver.withRepository(_StubYouTubeRepository());
      final queueRepo = _InMemoryQueueStateRepo();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            audioHandlerProvider.overrideWithValue(handler),
            preferencesRepositoryProvider
                .overrideWithValue(_FakePreferencesRepo()),
            queueStateRepositoryProvider.overrideWithValue(queueRepo),
            listeningHistoryRepositoryProvider
                .overrideWithValue(_FakeListeningHistoryRepo()),
            recentlyPlayedRepositoryProvider
                .overrideWithValue(_FakeRecentlyPlayedRepo()),
            artworkResolverProvider.overrideWithValue(_FakeArtworkResolver()),
            songsProvider.overrideWithValue(const []),
            sourceSelectionProvider.overrideWithValue('smart'),
            youtubeRepositoryProvider
                .overrideWithValue(_StubYouTubeRepository()),
            favoritesProvider.overrideWith((ref) => _MockFavoritesNotifier()),
            allPlaylistsProvider.overrideWith((ref) => []),
            playlistControllerProvider
                .overrideWith((ref) => _FakePlaylistController()),
            activeRoomProvider.overrideWith((ref) => null),
            playerControllerProvider.overrideWith((ref) {
              final ctrl = PlayerController(
                handler,
                ref.watch(queueManagerProvider),
                ref,
                sourceResolver: resolver,
              );
              ctrl.setQueue([_localTrack('w1', 'Wave Track')], startIndex: 0);
              return ctrl;
            }),
          ],
          child: const MaterialApp(home: PlayerPage()),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      IconButton repeatButtonForTooltip(String tooltip) =>
          tester.widget<IconButton>(
            find.ancestor(
              of: find.byTooltip(tooltip),
              matching: find.byType(IconButton),
            ),
          );

      // State 0: Repeat Off -> Icons.repeat_rounded, AppColors.industrialSteel
      var btn = repeatButtonForTooltip('Repeat Off');
      expect((btn.icon as Icon).icon, Icons.repeat_rounded);
      expect(btn.color, AppColors.industrialSteel);
      expect(find.byIcon(Icons.repeat_one_rounded), findsNothing);

      // Click 1 -> Repeat One -> Icons.repeat_one_rounded, exact #214ED6
      await tester.tap(find.byTooltip('Repeat Off'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      btn = repeatButtonForTooltip('Repeat One');
      expect((btn.icon as Icon).icon, Icons.repeat_one_rounded);
      expect(btn.color, const Color(0xFF214ED6));
      expect(handler.loopMode, LoopMode.one);

      // Click 2 -> Repeat All -> Icons.repeat_rounded, exact #214ED6
      await tester.tap(find.byTooltip('Repeat One'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      btn = repeatButtonForTooltip('Repeat All');
      expect((btn.icon as Icon).icon, Icons.repeat_rounded);
      expect(btn.color, const Color(0xFF214ED6));
      expect(find.byIcon(Icons.repeat_one_rounded), findsNothing);
      expect(handler.loopMode, LoopMode.all);

      // Click 3 -> Repeat Off -> Icons.repeat_rounded, AppColors.industrialSteel
      await tester.tap(find.byTooltip('Repeat All'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      btn = repeatButtonForTooltip('Repeat Off');
      expect((btn.icon as Icon).icon, Icons.repeat_rounded);
      expect(btn.color, AppColors.industrialSteel);
      expect(handler.loopMode, LoopMode.off);

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.runAsync(() => handler.disposeHandler());
    });
  });
}
