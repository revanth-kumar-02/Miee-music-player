import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'package:Miee/core/audio/audio_handler.dart';
import 'package:Miee/core/audio/youtube_audio_service.dart';
import 'package:Miee/core/network/network_request_coordinator.dart';
import 'package:Miee/features/search/data/playback_source_resolver.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';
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

class _FakeAudioPlayer extends AudioPlayer {
  _FakeAudioPlayer() : super(handleInterruptions: false);

  final StreamController<PlayerState> _stateController =
      StreamController<PlayerState>.broadcast();
  final StreamController<Duration> _posController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration?> _durController =
      StreamController<Duration?>.broadcast();
  final StreamController<PlaybackEvent> _eventController =
      StreamController<PlaybackEvent>.broadcast();

  final List<String> loadedUrls = [];

  @override
  bool get playing => false;
  @override
  ProcessingState get processingState => ProcessingState.idle;
  @override
  Duration get position => Duration.zero;
  @override
  Duration get bufferedPosition => Duration.zero;
  @override
  Duration? get duration => const Duration(minutes: 2, seconds: 15);
  @override
  Stream<PlayerState> get playerStateStream => _stateController.stream;
  @override
  Stream<Duration> get positionStream => _posController.stream;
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
    loadedUrls.add(source is UriAudioSource ? source.uri.toString() : '$source');
    return duration;
  }

  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {
    await _stateController.close();
    await _posController.close();
    await _durController.close();
    await _eventController.close();
  }
}

class _StubYouTubeRepository extends YouTubeRepository {
  final List<YouTubeVideo> candidates;
  _StubYouTubeRepository(this.candidates);

  @override
  Future<List<YouTubeVideo>> search(
    String query, {
    int page = 1,
    bool forceFresh = false,
    NetworkPriority priority = NetworkPriority.userSearch,
    dynamic cancelToken,
  }) async =>
      candidates;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late YouTubeAudioService service;

  setUp(() {
    service = YouTubeAudioService();
    service.clearCache();
    service.resetTestingHooks();
    service.resetCircuitBreakersForTesting();
    service.platformOverrideForTesting = TargetPlatform.android;
    service.clientTimeoutForTesting = const Duration(milliseconds: 60);
    service.overallTimeoutForTesting = const Duration(milliseconds: 400);
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;
  });

  tearDown(() {
    service.clearCache();
    service.resetTestingHooks();
    service.resetCircuitBreakersForTesting();
  });

  test('repeated timeouts never create unlimited YoutubeExplode clients',
      () async {
    service.dispose();
    var createdClients = 0;
    service.explodeClientFactoryForTesting = () {
      createdClients++;
      return YoutubeExplode();
    };
    service.manifestFetcherForTesting = (videoId, _) async {
      throw TimeoutException('Simulated timeout');
    };

    for (var i = 0; i < 3; i++) {
      final res = await service.getAudioStream('tmoVid0000$i');
      expect(res, isNull);
    }
    expect(createdClients, 1);
    expect(service.retiredHandleCountForTesting, 0);
  });

