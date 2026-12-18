import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/youtube/data/web_music_discovery_source.dart';

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    return handler(options);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _itunesSongPayload(String title, String trackId) => {
      'results': [
        {
          'kind': 'song',
          'trackId': trackId,
          'trackName': title,
          'artistName': 'Official Artist',
          'trackTimeMillis': 215000,
          'artworkUrl100': 'https://example.com/art_100x100bb.jpg',
        }
      ]
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P1 Fix 3: WebMusicDiscoverySource in-flight cancellation isolation',
      () {
    test(
        '1-4 & 10. Caller A starts, Caller B joins, A cancels -> B receives complete result and caches it',
        () async {
      final started = Completer<void>();
      final gate = Completer<ResponseBody>();
      var dioCalls = 0;

      final dio = Dio()
        ..httpClientAdapter = _Adapter((_) {
          dioCalls++;
          if (!started.isCompleted) started.complete();
          return gate.future;
        });

      final source = WebMusicDiscoverySource.withDio(dio: dio);

      final tokenA = CancelToken();
      final tokenB = CancelToken();

      final futureA = source.searchVideos(
        'Vaseegara',
        retryDelay: Duration.zero,
        cancelToken: tokenA,
      );
      final futureB = source.searchVideos(
        'Vaseegara',
        retryDelay: Duration.zero,
        cancelToken: tokenB,
      );

      await started.future;
      expect(dioCalls, equals(1));

      // Caller A cancels; Caller B remains active and must receive the result.
      tokenA.cancel('Caller A left');
      expect(await futureA, isEmpty);

      gate.complete(
        ResponseBody.fromString(
          jsonEncode(_itunesSongPayload('Vaseegara', '101')),
          200,
        ),
      );

      final resB = await futureB;
      expect(resB, hasLength(1));
      expect(resB.single.metadataIdentifier, equals('101'));

      // Result was cached because Caller B remained active.
      final cached = await source.searchVideos(
        'Vaseegara',
        retryDelay: Duration.zero,
      );
      expect(cached, hasLength(1));
      expect(dioCalls, equals(1));
      source.dispose();
    });

    test(
        '5. Caller B cancels while Caller A remains active -> A receives result',
        () async {
      final started = Completer<void>();
      final gate = Completer<ResponseBody>();

      final dio = Dio()
        ..httpClientAdapter = _Adapter((_) {
          if (!started.isCompleted) started.complete();
          return gate.future;
        });

      final source = WebMusicDiscoverySource.withDio(dio: dio);

      final tokenA = CancelToken();
      final tokenB = CancelToken();

      final futureA = source.searchVideos(
        'Interstellar',
        retryDelay: Duration.zero,
        cancelToken: tokenA,
      );
      final futureB = source.searchVideos(
        'Interstellar',
        retryDelay: Duration.zero,
        cancelToken: tokenB,
      );

      await started.future;
      tokenB.cancel('Caller B left');
      expect(await futureB, isEmpty);

      gate.complete(
        ResponseBody.fromString(
          jsonEncode(_itunesSongPayload('Interstellar', '202')),
          200,
        ),
      );

      final resA = await futureA;
      expect(resA, hasLength(1));
      expect(resA.single.metadataIdentifier, equals('202'));
      source.dispose();
    });

    test(
        '6 & 9. Both callers cancel -> underlying Dio request is cancelled and nothing is cached',
        () async {
      final started = Completer<void>();
      final gate = Completer<ResponseBody>();
      RequestOptions? capturedRequest;
      var dioCalls = 0;

      final dio = Dio()
        ..httpClientAdapter = _Adapter((options) {
          dioCalls++;
          capturedRequest = options;
          if (!started.isCompleted) started.complete();
          return gate.future;
        });

      final source = WebMusicDiscoverySource.withDio(dio: dio);

      final tokenA = CancelToken();
      final tokenB = CancelToken();

      final futureA = source.searchVideos(
        'Believer',
        retryDelay: Duration.zero,
        cancelToken: tokenA,
      );
      final futureB = source.searchVideos(
        'Believer',
        retryDelay: Duration.zero,
        cancelToken: tokenB,
      );

      await started.future;
      expect(capturedRequest, isNotNull);
      expect(capturedRequest!.cancelToken?.isCancelled, isFalse);

      tokenA.cancel('A cancelled');
      expect(await futureA, isEmpty);
      expect(capturedRequest!.cancelToken?.isCancelled, isFalse);

      tokenB.cancel('B cancelled');
      expect(await futureB, isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(capturedRequest!.cancelToken?.isCancelled, isTrue);

      // Nothing cached; next uncancelled call starts a fresh request.
      expect(dioCalls, equals(1));
      final preCancelled = CancelToken()..cancel('skip');
      expect(
        await source.searchVideos('Believer', cancelToken: preCancelled),
        isEmpty,
      );
      expect(dioCalls, equals(1));
      source.dispose();
    });

    test('7. caller-local timeout does not cancel another subscriber',
        () async {
      final started = Completer<void>();
      final gate = Completer<ResponseBody>();
      var dioCalls = 0;

      final dio = Dio()
        ..httpClientAdapter = _Adapter((_) {
          dioCalls++;
          if (!started.isCompleted) started.complete();
          return gate.future;
        });

      final source = WebMusicDiscoverySource.withDio(dio: dio);

      // Caller A has a short 40ms timeout.
      final futureA = source.searchVideos(
        'Avengers Main Theme',
        retryDelay: Duration.zero,
        timeout: const Duration(milliseconds: 40),
      );

      await started.future;
      // Caller B joins with a longer timeout.
      final futureB = source.searchVideos(
        'Avengers Main Theme',
        retryDelay: Duration.zero,
        timeout: const Duration(seconds: 2),
      );

      // Caller A times out and throws TimeoutException, without cancelling B.
      await expectLater(futureA, throwsA(isA<TimeoutException>()));

      gate.complete(
        ResponseBody.fromString(
          jsonEncode(_itunesSongPayload('Avengers Main Theme', '303')),
          200,
        ),
      );

      final resB = await futureB;
      expect(resB, hasLength(1));
      expect(resB.single.metadataIdentifier, equals('303'));
      expect(dioCalls, equals(1));
      source.dispose();
    });

    test('8. pre-cancelled callers do not initiate provider requests',
        () async {
      var dioCalls = 0;
      final dio = Dio()
        ..httpClientAdapter = _Adapter((_) async {
          dioCalls++;
          return ResponseBody.fromString(
            jsonEncode(_itunesSongPayload('Never', '404')),
            200,
          );
        });

      final source = WebMusicDiscoverySource.withDio(dio: dio);
      final cancelled = CancelToken()..cancel('Already cancelled');

      final res = await source.searchVideos('Never', cancelToken: cancelled);
      expect(res, isEmpty);
      expect(dioCalls, equals(0));
      source.dispose();
    });

    test(
        '11-13. forceRefresh supersedes older operations, blocks late overwrites, and preserves newer in-flight entry',
        () async {
      final staleStarted = Completer<void>();
      final staleGate = Completer<ResponseBody>();
      final freshStarted = Completer<void>();
      final freshGate = Completer<ResponseBody>();
      var dioCalls = 0;

      final dio = Dio()
        ..httpClientAdapter = _Adapter((_) {
          dioCalls++;
          if (dioCalls == 1) {
            if (!staleStarted.isCompleted) staleStarted.complete();
            return staleGate.future;
          }
          if (!freshStarted.isCompleted) freshStarted.complete();
          return freshGate.future;
        });

      final source = WebMusicDiscoverySource.withDio(dio: dio);

      final staleFuture =
          source.searchVideos('Vaseegara', retryDelay: Duration.zero);
      await staleStarted.future;

      final freshFuture = source.searchVideos(
        'Vaseegara',
        retryDelay: Duration.zero,
        forceRefresh: true,
      );
      await freshStarted.future;
      expect(dioCalls, equals(2));

      // Stale completes first -> must NOT overwrite cache or remove fresh in-flight entry.
      staleGate.complete(
        ResponseBody.fromString(
          jsonEncode(_itunesSongPayload('Vaseegara', 'stale_1')),
          200,
        ),
      );
      final staleRes = await staleFuture;
      expect(staleRes.single.metadataIdentifier, equals('stale_1'));

      // Joiner after stale completes joins freshFuture!
      final joinerFuture =
          source.searchVideos('Vaseegara', retryDelay: Duration.zero);
      freshGate.complete(
        ResponseBody.fromString(
          jsonEncode(_itunesSongPayload('Vaseegara', 'fresh_2')),
          200,
        ),
      );

      final freshRes = await freshFuture;
      final joinerRes = await joinerFuture;
      expect(freshRes.single.metadataIdentifier, equals('fresh_2'));
      expect(joinerRes.single.metadataIdentifier, equals('fresh_2'));
      expect(dioCalls, equals(2));

      // Cache holds fresh_2, not stale_1.
      final cached =
          await source.searchVideos('Vaseegara', retryDelay: Duration.zero);
      expect(cached.single.metadataIdentifier, equals('fresh_2'));
      expect(dioCalls, equals(2));
      source.dispose();
    });

    test('15. existing WebMusic retry and TTL expiration remain intact',
        () async {
      var fakeNow = DateTime(2026, 12, 18, 14, 0, 0);
      var dioCalls = 0;

      final dio = Dio()
        ..httpClientAdapter = _Adapter((_) async {
          dioCalls++;
          if (dioCalls == 1) {
            return ResponseBody.fromString('error', 503);
          }
          return ResponseBody.fromString(
            jsonEncode(_itunesSongPayload('Vaseegara', 'ok_$dioCalls')),
            200,
          );
        });

      final source = WebMusicDiscoverySource.withDio(
        dio: dio,
        now: () => fakeNow,
      );

      // 1st attempt 503 -> bounded retry succeeds on 2nd call.
      final res1 =
          await source.searchVideos('Vaseegara', retryDelay: Duration.zero);
      expect(dioCalls, equals(2));
      expect(res1.single.metadataIdentifier, equals('ok_2'));

      // Within 10-minute TTL -> cache hit.
      fakeNow = fakeNow.add(const Duration(minutes: 9));
      final hit =
          await source.searchVideos('Vaseegara', retryDelay: Duration.zero);
      expect(dioCalls, equals(2));
      expect(hit.single.metadataIdentifier, equals('ok_2'));

      // Past 10-minute TTL -> fresh fetch.
      fakeNow = fakeNow.add(const Duration(minutes: 2));
      final refreshed =
          await source.searchVideos('Vaseegara', retryDelay: Duration.zero);
      expect(dioCalls, equals(3));
      expect(refreshed.single.metadataIdentifier, equals('ok_3'));
      source.dispose();
    });

    test('16. coordinator disposal and cache invalidation behave correctly',
        () async {
      final started = Completer<void>();
      final gate = Completer<ResponseBody>();
      RequestOptions? capturedRequest;
      var dioCalls = 0;

      final dio = Dio()
        ..httpClientAdapter = _Adapter((options) {
          dioCalls++;
          capturedRequest = options;
          if (dioCalls <= 2) {
            return Future.value(
              ResponseBody.fromString(
                jsonEncode(_itunesSongPayload('Cached Song', 'c_$dioCalls')),
                200,
              ),
            );
          }
          if (!started.isCompleted) started.complete();
          return gate.future;
        });

      final source = WebMusicDiscoverySource.withDio(dio: dio);

      // Populate cache, then clearCache() forces a fresh fetch.
      await source.searchVideos('Cached Song', retryDelay: Duration.zero);
      expect(dioCalls, equals(1));
      source.clearCache();
      await source.searchVideos('Cached Song', retryDelay: Duration.zero);
      expect(dioCalls, equals(2));

      // Dispose while an operation is in-flight cancels its transport token.
      final inFlight =
          source.searchVideos('Dispose Test', retryDelay: Duration.zero);
      await started.future;
      expect(capturedRequest!.cancelToken?.isCancelled, isFalse);

      final expectation = expectLater(
        inFlight,
        throwsA(isA<DioException>()),
      );
      source.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(capturedRequest!.cancelToken?.isCancelled, isTrue);
      await expectation;

      // Calls after dispose do not start new requests.
      final afterDispose =
          await source.searchVideos('After Dispose', retryDelay: Duration.zero);
      expect(afterDispose, isEmpty);
      expect(dioCalls, equals(3));
    });
  });
}
