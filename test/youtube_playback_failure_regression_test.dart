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

  final List<AudioSource> loadedSources = [];

  @override
  bool get playing => false;
  @override
  ProcessingState get processingState => ProcessingState.idle;
  @override
  Duration get position => Duration.zero;
  @override
  Duration get bufferedPosition => Duration.zero;
  @override
  Duration? get duration => const Duration(minutes: 5, seconds: 3);
  @override
  Stream<PlayerState> get playerStateStream => _stateController.stream;
  @override
  Stream<Duration> get positionStream => _posController.stream;
  @override
  Stream<Duration> get bufferedPositionStream => _posController.stream;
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
    loadedSources.add(source);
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
    service.platformOverrideForTesting = TargetPlatform.android;
    service.clientTimeoutForTesting = const Duration(milliseconds: 80);
    service.overallTimeoutForTesting = const Duration(milliseconds: 350);
  });

  tearDown(() {
    service.clearCache();
    service.resetTestingHooks();
  });

  test('one client timing out while next client succeeds resolves cleanly',
      () async {
    final calls = <String>[];
    service.manifestFetcherForTesting = (videoId, ytClients) async {
      final client = ytClients?.first.payload['context']['client']['clientName']
              as String? ??
          'DEFAULT';
      calls.add(client);
      if (calls.length == 1) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
        return _fakeManifest(videoId, 'https://example.com/slow.m4a?c=ANDROID');
      }
      return _fakeManifest(
          videoId, 'https://example.com/ok.m4a?c=ANDROID_VR');
    };
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final resolved = await service.getAudioStream('abc123def45');
    expect(resolved, isNotNull);
    expect(resolved!.url, contains('ok.m4a'));
    expect(resolved.clientName, 'ANDROID_SDKLESS');
    expect(calls, ['VISIONOS', 'ANDROID']);
    expect(service.getLastFailureReason('abc123def45'), isNull);
    expect(service.isCached('abc123def45'), isTrue);
  });

  test('all clients failing finishes within bounded overall deadline',
      () async {
    service.clientTimeoutForTesting = const Duration(milliseconds: 120);
    service.overallTimeoutForTesting = const Duration(milliseconds: 220);
    service.manifestFetcherForTesting = (videoId, ytClients) async {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      return _fakeManifest(videoId, 'https://example.com/late.m4a');
    };
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final sw = Stopwatch()..start();
    final resolved = await service.getAudioStream('bnd123def45');
    sw.stop();

    expect(resolved, isNull);
    expect(sw.elapsedMilliseconds, lessThan(450));
    expect(service.isCached('bnd123def45'), isFalse);
    expect(service.getLastFailureReason('bnd123def45'),
        StreamFailureReason.timeout);
    expect(service.isLastFailurePermanent('bnd123def45'), isFalse);
  });

  test('mixed timeout + VideoUnplayableException + timeout classifies as permanent unplayable',
      () async {
    var attempt = 0;
    service.manifestFetcherForTesting = (videoId, ytClients) async {
      attempt++;
      if (attempt == 2) {
        throw VideoUnplayableException("Video '$videoId' is unplayable.");
      }
      throw TimeoutException('Timed out');
    };
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final resolved = await service.getAudioStream('z2FPF7igzy4');
    expect(resolved, isNull);
    expect(attempt,
        4); // ANDROID_SDKLESS -> ANDROID_VR -> VISIONOS -> DEFAULT_MANIFEST
    expect(service.getLastFailureReason('z2FPF7igzy4'),
        StreamFailureReason.unplayable);
    expect(service.isLastFailurePermanent('z2FPF7igzy4'), isTrue);
    expect(service.isCached('z2FPF7igzy4'), isFalse);
  });

  test('rejected/invalid stream URL is never cached', () async {
    service.manifestFetcherForTesting = (videoId, ytClients) async {
      return _fakeManifest(
          videoId, 'https://example.com/blocked.m4a?c=ANDROID');
    };
    service.fallbackReadabilityValidatorForTesting = (_, __) async => false;

    final resolved = await service.getAudioStream('inv123def45');
    expect(resolved, isNull);
    expect(service.isCached('inv123def45'), isFalse);
    expect(service.getLastFailureReason('inv123def45'),
        StreamFailureReason.validationFailed);
  });

  test('late response after timeout is ignored and never cached', () async {
    final lateCompleter = Completer<StreamManifest?>();
    service.clientTimeoutForTesting = const Duration(milliseconds: 50);
    service.overallTimeoutForTesting = const Duration(milliseconds: 120);
    service.manifestFetcherForTesting = (videoId, ytClients) =>
        lateCompleter.future;
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final resolved = await service.getAudioStream('lat123def45');
    expect(resolved, isNull);

    lateCompleter.complete(
      _fakeManifest('lat123def45', 'https://example.com/too-late.m4a'),
    );
    await Future<void>.delayed(const Duration(milliseconds: 40));

    expect(service.isCached('lat123def45'), isFalse);
  });

  test('cancelResolution removes active in-flight entry cleanly', () async {
    final pending = Completer<StreamManifest?>();
    service.clientTimeoutForTesting = const Duration(seconds: 2);
    service.overallTimeoutForTesting = const Duration(seconds: 2);
    service.manifestFetcherForTesting = (videoId, ytClients) => pending.future;
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final future = service.getAudioStream('cnl123def45');
    expect(service.activeInFlightCountForTesting, 1);

    service.cancelResolution('cnl123def45');
    expect(service.activeInFlightCountForTesting, 0);

    pending.complete(
      _fakeManifest('cnl123def45', 'https://example.com/cancelled.m4a'),
    );
    final result = await future;
    expect(result, isNull);
    expect(service.isCached('cnl123def45'), isFalse);
  });

  test('PlaybackSourceResolver matches pipe-delimited fan-made theme titles without false -50 penalty',
      () {
    final resolver = PlaybackSourceResolver(
      youtubeRepository: _StubYouTubeRepository(const []),
    );
    final candidate = YouTubeVideo(
      id: 'altOk123456',
      title: "Spider-Man No Way Home: Tobey and Andrew Theme | Orchestral Version",
      channelTitle: 'Samuel Kim Music',
      duration: '5:03',
      thumbnailUrl: '',
      viewCount: '10K',
    );

    final picked = resolver.selectBestCandidate(
      [candidate],
      title:
          "Spider-Man No Way Home: Tobey and Andrew's Theme | EPIC EMOTIONAL (Fan-Made)",
      artist: 'Samuel Kim Music',
      durationStr: '5:03',
    );
    expect(picked, isNotNull);
    expect(picked!.id, 'altOk123456');
  });

  test('MieeAudioHandler skips redundant same-video retry on permanent unplayable error and resolves alternate',
      () async {
    final primaryCalls = <String>[];
    final altCalls = <String>[];

    service.manifestFetcherForTesting = (videoId, ytClients) async {
      if (videoId == 'deadVid1234') {
        primaryCalls.add(videoId);
        throw VideoUnplayableException("Video '$videoId' is unplayable.");
      }
      if (videoId == 'goodAlt1234') {
        altCalls.add(videoId);
        return _fakeManifest(
            videoId, 'https://example.com/good-alt.m4a?c=ANDROID');
      }
      return null;
    };
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final fakePlayer = _FakeAudioPlayer();
    final resolver = PlaybackSourceResolver(
      youtubeRepository: _StubYouTubeRepository([
        YouTubeVideo(
          id: 'goodAlt1234',
          title:
              "Spider-Man No Way Home: Tobey and Andrew's Theme | EPIC EMOTIONAL (Fan-Made)",
          channelTitle: 'Samuel Kim Music',
          duration: '5:03',
          thumbnailUrl: '',
          viewCount: '50K',
        ),
      ]),
    );
    final handler = MieeAudioHandler(
      player: fakePlayer,
      sourceResolver: resolver,
    );

    final track = Track(
      id: 'youtube_deadVid1234',
      title:
          "Spider-Man No Way Home: Tobey and Andrew's Theme | EPIC EMOTIONAL (Fan-Made)",
      artist: 'Samuel Kim Music',
      duration: '5:03',
      imageUrl: '',
      filePath: 'https://www.youtube.com/watch?v=deadVid1234',
    );

    await handler.loadQueue([track], startIndex: 0);

    // 4 Android clients tried ONCE (no redundant attempt 2/2 = 8 calls!)
    expect(primaryCalls.length, 4);
    expect(altCalls.isNotEmpty, isTrue);
    expect(fakePlayer.loadedSources.length, 1);

    await handler.stop();
    await fakePlayer.dispose();
  });

  test('bot-check VideoUnplayableException on ANDROID_VR is classified as rateLimited, not permanent',
      () async {
    service.manifestFetcherForTesting = (videoId, ytClients) async {
      if (ytClients != null && ytClients.contains(YoutubeApiClient.androidVr)) {
        throw VideoUnplayableException(
          "Video '$videoId' is unplayable. Reason: Sign in to confirm you’re not a bot",
        );
      }
      throw TimeoutException('Timed out');
    };
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final resolved = await service.getAudioStream('botChk12345');
    expect(resolved, isNull);
    expect(service.isLastFailurePermanent('botChk12345'), isFalse);
  });

  test('Android prioritizes VISIONOS first and succeeds without waiting for Android clients',
      () async {
    final calls = <String>[];
    service.manifestFetcherForTesting = (videoId, ytClients) async {
      final client = ytClients?.first.payload['context']['client']['clientName']
              as String? ??
          'DEFAULT';
      calls.add(client);
      if (client == 'VISIONOS') {
        return _fakeManifest(
          videoId,
          'https://example.com/visionos.m4a?c=VISIONOS',
        );
      }
      throw TimeoutException('Timed out');
    };
    service.fallbackReadabilityValidatorForTesting = (url, ua) async {
      return url.contains('visionos.m4a') && ua == kYouTubeVisionOsUserAgent;
    };

    final resolved = await service.getAudioStream('T5xcnjAG8pE');
    expect(resolved, isNotNull);
    expect(resolved!.clientName, 'VISIONOS');
    expect(resolved.userAgent, kYouTubeVisionOsUserAgent);
    expect(calls, ['VISIONOS']);
  });

  test('repeated timeouts do not spawn replacement YoutubeExplode clients',
      () async {
    service.dispose();
    var createdClients = 0;
    service.explodeClientFactoryForTesting = () {
      createdClients++;
      return YoutubeExplode();
    };
    var calls = 0;
    service.manifestFetcherForTesting = (videoId, ytClients) async {
      calls++;
      if (calls == 1) {
        throw TimeoutException('Hung socket');
      }
      return _fakeManifest(
        videoId,
        'https://example.com/recovered.m4a?c=ANDROID',
      );
    };
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final resolved = await service.getAudioStream('iso123def45');
    expect(resolved, isNotNull);
    expect(resolved!.clientName, 'ANDROID_SDKLESS');
    // P0 stabilization: timeouts do NOT blindly recycle clients.
    expect(createdClients, 1);
  });

  test('PlaybackSourceResolver matches compound hyphenated OST BGM titles by distinctive segment while rejecting unrelated themes',
      () {
    final resolver = PlaybackSourceResolver(
      youtubeRepository: _StubYouTubeRepository(const []),
    );
    const candidates = [
      YouTubeVideo(
        id: 'wrongTheme1',
        title: 'Sit Back n Relax - Theme',
        channelTitle: 'Sai Abhyankkar',
        duration: '2:16',
        thumbnailUrl: '',
        viewCount: '20K',
      ),
      YouTubeVideo(
        id: 'wrongTheme2',
        title: 'Judas Kiss - Theme',
        channelTitle: 'Sai Abhyankkar',
        duration: '1:21',
        thumbnailUrl: '',
        viewCount: '15K',
      ),
      YouTubeVideo(
        id: 'slowedEdit1',
        title: 'Undercover Unit Theme - ( s l o w e d + r e v e r b )',
        channelTitle: 'Sangeetham',
        duration: '1:12',
        thumbnailUrl: '',
        viewCount: '5K',
      ),
      YouTubeVideo(
        id: 'exactBgm001',
        title: 'Undercover Unit Theme',
        channelTitle: 'Sai Abhyankkar',
        duration: '1:04',
        thumbnailUrl: '',
        viewCount: '100K',
      ),
    ];

    final picked = resolver.selectBestCandidate(
      candidates,
      title: 'Motion Poster Rap - Undercover Unit Theme',
      artist: 'Sai Abhyankkar',
      durationStr: '1:04',
      album: 'O.M: Operation Mole (Original Motion Picture Soundtrack)',
    );
    expect(picked, isNotNull);
    expect(picked!.id, 'exactBgm001');
  });
}