  test('global manifest concurrency remains bounded under uncancelled sockets',
      () async {
    final hungCompleters = <Completer<StreamManifest?>>[];
    service.maxActiveManifestOpsForTesting = 2;
    service.clientTimeoutForTesting = const Duration(milliseconds: 40);
    service.overallTimeoutForTesting = const Duration(milliseconds: 250);
    service.manifestFetcherForTesting = (videoId, _) {
      final c = Completer<StreamManifest?>();
      hungCompleters.add(c);
      return c.future;
    };

    // Launch two sequential attempts that time out while leaving sockets open.
    final res = await service.getAudioStream('capVid00001');
    expect(res, isNull);

    // Underlying operations never settled yet, so concurrency cap stopped at 2.
    expect(hungCompleters.length, 2);
    expect(service.activeManifestOpsForTesting, 2);

    // Settling the hung sockets frees the slots cleanly.
    for (final c in hungCompleters) {
      c.complete(null);
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(service.activeManifestOpsForTesting, 0);
  });

  test('prefetch leaves reserved concurrency headroom for interactive playback',
      () async {
    final hung = <Completer<StreamManifest?>>[];
    service.maxActiveManifestOpsForTesting = 4;
    service.clientTimeoutForTesting = const Duration(milliseconds: 40);
    service.overallTimeoutForTesting = const Duration(milliseconds: 200);
    service.manifestFetcherForTesting = (videoId, _) {
      final c = Completer<StreamManifest?>();
      hung.add(c);
      return c.future;
    };

    // Prefetch is capped at max - 2 = 2 active ops.
    final prefRes = await service.getAudioStream('prefCap0001', isPrefetch: true);
    expect(prefRes, isNull);
    expect(hung.length, 2);
    expect(service.activeManifestOpsForTesting, 2);

    // Interactive playback can still use the reserved 2 slots.
    service.manifestFetcherForTesting = (videoId, _) async {
      return _fakeManifest(
        videoId,
        'https://example.com/interactive.m4a?c=VISIONOS',
      );
    };
    final playRes = await service.getAudioStream('playOk00001', owner: Object());
    expect(playRes, isNotNull);
    expect(playRes!.url, contains('interactive.m4a'));

    for (final c in hung) {
      c.complete(null);
    }
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(service.activeManifestOpsForTesting, 0);
  });

  test('repeated timeouts open client circuit breaker and cooldown permits recovery probe',
      () async {
    var fakeNow = DateTime(2026, 12, 20, 9, 30, 0);
    service.clockForTesting = () => fakeNow;

    var visionOsCalls = 0;
    service.manifestFetcherForTesting = (videoId, ytClients) async {
      final client = ytClients?.first.payload['context']['client']['clientName']
              as String? ??
          'DEFAULT';
      if (client == 'VISIONOS') {
        visionOsCalls++;
        throw TimeoutException('VISIONOS hung');
      }
      throw VideoUnplayableException("Video '$videoId' is unplayable.");
    };

    // 3 consecutive timeouts open VISIONOS circuit breaker.
    for (var i = 0; i < 3; i++) {
      await service.getAudioStream('cbFail0000$i');
    }
    expect(visionOsCalls, 3);
    expect(service.isClientCircuitOpenForTesting('VISIONOS'), isTrue);

    // While circuit is open, VISIONOS is skipped completely.
    await service.getAudioStream('cbSkip00001');
    expect(visionOsCalls, 3);

    // Advance past 60s cooldown -> single half-open recovery probe succeeds and closes circuit.
    fakeNow = fakeNow.add(const Duration(seconds: 61));
    service.manifestFetcherForTesting = (videoId, ytClients) async {
      final client = ytClients?.first.payload['context']['client']['clientName']
              as String? ??
          'DEFAULT';
      if (client == 'VISIONOS') {
        visionOsCalls++;
        return _fakeManifest(
          videoId,
          'https://example.com/recovered-visionos.m4a?c=VISIONOS',
        );
      }
      return null;
    };

    final recovered = await service.getAudioStream('cbRecv00001');
    expect(recovered, isNotNull);
    expect(recovered!.clientName, 'VISIONOS');
    expect(visionOsCalls, 4);
    expect(service.isClientCircuitOpenForTesting('VISIONOS'), isFalse);
  });

  test('single VideoUnplayableException does not open client circuit breaker',
      () async {
    service.manifestFetcherForTesting = (videoId, _) async {
      throw VideoUnplayableException("Video '$videoId' is unplayable.");
    };

    await service.getAudioStream('unplay00001');
    expect(service.isClientCircuitOpenForTesting('VISIONOS'), isFalse);
    expect(service.isLastFailurePermanent('unplay00001'), isTrue);
    expect(service.shouldSkipSameVideoRetry('unplay00001'), isTrue);
  });

  test('all-timeout failure skips same-video retry and tries only one alternate',
      () async {
    final callsByVideo = <String, int>{};
    service.manifestFetcherForTesting = (videoId, _) async {
      callsByVideo[videoId] = (callsByVideo[videoId] ?? 0) + 1;
      throw TimeoutException('Timed out');
    };

    final player = _FakeAudioPlayer();
    final resolver = PlaybackSourceResolver(
      youtubeRepository: _StubYouTubeRepository(const [
        YouTubeVideo(
          id: 'altOne12345',
          title: 'Sit Back n Relax - Theme',
          channelTitle: 'Sai Abhyankkar',
          duration: '2:15',
          thumbnailUrl: '',
          viewCount: '100K',
        ),
        YouTubeVideo(
          id: 'altTwo12345',
          title: 'Sit Back n Relax - Theme',
          channelTitle: 'Sai Abhyankkar',
          duration: '2:15',
          thumbnailUrl: '',
          viewCount: '90K',
        ),
      ]),
    );
    final handler = MieeAudioHandler(
      player: player,
      sourceResolver: resolver,
    );

    const track = Track(
      id: 'youtube_primId12345',
      title: 'Sit Back n Relax - Theme',
      artist: 'Sai Abhyankkar',
      duration: '2:15',
      imageUrl: '',
      filePath: 'https://www.youtube.com/watch?v=primId12345',
    );

    await expectLater(handler.loadQueue([track]), throwsException);

    // Primary: 4 clients tried ONCE (no attempt 2/2).
    expect(callsByVideo['primId12345'], 4);
    // Alternate: ONLY 1 alternate candidate attempted.
    expect(callsByVideo['altOne12345'], 4);
    expect(callsByVideo['altTwo12345'], isNull);

    await handler.disposeHandler();
  });

  test('maxDuration clamps nested getAudioStream timeout cleanly', () async {
    service.clientTimeoutForTesting = const Duration(milliseconds: 500);
    service.overallTimeoutForTesting = const Duration(seconds: 5);
    service.manifestFetcherForTesting = (videoId, _) async {
      await Future<void>.delayed(const Duration(seconds: 1));
      return _fakeManifest(videoId, 'https://example.com/slow.m4a');
    };

    final sw = Stopwatch()..start();
    final res = await service.getAudioStream(
      'maxDur00001',
      maxDuration: const Duration(milliseconds: 120),
    );
    sw.stop();

    expect(res, isNull);
    expect(sw.elapsedMilliseconds, lessThan(350));
    expect(service.isCached('maxDur00001'), isFalse);
  });
}
