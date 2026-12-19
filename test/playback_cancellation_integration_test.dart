import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'package:Miee/core/audio/audio_handler.dart';
import 'package:Miee/core/audio/youtube_audio_service.dart';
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

Track _ytTrack(String videoId, String title) => Track(
      id: 'youtube_$videoId',
      title: title,
      artist: 'Test Artist',
      duration: '3:00',
      imageUrl: '',
      filePath: 'https://www.youtube.com/watch?v=$videoId',
    );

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
  Duration? get duration => const Duration(minutes: 3);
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
    if (source is UriAudioSource) {
      loadedUrls.add(source.uri.toString());
    } else {
      loadedUrls.add(source.toString());
    }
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late YouTubeAudioService service;

  setUp(() {
    service = YouTubeAudioService();
    service.clearCache();
    service.resetTestingHooks();
    service.platformOverrideForTesting = TargetPlatform.android;
    service.clientTimeoutForTesting = const Duration(seconds: 2);
    service.overallTimeoutForTesting = const Duration(seconds: 3);
  });

  tearDown(() {
    service.clearCache();
    service.resetTestingHooks();
  });

  test('switching from Track A to Track B cancels A and prevents late overwrite',
      () async {
    final compA = Completer<StreamManifest?>();
    final compB = Completer<StreamManifest?>();
    service.manifestFetcherForTesting = (videoId, _) {
      if (videoId == 'trackA12345') return compA.future;
      if (videoId == 'trackB12345') return compB.future;
      return Future.value(null);
    };
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final player = _FakeAudioPlayer();
    final handler = MieeAudioHandler(player: player);

    final loadA = handler.loadQueue([_ytTrack('trackA12345', 'Track A')]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(service.activeInFlightCountForTesting, 1);

    // Switching to B cancels A's owned resolution cleanly
    final loadB = handler.loadQueue([_ytTrack('trackB12345', 'Track B')]);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    compB.complete(
      _fakeManifest('trackB12345', 'https://example.com/track-b.m4a?c=ANDROID'),
    );
    await loadB;

    // Late completion of A after B has loaded must neither overwrite B nor cache A
    compA.complete(
      _fakeManifest('trackA12345', 'https://example.com/track-a.m4a?c=ANDROID'),
    );
    await loadA;
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(player.loadedUrls, ['https://example.com/track-b.m4a?c=ANDROID']);
    expect(service.isCached('trackA12345'), isFalse);
    expect(service.isCached('trackB12345'), isTrue);

    await handler.disposeHandler();
  });

  test('rapid A -> B -> C switching preserves C as the active audio source',
      () async {
    final compA = Completer<StreamManifest?>();
    final compB = Completer<StreamManifest?>();
    final compC = Completer<StreamManifest?>();
    service.manifestFetcherForTesting = (videoId, _) {
      if (videoId == 'rapidA12345') return compA.future;
      if (videoId == 'rapidB12345') return compB.future;
      if (videoId == 'rapidC12345') return compC.future;
      return Future.value(null);
    };
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final player = _FakeAudioPlayer();
    final handler = MieeAudioHandler(player: player);

    final fA = handler.loadQueue([_ytTrack('rapidA12345', 'A')]);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final fB = handler.loadQueue([_ytTrack('rapidB12345', 'B')]);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final fC = handler.loadQueue([_ytTrack('rapidC12345', 'C')]);
    await Future<void>.delayed(const Duration(milliseconds: 10));

    compC.complete(
      _fakeManifest('rapidC12345', 'https://example.com/c.m4a?c=ANDROID'),
    );
    await fC;
    compA.complete(
      _fakeManifest('rapidA12345', 'https://example.com/a.m4a?c=ANDROID'),
    );
    compB.complete(
      _fakeManifest('rapidB12345', 'https://example.com/b.m4a?c=ANDROID'),
    );
    await Future.wait([fA, fB]);

    expect(player.loadedUrls, ['https://example.com/c.m4a?c=ANDROID']);
    expect(service.isCached('rapidC12345'), isTrue);
    expect(service.isCached('rapidA12345'), isFalse);
    expect(service.isCached('rapidB12345'), isFalse);

    await handler.disposeHandler();
  });

  test('shared resolution stays alive while another owned subscriber needs it',
      () async {
    final comp = Completer<StreamManifest?>();
    service.manifestFetcherForTesting = (videoId, _) => comp.future;
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final ownerA = Object();
    final ownerB = Object();

    final fA = service.getAudioStream('shared12345', owner: ownerA);
    final fB = service.getAudioStream('shared12345', owner: ownerB);

    // Releasing ownerA must NOT cancel ownerB's shared work
    final cancelledAfterA =
        service.releaseResolution('shared12345', owner: ownerA);
    expect(cancelledAfterA, isFalse);
    expect(service.activeInFlightCountForTesting, 1);

    comp.complete(
      _fakeManifest('shared12345', 'https://example.com/shared.m4a?c=ANDROID'),
    );
    final resA = await fA;
    final resB = await fB;
    expect(resA, isNotNull);
    expect(resB, isNotNull);
    expect(resB!.url, contains('shared.m4a'));
  });

  test('unowned prefetch subscriber keeps shared resolution alive during track switch',
      () async {
    final compShared = Completer<StreamManifest?>();
    final compOther = Completer<StreamManifest?>();
    service.manifestFetcherForTesting = (videoId, _) {
      if (videoId == 'prefet12345') return compShared.future;
      if (videoId == 'otherX12345') return compOther.future;
      return Future.value(null);
    };
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    // Simulate NextTrackPreloader calling getAudioStream without explicit owner
    final prefetchFuture = service.getAudioStream('prefet12345');
    final owner = Object();
    service.getAudioStream('prefet12345', owner: owner);

    // Releasing the handler's owner must leave the prefetcher's work intact
    final cancelled = service.releaseResolution('prefet12345', owner: owner);
    expect(cancelled, isFalse);
    expect(service.activeInFlightCountForTesting, 1);

    compShared.complete(
      _fakeManifest('prefet12345', 'https://example.com/pref.m4a?c=ANDROID'),
    );
    final prefResult = await prefetchFuture;
    expect(prefResult, isNotNull);
    expect(prefResult!.url, contains('pref.m4a'));
  });

  test('disposeHandler cancels owned in-flight resolution cleanly', () async {
    final comp = Completer<StreamManifest?>();
    service.manifestFetcherForTesting = (videoId, _) => comp.future;
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final player = _FakeAudioPlayer();
    final handler = MieeAudioHandler(player: player);

    final loadFuture = handler.loadQueue([_ytTrack('dispV123456', 'Track')]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(service.activeInFlightCountForTesting, 1);

    await handler.disposeHandler();
    expect(service.activeInFlightCountForTesting, 0);

    comp.complete(
      _fakeManifest('dispV123456', 'https://example.com/disposed.m4a?c=ANDROID'),
    );
    await loadFuture;
    expect(service.isCached('dispV123456'), isFalse);
  });

  test('releasing sole owner cancels underlying operation and prevents stale cache write',
      () async {
    final comp = Completer<StreamManifest?>();
    service.manifestFetcherForTesting = (videoId, _) => comp.future;
    service.fallbackReadabilityValidatorForTesting = (_, __) async => true;

    final owner = Object();
    final future = service.getAudioStream('soleOw12345', owner: owner);
    expect(service.activeInFlightCountForTesting, 1);

    final cancelled = service.releaseResolution('soleOw12345', owner: owner);
    expect(cancelled, isTrue);
    expect(service.activeInFlightCountForTesting, 0);

    comp.complete(
      _fakeManifest('soleOw12345', 'https://example.com/stale.m4a?c=ANDROID'),
    );
    final res = await future;
    expect(res, isNull);
    expect(service.isCached('soleOw12345'), isFalse);
  });
}
