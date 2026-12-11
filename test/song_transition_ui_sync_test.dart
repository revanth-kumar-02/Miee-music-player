import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:just_audio/just_audio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'package:Miee/core/audio/audio_handler.dart';
import 'package:Miee/core/audio/playback_state.dart';
import 'package:Miee/core/audio/providers.dart';
import 'package:Miee/core/audio/youtube_audio_service.dart';
import 'package:Miee/core/storage/adapters/history_entry.dart';
import 'package:Miee/core/storage/adapters/queue_snapshot.dart';
import 'package:Miee/core/storage/adapters/track_hive_model.dart';
import 'package:Miee/core/storage/hive_boxes.dart';
import 'package:Miee/shared/models/track.dart';

StreamManifest _fakeManifest(String videoId, String streamUrl) {
  final info = AudioOnlyStreamInfo.fromJson({
    'videoId': {'value': videoId},
    'tag': 140,
    'url': streamUrl,
    'container': {'name': 'mp4'},
    'size': {'totalBytes': 3000000},
    'bitrate': {'bitsPerSecond': 128000},
    'audioCodec': 'mp4a.40.2',
    'qualityLabel': 'medium',
    'fragments': const <dynamic>[],
    'codec': 'audio/mp4',
    'audioTrack': null,
  });
  return StreamManifest([info]);
}

/// Simulates ExoPlayer keeping playWhenReady=true across track completion:
/// emits PlayerState(true, loading) and PlayerState(true, ready) *inside*
/// setAudioSource() while handler.isLoadingTrack is still true, and emits
/// nothing on subsequent play() because playing is already true.
class _AutoPlayTransitionPlayer extends AudioPlayer {
  _AutoPlayTransitionPlayer() : super(handleInterruptions: false);

  bool _playing = false;
  ProcessingState _proc = ProcessingState.idle;
  Duration _pos = Duration.zero;
  final Duration _dur = const Duration(minutes: 3, seconds: 11);

  final _stateController = StreamController<PlayerState>.broadcast();
  final _posController = StreamController<Duration>.broadcast();
  final _durController = StreamController<Duration?>.broadcast();
  final _bufController = StreamController<Duration>.broadcast();
  final _eventController = StreamController<PlaybackEvent>.broadcast();

  @override
  bool get playing => _playing;
  @override
  ProcessingState get processingState => _proc;
  @override
  Duration get position => _pos;
  @override
  Duration get bufferedPosition => _dur;
  @override
  Duration? get duration => _dur;
  @override
  Stream<PlayerState> get playerStateStream => _stateController.stream;
  @override
  Stream<Duration> get positionStream => _posController.stream;
  @override
  Stream<Duration> get bufferedPositionStream => _bufController.stream;
  @override
  Stream<Duration?> get durationStream => _durController.stream;
  @override
  Stream<PlaybackEvent> get playbackEventStream => _eventController.stream;
  @override
  Stream<double> get volumeStream => const Stream.empty();
  @override
  Stream<double> get speedStream => const Stream.empty();
  @override
  Stream<int?> get currentIndexStream => const Stream.empty();
  @override
  Stream<SequenceState> get sequenceStateStream => const Stream.empty();

  @override
  Future<Duration?> setAudioSource(
    AudioSource source, {
    int? initialIndex,
    Duration? initialPosition,
    bool preload = true,
  }) async {
    _proc = ProcessingState.loading;
    _stateController.add(PlayerState(_playing, _proc));
    await Future<void>.delayed(const Duration(milliseconds: 10));

    // ExoPlayer with playWhenReady=true emits (true, ready) before setAudioSource returns
    _proc = ProcessingState.ready;
    _stateController.add(PlayerState(_playing, _proc));
    _durController.add(_dur);
    return _dur;
  }

  @override
  Future<void> play() async {
    // Emits only on false -> true transition; auto-advance leaves _playing=true
    // so play() on the next track emits nothing.
    final wasPlaying = _playing;
    _playing = true;
    if (!wasPlaying) {
      _stateController.add(PlayerState(_playing, _proc));
    }
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _stateController.add(PlayerState(_playing, _proc));
  }

  @override
  Future<void> stop() async {
    _playing = false;
    _proc = ProcessingState.idle;
    _stateController.add(PlayerState(_playing, _proc));
  }

  @override
  Future<void> seek(Duration? position, {int? index}) async {
    _pos = position ?? Duration.zero;
    _posController.add(_pos);
  }

