import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/youtube/data/web_music_discovery_source.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';
import 'package:Miee/features/youtube/domain/youtube_model.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

const _validTrack = YouTubeVideo(
  id: 'dQw4w9WgXcQ',
  title: 'Never Gonna Give You Up',
  channelTitle: 'Rick Astley',
  thumbnailUrl: 'https://example.com/thumb.jpg',
  duration: '3:33',
  viewCount: '1M views',
  rawTitle: 'Never Gonna Give You Up',
  rawChannelTitle: 'Rick Astley',
);

const _staleTrack = YouTubeVideo(
  id: 'stale123456',
  title: 'Never Gonna Give You Up',
  channelTitle: 'Rick Astley',
  thumbnailUrl: 'https://example.com/stale.jpg',
  duration: '3:10',
  viewCount: '10K views',
  rawTitle: 'Never Gonna Give You Up',
  rawChannelTitle: 'Rick Astley',
);

Map<String, dynamic> _songResponse() => {
      'results': [
        {
          'kind': 'song',
          'trackId': '42',
          'trackName': 'Never Gonna Give You Up',
          'artistName': 'Rick Astley',
          'trackTimeMillis': 213000,
          'artworkUrl100': 'https://example.com/art_100x100bb.jpg',
        }
      ]
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('search provider deadline and fallback', () {
    test('delivers tracks found by fallback after an empty primary', () async {
      var calls = 0;
      final dio = Dio()
        ..httpClientAdapter = _Adapter((_) async =>
            ResponseBody.fromString(jsonEncode(_songResponse()), 200));
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (_, {page = 1}) async {
          calls++;
          return const [];
        },
        webDiscoverySource: WebMusicDiscoverySource.withDio(dio: dio),
        webFallbackTimeout: const Duration(seconds: 2),
        searchTimeout: const Duration(seconds: 3),
      );

      final results = await repo.search('rick astley never gonna give you up');
      expect(calls, 1);
      expect(results, hasLength(1));
      expect(results.single.metadataIdentifier, '42');
      expect(await repo.search('rick astley never gonna give you up'),
          hasLength(1));
      dio.close(force: true);
    });

    test('empty fallback result stays empty and is not cached', () async {
      final dio = Dio()
        ..httpClientAdapter = _Adapter((_) async => ResponseBody.fromString(
            jsonEncode(<String, dynamic>{'results': <dynamic>[]}), 200));
      var primaryCalls = 0;
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (_, {page = 1}) async {
          primaryCalls++;
          return const [];
        },
        webDiscoverySource: WebMusicDiscoverySource.withDio(dio: dio),
      );

      expect(await repo.search('no matching song query'), isEmpty);
      expect(primaryCalls, 1);
      expect(await repo.search('no matching song query'), isEmpty);
      expect(primaryCalls, 2);
      dio.close(force: true);
    });

    test('fallback failure does not become a cached empty success', () async {
      final adapter =
          _Adapter((_) async => ResponseBody.fromString('provider error', 500));
      final dio = Dio()..httpClientAdapter = adapter;
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        webDiscoveryCooldown: const Duration(minutes: 1),
        webDiscoverySource: WebMusicDiscoverySource.withDio(dio: dio),
        explodeSearchOverride: (_, {page = 1}) async => const [],
      );

      expect(await repo.search('provider error query'), isEmpty);
      expect(adapter.requests, hasLength(2)); // bounded provider retry
      expect(repo.isWebDiscoveryCircuitOpen, isTrue);
      expect(await repo.search('provider error query'), isEmpty);
      expect(adapter.requests, hasLength(2));
      dio.close(force: true);
    });

    test(
        'forced refresh starts new work and stale completion cannot overwrite cache',
        () async {
      final first = Completer<List<YouTubeVideo>>();
      var calls = 0;
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (_, {page = 1}) {
          calls++;
          return calls == 1 ? first.future : Future.value([_validTrack]);
        },
        searchTimeout: const Duration(seconds: 2),
      );
      final oldRequest = repo.search('never gonna give you up');
      await Future<void>.delayed(Duration.zero);
      final refreshed =
          await repo.search('never gonna give you up', forceFresh: true);
      expect(refreshed, hasLength(1));
      first.complete([_staleTrack]);
      await oldRequest;
      expect(calls, 2);
      final cached = await repo.search('never gonna give you up');
      expect(cached, hasLength(1));
      expect(cached.single.id, _validTrack.id);
    });

    test('primary timeout leaves remaining deadline for fallback delivery',
        () async {
      final dio = Dio()
        ..httpClientAdapter = _Adapter((_) async =>
            ResponseBody.fromString(jsonEncode(_songResponse()), 200));
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeAttemptTimeout: const Duration(milliseconds: 20),
        webFallbackTimeout: const Duration(seconds: 1),
        searchTimeout: const Duration(seconds: 2),
        explodeSearchOverride: (_, {page = 1}) =>
            Completer<List<YouTubeVideo>>().future,
        webDiscoverySource: WebMusicDiscoverySource.withDio(dio: dio),
      );

      final results = await repo.search('rick astley never gonna give you up');
      expect(results, hasLength(1));
      dio.close(force: true);
    });

    test('canceled request cannot deliver or cache its late result', () async {
      final completer = Completer<List<YouTubeVideo>>();
      final token = CancelToken();
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (_, {page = 1}) => completer.future,
        searchTimeout: const Duration(seconds: 2),
      );
      final request =
          repo.search('never gonna give you up', cancelToken: token);
      await Future<void>.delayed(Duration.zero);
      token.cancel('superseded');
      completer.complete([_validTrack]);
      expect(await request, isEmpty);
      expect(await repo.search('never gonna give you up'), hasLength(1));
    });

    test('repeated canceled Explode searches return promptly and stay bounded',
        () async {
      final pending = <Completer<List<YouTubeVideo>>>[];
      var calls = 0;
      final dio = Dio()
        ..httpClientAdapter = _Adapter(
            (_) async => ResponseBody.fromString('{"results":[]}', 200));
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeAttemptTimeout: const Duration(seconds: 2),
        searchTimeout: const Duration(seconds: 4),
        explodeSearchOverride: (_, {page = 1}) {
          calls++;
          final completer = Completer<List<YouTubeVideo>>();
          pending.add(completer);
          return completer.future;
        },
        webDiscoverySource: WebMusicDiscoverySource.withDio(dio: dio),
      );

      for (var i = 0; i < 5; i++) {
        final token = CancelToken();
        final request = repo.search('cancel query $i', cancelToken: token);
        await Future<void>.delayed(Duration.zero);
        token.cancel('superseded');
        expect(
            await request.timeout(const Duration(milliseconds: 250)), isEmpty);
      }

      // Two underlying requests may remain alive because YoutubeExplode cannot
      // be aborted; subsequent logical searches must skip starting more.
      expect(calls, lessThanOrEqualTo(2));
      for (final completer in pending) {
        if (!completer.isCompleted) completer.complete(const []);
      }
      dio.close(force: true);
    });
  });

  group('web fallback transport cancellation and timeout', () {
    test('repository cancellation reaches active fallback Dio request',
        () async {
      final started = Completer<void>();
      final requestCanceled = Completer<void>();
      final adapter = _Adapter((options) async {
        started.complete();
        unawaited(options.cancelToken?.whenCancel.then((_) {
          if (!requestCanceled.isCompleted) requestCanceled.complete();
        }));
        await Future<void>.delayed(const Duration(seconds: 1));
        return ResponseBody.fromString('{"results":[]}', 200);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (_, {page = 1}) async => const [],
        searchTimeout: const Duration(seconds: 2),
        webDiscoverySource: WebMusicDiscoverySource.withDio(dio: dio),
      );
      final token = CancelToken();
      final result = repo.search('cancel fallback query', cancelToken: token);
      await started.future;
      token.cancel('new query');
      expect(await result, isEmpty);
      await requestCanceled.future.timeout(const Duration(milliseconds: 300));
      dio.close(force: true);
    });

    test('timeout propagates and sends cancellation to the active Dio request',
        () async {
      final started = Completer<void>();
      final requestCanceled = Completer<void>();
      final adapter = _Adapter((options) async {
        started.complete();
        unawaited(options.cancelToken?.whenCancel
            .then((_) => requestCanceled.complete()));
        await Future<void>.delayed(const Duration(seconds: 1));
        return ResponseBody.fromString('{"results":[]}', 200);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final source = WebMusicDiscoverySource.withDio(dio: dio);

      await expectLater(
        source.searchVideos('timeout query',
            retryDelay: Duration.zero,
            timeout: const Duration(milliseconds: 30)),
        throwsA(isA<TimeoutException>()),
      );
      await started.future;
      await requestCanceled.future.timeout(const Duration(milliseconds: 300));
      expect(adapter.requests, hasLength(1));
      dio.close(force: true);
    });
  });
}
