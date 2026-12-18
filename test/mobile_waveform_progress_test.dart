import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';

import 'package:Miee/core/audio/audio_handler.dart';
import 'package:Miee/core/audio/player_controller.dart';
import 'package:Miee/core/audio/preloading/next_track_preloader.dart';
import 'package:Miee/core/audio/preloading/preload_cache_manager.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/audio/youtube_audio_service.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/core/storage/adapters/queue_snapshot.dart';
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
import 'package:Miee/shared/widgets/waveform_widget.dart';

class _StubYouTubeRepo extends YouTubeRepository {
  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false, dynamic cancelToken,
    NetworkPriority priority = NetworkPriority.userSearch,
  }) async =>
      const [];
}

class _WaveFakeAudioPlayer extends AudioPlayer {
  bool _playing = false;
  ProcessingState _procState = ProcessingState.idle;
  LoopMode _loopMode = LoopMode.off;
  Duration _pos = Duration.zero;
  final Duration _duration = const Duration(minutes: 3);
  double _volume = 1.0;

  final _stateCtrl = StreamController<PlayerState>.broadcast();
  final _posCtrl = StreamController<Duration>.broadcast();
  final _durCtrl = StreamController<Duration?>.broadcast();
  final _bufCtrl = StreamController<Duration>.broadcast();
  final _eventCtrl = StreamController<PlaybackEvent>.broadcast();
  final _errCtrl = StreamController<PlayerException>.broadcast();

  _WaveFakeAudioPlayer() : super(handleInterruptions: false);

  @override
  bool get playing => _playing;
  @override
  ProcessingState get processingState => _procState;
  @override
  LoopMode get loopMode => _loopMode;
  @override
  bool get shuffleModeEnabled => false;
  @override
  Duration get position => _pos;
  @override
  Duration get bufferedPosition => _pos;
  @override
  Duration? get duration => _duration;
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

  void emitPosition(Duration pos) {
    _pos = pos;
    _posCtrl.add(pos);
  }

  void emitBuffering(bool buffering) {
    _procState =
        buffering ? ProcessingState.buffering : ProcessingState.ready;
    _stateCtrl.add(PlayerState(_playing, _procState));
  }

  void emitCompleted() {
    _playing = false;
    _procState = ProcessingState.completed;
    _stateCtrl.add(PlayerState(false, ProcessingState.completed));
  }

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    bool preload = true,
    Duration? initialPosition,
    int? initialIndex,
  }) async {
    _pos = initialPosition ?? Duration.zero;
    _posCtrl.add(_pos);
    _durCtrl.add(_duration);
    _procState = ProcessingState.ready;
    _stateCtrl.add(PlayerState(_playing, _procState));
    return _duration;
  }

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
  Future<void> setLoopMode(LoopMode mode) async => _loopMode = mode;

  @override
  Future<void> setShuffleModeEnabled(bool enabled) async {}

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

class _NoopQueueStateRepo implements QueueStateRepository {
  @override
  List<MusicItem>? loadQueueTracks() => null;
  @override
  QueueSnapshot? loadSnapshot() => null;
  @override
  Future<void> saveSnapshot({
    required List<MusicItem> queue,
    required int currentIndex,
    required int positionMs,
    required bool isShuffleEnabled,
    required String repeatMode,
  }) async {}
  @override
  Future<void> clear() async {}
}

