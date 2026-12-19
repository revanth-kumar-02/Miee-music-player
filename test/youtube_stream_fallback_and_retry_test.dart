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
  Duration? get duration => const Duration(minutes: 1, seconds: 58);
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

  late YouTubeAudioService ytService;

  setUp(() {
    ytService = YouTubeAudioService();
    ytService.clearCache();
    ytService.resetTestingHooks();
    ytService.platformOverrideForTesting = TargetPlatform.android;
  });

  tearDown(() {
    ytService.resetTestingHooks();
    ytService.clearCache();
  });

  group('YouTubeAudioService client fallback & User-Agent inference', () {
    test(
        'inferUserAgentForUrl maps IOS, ANDROID, ANDROID_VR, and defaults to VISIONOS',
        () {
      expect(
        YouTubeAudioService.inferUserAgentForUrl(
            'https://rr1.googlevideo.com/videoplayback?c=IOS'),
        equals(kYouTubeIosUserAgent),
      );
      expect(
        YouTubeAudioService.inferUserAgentForUrl(
            'https://rr1.googlevideo.com/videoplayback?c=ANDROID'),
        equals(kYouTubeAndroidUserAgent),
      );
      expect(
        YouTubeAudioService.inferUserAgentForUrl(
            'https://rr1.googlevideo.com/videoplayback?c=ANDROID_VR'),
        equals(kYouTubeAndroidUserAgent),
      );
      expect(
        YouTubeAudioService.inferUserAgentForUrl(
            'https://rr1.googlevideo.com/videoplayback?c=VISIONOS'),
        equals(kYouTubeVisionOsUserAgent),
      );
    });

    test(
        'Uses Android SDK-less then Android VR and stops at the first resolved stream',
        () async {
      const videoId = 'gE_AABqqVjM';
      const vrUrl =
          'https://rr2.googlevideo.com/videoplayback?expire=2524608000&c=ANDROID_VR';
      final attemptedClients = <String>[];

      ytService.manifestFetcherForTesting = (vid, clients) async {
        if (clients != null && clients.contains(kAndroidSdklessClient)) {
          attemptedClients.add('ANDROID_SDKLESS');
          throw VideoUnavailableException('Video $vid unavailable');
        }
        if (clients != null && clients.contains(YoutubeApiClient.androidVr)) {
          attemptedClients.add('ANDROID_VR');
          return _fakeManifest(vid, vrUrl);
        }
        return null;
      };
      ytService.fallbackReadabilityValidatorForTesting = (url, ua) async {
        return url == vrUrl && ua == kYouTubeAndroidUserAgent;
      };

      final resolved = await ytService.getAudioStream(videoId);
      expect(resolved, isNotNull);
      expect(resolved!.clientName, equals('ANDROID_VR'));
      expect(resolved.userAgent, equals(kYouTubeAndroidUserAgent));
      expect(resolved.url, equals(vrUrl));
      expect(attemptedClients, equals(['ANDROID_SDKLESS', 'ANDROID_VR']));
    });

    test(
        'Skips iOS and falls back to default manifest after Android clients fail',
        () async {
      const videoId = 'go4Bjtp2Vbg';
      const iosUrl =
          'https://rr3.googlevideo.com/videoplayback?expire=2524608000&c=IOS';

      ytService.manifestFetcherForTesting = (vid, clients) async {
        if (clients == null) {
          return _fakeManifest(vid, iosUrl);
        }
        throw VideoUnavailableException('Unavailable');
      };
      ytService.fallbackReadabilityValidatorForTesting = (url, ua) async {
        return url == iosUrl && ua == kYouTubeIosUserAgent;
      };

      final resolved = await ytService.getAudioStream(videoId);
      expect(resolved, isNotNull);
      expect(resolved!.clientName, equals('DEFAULT_MANIFEST'));
      expect(resolved.userAgent, equals(kYouTubeIosUserAgent));
    });

    test(
        'DEFAULT_MANIFEST infers User-Agent from resolved stream URL query params',
        () async {
      const videoId = 'defManifest1';
      const defaultIosUrl =
          'https://rr4.googlevideo.com/videoplayback?expire=2524608000&c=IOS';

      ytService.manifestFetcherForTesting = (vid, clients) async {
        if (clients == null) {
          return _fakeManifest(vid, defaultIosUrl);
        }
        throw VideoUnavailableException('Unavailable');
      };
      ytService.fallbackReadabilityValidatorForTesting = (url, ua) async {
        // Must receive kYouTubeIosUserAgent (not hardcoded Android UA)
        return url == defaultIosUrl && ua == kYouTubeIosUserAgent;
      };

      final resolved = await ytService.getAudioStream(videoId);
      expect(resolved, isNotNull);
      expect(resolved!.clientName, equals('DEFAULT_MANIFEST'));
      expect(resolved.userAgent, equals(kYouTubeIosUserAgent));
    });

    test(
        'per-client timeout includes stream validation and stops later clients',
        () async {
      ytService.clientTimeoutForTesting = const Duration(milliseconds: 20);
      final calls = <String>[];
      ytService.manifestFetcherForTesting = (vid, clients) async {
        calls.add(clients == null
            ? 'DEFAULT'
            : clients.single == kAndroidSdklessClient
                ? 'ANDROID_SDKLESS'
                : clients.single == YoutubeApiClient.androidVr
                    ? 'ANDROID_VR'
                    : clients.single == kVisionOsClient
                        ? 'VISIONOS'
                        : 'UNSUPPORTED');
        return _fakeManifest(
          vid,
          'https://rr2.googlevideo.com/videoplayback?c=ANDROID',
        );
      };
      ytService.fallbackReadabilityValidatorForTesting = (url, ua) async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
        return true;
      };

      final resolved = await ytService.getAudioStream('timeoutVid01');
      expect(resolved, isNull);
      expect(calls,
          equals(['VISIONOS', 'ANDROID_SDKLESS', 'ANDROID_VR', 'DEFAULT']));
      expect(calls, isNot(contains('UNSUPPORTED')));
      expect(ytService.isCached('timeoutVid01'), isFalse);
    });

    test('forced refresh cancels and replaces an older in-flight request',
        () async {
      final firstGate = Completer<StreamManifest?>();
      var callCount = 0;
      const videoId = 'refreshVid001';
      const freshUrl =
          'https://rr2.googlevideo.com/videoplayback?c=ANDROID&expire=2524608000';
      ytService.manifestFetcherForTesting = (vid, clients) {
        callCount++;
        if (callCount == 1) return firstGate.future;
        return Future.value(_fakeManifest(vid, freshUrl));
      };
      ytService.fallbackReadabilityValidatorForTesting =
          (url, ua) async => true;

      final oldRequest = ytService.getAudioStream(videoId);
      final freshRequest =
          ytService.getAudioStream(videoId, forceRefresh: true);
      final fresh = await freshRequest;
      firstGate.complete(null);
      await oldRequest;

      expect(callCount, equals(2));
      expect(fresh?.url, equals(freshUrl));
      expect(ytService.isCached(videoId), isTrue);
    });

    test('superseded successful response cannot overwrite refreshed cache',
        () async {
      final staleGate = Completer<StreamManifest?>();
      var callCount = 0;
      const videoId = 'staleCache001';
      const staleUrl =
          'https://rr1.googlevideo.com/videoplayback?c=ANDROID&expire=2524608000&itag=stale';
      const freshUrl =
          'https://rr2.googlevideo.com/videoplayback?c=ANDROID&expire=2524608000&itag=fresh';
      ytService.manifestFetcherForTesting = (vid, clients) {
        callCount++;
        if (callCount == 1) return staleGate.future;
        return Future.value(_fakeManifest(vid, freshUrl));
      };
      ytService.fallbackReadabilityValidatorForTesting =
          (url, ua) async => true;

      final staleRequest = ytService.getAudioStream(videoId);
      final refreshed =
          await ytService.getAudioStream(videoId, forceRefresh: true);
      staleGate.complete(_fakeManifest(videoId, staleUrl));
      final staleResult = await staleRequest;
      final cacheResult = await ytService.getAudioStream(videoId);

      expect(refreshed?.url, equals(freshUrl));
      expect(staleResult, isNull);
      expect(cacheResult?.url, equals(freshUrl));
      expect(callCount, equals(2));
    });
  });

  group('MieeAudioHandler Retry after failed videoId', () {
    test(
        'Retry seeks alternate verified upload when failed videoId is marked recently failed',
        () async {
      ytService.platformOverrideForTesting = TargetPlatform.windows;
      const failedId = 'failVid0001';
      const altId = 'altGood0002';
      const altUrl =
          'https://rr5.googlevideo.com/videoplayback?expire=2524608000&c=VISIONOS';

      final fakePlayer = _FakeAudioPlayer();
      final resolver = PlaybackSourceResolver.withRepository(
        _StubYouTubeRepository([
          const YouTubeVideo(
            id: altId,
            title: 'Aathiram',
            channelTitle: 'Sushin Shyam - Topic',
            thumbnailUrl: '',
            duration: '1:58',
            viewCount: '100K',
          ),
        ]),
      );
      final handler = MieeAudioHandler(
        player: fakePlayer,
        sourceResolver: resolver,
      );
      addTearDown(handler.disposeHandler);

      // Mark failedId as recently failed (simulating prior failed attempt)
      ytService.markVideoFailed(failedId);

      final manifestCalls = <String>[];
      ytService.manifestFetcherForTesting = (vid, clients) async {
        manifestCalls.add(vid);
        if (vid == altId &&
            clients != null &&
            clients.contains(kVisionOsClient)) {
          return _fakeManifest(vid, altUrl);
        }
        return null;
      };
      ytService.fallbackReadabilityValidatorForTesting =
          (url, userAgent) async => true;

      const track = Track(
        id: 'youtube_$failedId',
        title: 'Aathiram',
        artist: 'Sushin Shyam',
        albumName: 'Scene',
        duration: '1:58',
        imageUrl: '',
        filePath: '',
      );

      await handler.loadQueue([track]);
      expect(manifestCalls, contains(altId));
      expect(manifestCalls, isNot(contains(failedId)));
      expect(fakePlayer.loadedSources, hasLength(1));
    });
  });
}