  @override
  Future<void> setVolume(double volume) async {}

  void emitPosition(Duration pos) {
    _pos = pos;
    _posController.add(pos);
  }

  void emitCompleted() {
    _proc = ProcessingState.completed;
    _stateController.add(PlayerState(_playing, _proc));
  }

  @override
  Future<void> dispose() async {
    await _stateController.close();
    await _posController.close();
    await _durController.close();
    await _bufController.close();
    await _eventController.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _AutoPlayTransitionPlayer player;
  late MieeAudioHandler handler;
  late ProviderContainer container;
  late YouTubeAudioService ytService;
  late Directory tempHiveDir;

  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async {
        if (call.method == 'check') return <String>['wifi'];
        return null;
      },
    );
    tempHiveDir = await Directory.systemTemp.createTemp('miee_transition_test_');
    Hive.init(tempHiveDir.path);
    if (!Hive.isAdapterRegistered(TrackHiveModelAdapter().typeId)) {
      Hive.registerAdapter(TrackHiveModelAdapter());
    }
    if (!Hive.isAdapterRegistered(QueueSnapshotAdapter().typeId)) {
      Hive.registerAdapter(QueueSnapshotAdapter());
    }
    if (!Hive.isAdapterRegistered(HistoryEntryAdapter().typeId)) {
      Hive.registerAdapter(HistoryEntryAdapter());
    }
    await Hive.openBox<dynamic>(HiveBoxes.preferences);
    await Hive.openBox<QueueSnapshot>(HiveBoxes.queueState);
    await Hive.openBox<HistoryEntry>(HiveBoxes.recentlyPlayed);
    await Hive.openBox<dynamic>(HiveBoxes.mostPlayed);
    await Hive.openBox<dynamic>(HiveBoxes.playbackHistory);
    await Hive.openBox<dynamic>(HiveBoxes.profile);
    await Hive.openBox<dynamic>(HiveBoxes.artworkCache);
    await Hive.openBox<dynamic>(HiveBoxes.offlineQueue);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempHiveDir.exists()) {
      await tempHiveDir.delete(recursive: true);
    }
  });

  setUp(() {
    ytService = YouTubeAudioService();
    ytService.clearCache();
    ytService.resetTestingHooks();
    ytService.manifestFetcherForTesting = (vid, clients) async {
      if (clients != null && clients.contains(kVisionOsClient)) {
        return _fakeManifest(
          vid,
          'https://rr1.googlevideo.com/videoplayback?expire=2524608000&c=VISIONOS',
        );
      }
      return null;
    };

    player = _AutoPlayTransitionPlayer();
    handler = MieeAudioHandler(player: player);
    container = ProviderContainer(
      overrides: [
        audioHandlerProvider.overrideWithValue(handler),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await handler.disposeHandler();
    ytService.resetTestingHooks();
    ytService.clearCache();
  });

  test('Auto-advance transition syncs status=playing, clears loadingTrackId, and updates position even when ready fires during isLoadingTrack', () async {
    const track1 = Track(
      id: 'youtube_vidTrack001',
      title: 'First Song',
      artist: 'Artist A',
      duration: '3:00',
      imageUrl: '',
      filePath: '',
    );
    const track2 = Track(
      id: 'youtube_vidTrack002',
      title: 'Naan Sirithal',
      artist: 'Hiphop Tamizha',
      duration: '3:11',
      imageUrl: '',
      filePath: '',
    );

    final controller = container.read(playerControllerProvider.notifier);
    controller.setQueue([track1, track2], startIndex: 0);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await pumpEventQueue(times: 30);
    expect(container.read(playerControllerProvider).status, equals(PlaybackStatus.playing));
    expect(container.read(playerControllerProvider).loadingTrackId, isNull);

    // Simulate Track 1 finishing -> AudioHandler auto-advances to Track 2
    player.emitCompleted();
    await Future<void>.delayed(const Duration(milliseconds: 150));
    await pumpEventQueue(times: 30);

    final stateAfterTransition = container.read(playerControllerProvider);
    expect(stateAfterTransition.currentTrack?.id, equals(track2.id));
    expect(stateAfterTransition.status, equals(PlaybackStatus.playing));
    expect(stateAfterTransition.loadingTrackId, isNull);

    // Position updates must NOT be suppressed after transition
    player.emitPosition(const Duration(seconds: 45));
    await pumpEventQueue(times: 10);
    expect(container.read(playerControllerProvider).position, equals(const Duration(seconds: 45)));
  });
}