class _NoopPreferencesRepo implements PreferencesRepository {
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

class _NoopHistoryRepo implements ListeningHistoryRepository {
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

class _NoopRecentlyPlayedRepo implements RecentlyPlayedRepository {
  @override
  Future<void> recordPlay(Track track) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _NoopArtworkResolver extends ArtworkResolver {
  @override
  Future<ResolvedArtwork> resolve(
    ArtworkQuery query, {
    bool forceRefresh = false,
  }) async =>
      ResolvedArtwork.neutralFallback();
}

class _NoopFavoritesNotifier extends StateNotifier<List<Track>>
    implements FavoritesNotifier {
  _NoopFavoritesNotifier() : super(const []);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _NoopPlaylistController extends StateNotifier<PlaylistsState>
    implements PlaylistController {
  _NoopPlaylistController() : super(const PlaylistsState(playlists: []));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.ryanheise.android_audio_manager');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(channel, (call) async => null);
  const sessionChannel = MethodChannel('com.ryanheise.audio_session');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(sessionChannel, (call) async => null);

  setUp(() {
    YouTubeAudioService().resetTestingHooks();
    YouTubeAudioService().clearCache();
  });

  tearDown(() {
    YouTubeAudioService().resetTestingHooks();
    YouTubeAudioService().clearCache();
  });

  group('Mobile Waveform Bounded Interpolation & Lifecycle', () {
    testWidgets(
        'Interpolates smoothly between 200ms ticks and caps drift at +240ms during stall',
        (tester) async {
      // 10s short track: 10000ms duration makes +100ms = +0.01, +240ms = +0.024
      Duration position = const Duration(seconds: 2);
      const duration = Duration(seconds: 10);
      late StateSetter hostSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            hostSetState = setState;
            return MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 270,
                  height: 32,
                  child: WaveformWidget(
                    trackKey: 'short-10s',
                    isPlaying: true,
                    position: position,
                    duration: duration,
                    activeProgress: position.inMilliseconds / duration.inMilliseconds,
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.pump();

      final dynamic state = tester.state(find.byType(WaveformWidget));
      final anim = state.animationController as AnimationController;
      final progress = state.progressNotifier as ValueNotifier<double>;

      expect(anim.duration, const Duration(milliseconds: 2400));
      expect(anim.isAnimating, isTrue);
      expect(progress.value, closeTo(0.200, 0.002));

      // Advance 100ms between engine ticks: smoothly interpolates to ~0.210
      await tester.pump(const Duration(milliseconds: 100));
      expect(progress.value, closeTo(0.210, 0.002));

      // Stall: no new position update for another 900ms (total 1000ms stalled).
      // Bounded interpolation MUST cap at +240ms (0.224), never drifting to 0.300!
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 500));
      expect(progress.value, closeTo(0.224, 0.002));

      // Authoritative engine position arrives at 3.0s -> jumps/anchors cleanly to 0.300
      hostSetState(() {
        position = const Duration(milliseconds: 3000);
      });
      await tester.pump();
      expect(progress.value, closeTo(0.300, 0.002));
    });

    testWidgets(
        'Stops completely on pause/buffering/zero-duration and resumes accurately from current position',
        (tester) async {
      bool isPlaying = true;
      bool isBuffering = false;
      Duration position = const Duration(seconds: 20);
      Duration duration = const Duration(seconds: 100);
      String trackKey = 'track-a';
      late StateSetter hostSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            hostSetState = setState;
            return MaterialApp(
              home: Scaffold(
                body: SizedBox(
                  width: 270,
                  height: 32,
                  child: WaveformWidget(
                    trackKey: trackKey,
                    isPlaying: isPlaying,
                    isBuffering: isBuffering,
                    position: position,
                    duration: duration,
                    activeProgress: duration.inMilliseconds > 0
                        ? position.inMilliseconds / duration.inMilliseconds
                        : 0.0,
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.pump();

      final dynamic state = tester.state(find.byType(WaveformWidget));
      final anim = state.animationController as AnimationController;
      final progress = state.progressNotifier as ValueNotifier<double>;

      await tester.pump(const Duration(milliseconds: 120));
      expect(progress.value, closeTo(0.2012, 0.0005));

      // Pause: ticker stops and progress snaps/freezes at reported position (0.200)
      hostSetState(() {
        isPlaying = false;
      });
      await tester.pump();
      expect(anim.isAnimating, isFalse);
      expect(progress.value, closeTo(0.200, 0.0005));

      // Wait while paused -> ZERO drift!
      await tester.pump(const Duration(seconds: 2));
      expect(progress.value, closeTo(0.200, 0.0005));

      // Resume -> continues smoothly from 20.0s (no stale paused time added!)
      hostSetState(() {
        isPlaying = true;
      });
      await tester.pump();
      expect(anim.isAnimating, isTrue);
      await tester.pump(const Duration(milliseconds: 100));
      expect(progress.value, closeTo(0.201, 0.0005));

      // Buffering -> freezes animation and progress
      hostSetState(() {
        isBuffering = true;
      });
      await tester.pump();
      expect(anim.isAnimating, isFalse);
      await tester.pump(const Duration(milliseconds: 200));
      expect(progress.value, closeTo(0.200, 0.0005));

      // Zero/unknown duration -> must not animate even if isPlaying is true
      hostSetState(() {
        isBuffering = false;
        trackKey = 'track-b';
        position = Duration.zero;
        duration = Duration.zero;
      });
      await tester.pump();
      expect(anim.isAnimating, isFalse);
      expect(progress.value, equals(0.0));
    });

    testWidgets(
        'Tap and drag seeking forward and backward hold requested position without snap-back until confirmed',
        (tester) async {
      Duration position = const Duration(seconds: 20);
      const duration = Duration(seconds: 100);
      final scrubbed = <double>[];
      late StateSetter hostSetState;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) {
            hostSetState = setState;
            return MaterialApp(
              home: Scaffold(
                body: Center(
                  child: SizedBox(
                    width: 200,
                    height: 32,
                    child: WaveformWidget(
                      trackKey: 'seek-track',
                      isPlaying: true,
                      position: position,
                      duration: duration,
                      activeProgress: 0.20,
                      onScrub: scrubbed.add,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      );
      await tester.pump();

      final dynamic state = tester.state(find.byType(WaveformWidget));
      final progress = state.progressNotifier as ValueNotifier<double>;

      // Forward tap to x=150 (0.75) while engine still reports 20s
      final topLeft = tester.getTopLeft(find.byType(WaveformWidget));
      await tester.tapAt(topLeft + const Offset(150, 16));
      await tester.pump();
      expect(scrubbed.last, closeTo(0.75, 0.01));
      expect(progress.value, closeTo(0.75, 0.01));

      // Next animation frames (100ms) arrive BEFORE seek position returns from audio engine:
      // MUST NOT snap back to 0.20!
      await tester.pump(const Duration(milliseconds: 100));
      expect(progress.value, closeTo(0.75, 0.01));

      // A stale pre-seek tick (21s) arrives -> still holds 0.75 cleanly!
      hostSetState(() {
        position = const Duration(seconds: 21);
      });
      await tester.pump();
      expect(progress.value, closeTo(0.75, 0.01));

      // Seek confirmation arrives (75s) -> reconciles & interpolates forward normally
      hostSetState(() {
        position = const Duration(seconds: 75);
      });
      await tester.pump();
      expect(progress.value, closeTo(0.75, 0.01));
      await tester.pump(const Duration(milliseconds: 100));
      expect(progress.value, closeTo(0.751, 0.002));

      // Backward drag to x=20 (0.10): hold 0.10 until engine confirms 10s
      final gesture = await tester.startGesture(topLeft + const Offset(100, 16));
      await gesture.moveTo(topLeft + const Offset(20, 16));
      await tester.pump();
      await gesture.up();
      await tester.pump();
      expect(progress.value, closeTo(0.10, 0.02));
      await tester.pump(const Duration(milliseconds: 100));
      expect(progress.value, closeTo(0.10, 0.02));

      // Confirmation at 10s clears hold cleanly
      hostSetState(() {
        position = const Duration(seconds: 10);
      });
      await tester.pump();
      expect(progress.value, closeTo(0.10, 0.01));

      // Flush failsafe timer cleanly
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets(
        'Mobile PlayerPage integrates local/online playback, background return, and seek without rebuilding screen',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      const vidOnline = 'wavevid0001';
      YouTubeAudioService().cacheUrlForTesting(
        vidOnline,
        'https://cdn.example.com/wave.m4a',
      );

      final tempDir = Directory.systemTemp.createTempSync('miee_wave_test_');
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final player = _WaveFakeAudioPlayer();
      final resolver = PlaybackSourceResolver.withRepository(_StubYouTubeRepo());
      final preloader = NextTrackPreloader(
        cacheManager: PreloadCacheManager(
          cacheDirectoryProvider: () async => tempDir,
        ),
        connectivityProvider: () async => [ConnectivityResult.wifi],
        freeDiskBytesProvider: () async => 500 * 1024 * 1024,
      );
      final handler = MieeAudioHandler(
        player: player,
        sourceResolver: resolver,
        preloader: preloader,
      );

      final container = ProviderContainer(
        overrides: [
          audioHandlerProvider.overrideWithValue(handler),
          preferencesRepositoryProvider
              .overrideWithValue(_NoopPreferencesRepo()),
          queueStateRepositoryProvider.overrideWithValue(_NoopQueueStateRepo()),
          listeningHistoryRepositoryProvider
              .overrideWithValue(_NoopHistoryRepo()),
          recentlyPlayedRepositoryProvider
              .overrideWithValue(_NoopRecentlyPlayedRepo()),
          artworkResolverProvider.overrideWithValue(_NoopArtworkResolver()),
          songsProvider.overrideWithValue(const []),
          sourceSelectionProvider.overrideWithValue('smart'),
          youtubeRepositoryProvider.overrideWithValue(_StubYouTubeRepo()),
          favoritesProvider.overrideWith((ref) => _NoopFavoritesNotifier()),
          allPlaylistsProvider.overrideWith((ref) => []),
          playlistControllerProvider
              .overrideWith((ref) => _NoopPlaylistController()),
          activeRoomProvider.overrideWith((ref) => null),
          playerControllerProvider.overrideWith((ref) => PlayerController(
                handler,
                ref.watch(queueManagerProvider),
                ref,
                sourceResolver: resolver,
              )),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: PlayerPage()),
        ),
      );
      await tester.pump();

      final ctrl = container.read(playerControllerProvider.notifier);
      ctrl.setQueue([
        const Track(
          id: 'local_1',
          title: 'Local Track',
          artist: 'Local Artist',
          imageUrl: '',
          filePath: '/music/local_1.mp3',
          duration: '3:00',
        ),
        const Track(
          id: 'youtube_$vidOnline',
          title: 'Online Track',
          artist: 'Online Artist',
          imageUrl: '',
          filePath: 'youtube_$vidOnline',
          sourceProvider: 'youtube',
          sourceId: vidOnline,
          duration: '3:00',
        ),
      ], startIndex: 0);
      for (var i = 0; i < 30 && !player.playing; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump();

      final dynamic waveState = tester.state(find.byType(WaveformWidget));
      final anim = waveState.animationController as AnimationController;
      final progress = waveState.progressNotifier as ValueNotifier<double>;
      expect(anim.isAnimating, isTrue);

      // Local playback advance (simulating background progress then returning to Now Playing)
      player.emitPosition(const Duration(seconds: 90));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(progress.value, closeTo(0.50, 0.01));
      expect(find.text('1:30'), findsOneWidget);

      // Pause & resume via handler
      await handler.pause();
      await tester.pump();
      expect(anim.isAnimating, isFalse);

      await handler.play();
      await tester.pump();
      expect(anim.isAnimating, isTrue);

      // Track completion automatically advances queue 0 -> 1 (Online Track),
      // resetting waveform state cleanly for the new track.
      player.emitCompleted();
      for (var i = 0;
          i < 30 && handler.loadedAudioTrackId != 'youtube_$vidOnline';
          i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('Online Track'), findsOneWidget);
      final dynamic onlineWaveState = tester.state(find.byType(WaveformWidget));
      expect(onlineWaveState.progressNotifier.value, closeTo(0.0, 0.02));

      // Forward seek on Online Track
      player.emitPosition(const Duration(seconds: 45));
      await tester.pump();
      expect(onlineWaveState.progressNotifier.value, closeTo(0.25, 0.01));

      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.runAsync(() => handler.disposeHandler());
    });
  });
}
