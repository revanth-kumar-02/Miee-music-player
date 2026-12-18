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

YouTubeVideo _video(String id, String title) => YouTubeVideo(
      id: id,
      title: title,
      channelTitle: 'Official Artist',
      thumbnailUrl: 'https://example.com/$id.jpg',
      duration: '3:30',
      viewCount: '1M views',
      canonicalTitle: title,
      canonicalArtist: 'Official Artist',
    );

Map<String, dynamic> _itunesResponse(String title, String trackId) => {
      'results': [
        {
          'kind': 'song',
          'trackId': trackId,
          'trackName': title,
          'artistName': 'Official Artist',
          'trackTimeMillis': 210000,
          'artworkUrl100': 'https://example.com/art_100x100bb.jpg',
        }
      ]
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('P1 Fix 2: YouTubeRepository in-flight cancellation isolation', () {
    test(
        '1-4 & 10. Caller A starts, Caller B joins, A cancels -> B receives result and caches it',
        () async {
      final gate = Completer<List<YouTubeVideo>>();
      var explodeCalls = 0;
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (query, {page = 1}) {
          explodeCalls++;
          return gate.future;
        },
        webDiscoverySource: WebMusicDiscoverySource.withDio(
          dio: Dio()
            ..httpClientAdapter = _Adapter(
              (_) async => ResponseBody.fromString(
                jsonEncode(<String, dynamic>{'results': <dynamic>[]}),
                200,
              ),
            ),
        ),
      );

      final tokenA = CancelToken();
      final tokenB = CancelToken();

      final futureA = repo.search('Vaseegara', cancelToken: tokenA);
      final futureB = repo.search('Vaseegara', cancelToken: tokenB);

      await Future<void>.delayed(Duration.zero);
      expect(explodeCalls, equals(1));

      // Caller A cancels; Caller B must still receive the result.
      tokenA.cancel('Caller A left');
      expect(await futureA, isEmpty);

      gate.complete([_video('vas_1', 'Vaseegara')]);
      final resB = await futureB;
      expect(resB, hasLength(1));
      expect(resB.single.id, equals('vas_1'));

      // Result was cached because Caller B remained active.
      final cached = await repo.search('Vaseegara');
      expect(cached, hasLength(1));
      expect(explodeCalls, equals(1));
      repo.dispose();
    });

    test(
        '5. Caller B cancels while Caller A remains active -> A receives result',
        () async {
      final gate = Completer<List<YouTubeVideo>>();
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (_, {page = 1}) => gate.future,
      );

      final tokenA = CancelToken();
      final tokenB = CancelToken();

      final futureA = repo.search('Interstellar', cancelToken: tokenA);
      final futureB = repo.search('Interstellar', cancelToken: tokenB);

      await Future<void>.delayed(Duration.zero);
      tokenB.cancel('Caller B left');
      expect(await futureB, isEmpty);

      gate.complete([_video('int_1', 'Interstellar')]);
      final resA = await futureA;
      expect(resA, hasLength(1));
      expect(resA.single.id, equals('int_1'));
      repo.dispose();
    });

    test(
        '6 & 9. Both callers cancel -> underlying Dio request is cancelled and nothing is cached',
        () async {
      final dioStarted = Completer<void>();
      final dioGate = Completer<ResponseBody>();
      RequestOptions? capturedRequest;
      var explodeCalls = 0;

      final dio = Dio()
        ..httpClientAdapter = _Adapter((options) {
          capturedRequest = options;
          if (!dioStarted.isCompleted) {
            dioStarted.complete();
          }
          return dioGate.future;
        });

      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (_, {page = 1}) async {
          explodeCalls++;
          return const [];
        },
        webDiscoverySource: WebMusicDiscoverySource.withDio(dio: dio),
      );

      final tokenA = CancelToken();
      final tokenB = CancelToken();

      final futureA = repo.search('Believer', cancelToken: tokenA);
      final futureB = repo.search('Believer', cancelToken: tokenB);

      // Wait deterministically until Dio fetch is active.
      await dioStarted.future;
      expect(capturedRequest, isNotNull);
      expect(capturedRequest!.cancelToken?.isCancelled, isFalse);

      tokenA.cancel('A cancelled');
      expect(await futureA, isEmpty);
      expect(capturedRequest!.cancelToken?.isCancelled, isFalse);

      tokenB.cancel('B cancelled');
      expect(await futureB, isEmpty);
      await Future<void>.delayed(Duration.zero);
      expect(capturedRequest!.cancelToken?.isCancelled, isTrue);

      // Nothing cached; subsequent search triggers fresh provider work.
      expect(explodeCalls, equals(1));
      final nextToken = CancelToken()..cancel('skip');
      expect(await repo.search('Believer', cancelToken: nextToken), isEmpty);
      repo.dispose();
      dio.close(force: true);
    });

    test('7. caller-local searchTimeout does not cancel another subscriber',
        () async {
      final gate = Completer<List<YouTubeVideo>>();
      var calls = 0;

      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        searchTimeout: const Duration(milliseconds: 40),
        explodeSearchOverride: (_, {page = 1}) {
          calls++;
          if (calls == 1) return gate.future;
          return Future.value([_video('v_ok', 'Avengers Main Theme')]);
        },
      );

      // Caller A starts at t=0 (expires at ~40ms).
      final futureA = repo.search('Avengers Main Theme');
      await Future<void>.delayed(const Duration(milliseconds: 25));

      // Caller B joins at t=25ms (expires at ~65ms).
      final futureB = repo.search('Avengers Main Theme');

      // Caller A times out at ~40ms, returning empty, while B is still waiting.
      expect(await futureA, isEmpty);

      // Operation completes at t=50ms (before B's 65ms deadline) -> B receives it!
      gate.complete([_video('v_shared', 'Avengers Main Theme')]);
      final resB = await futureB;
      expect(resB, hasLength(1));
      expect(resB.single.id, equals('v_shared'));
      expect(calls, equals(1));
      repo.dispose();
    });

    test('8. pre-cancelled callers do not start provider requests', () async {
      var explodeCalls = 0;
      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (_, {page = 1}) async {
          explodeCalls++;
          return [_video('v_1', 'Never')];
        },
      );

      final cancelled = CancelToken()..cancel('Already cancelled');
      final res = await repo.search('Never', cancelToken: cancelled);
      expect(res, isEmpty);
      expect(explodeCalls, equals(0));
      repo.dispose();
    });

    test(
        '11-13. forceFresh supersedes older requests, blocks late overwrites, and preserves newer in-flight entry',
        () async {
      final staleGate = Completer<List<YouTubeVideo>>();
      final freshGate = Completer<List<YouTubeVideo>>();
      var calls = 0;

      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (_, {page = 1}) {
          calls++;
          if (calls == 1) return staleGate.future;
          return freshGate.future;
        },
      );

      final staleFuture = repo.search('Vaseegara');
      await Future<void>.delayed(Duration.zero);

      final freshFuture = repo.search('Vaseegara', forceFresh: true);
      await Future<void>.delayed(Duration.zero);
      expect(calls, equals(2));

      // Stale finishes first with old result -> must NOT overwrite newer entry or cache.
      staleGate.complete([_video('stale_id', 'Vaseegara')]);
      final staleRes = await staleFuture;
      expect(staleRes.single.id, equals('stale_id'));

      // A new caller joining after stale finished should still join freshFuture!
      final joinerFuture = repo.search('Vaseegara');
      freshGate.complete([_video('fresh_id', 'Vaseegara')]);
      final freshRes = await freshFuture;
      final joinerRes = await joinerFuture;
      expect(freshRes.single.id, equals('fresh_id'));
      expect(joinerRes.single.id, equals('fresh_id'));
      expect(calls, equals(2));

      // Cache holds fresh_id, not stale_id.
      final cached = await repo.search('Vaseegara');
      expect(cached.single.id, equals('fresh_id'));
      expect(calls, equals(2));
      repo.dispose();
    });

    test(
        '15 & 16. late YoutubeExplode results are ignored after cancellation and unresolved ops stay bounded <= 2',
        () async {
      final gates = <Completer<List<YouTubeVideo>>>[];
      var started = 0;
      final dio = Dio()
        ..httpClientAdapter = _Adapter(
          (_) async => ResponseBody.fromString(
            jsonEncode(<String, dynamic>{'results': <dynamic>[]}),
            200,
          ),
        );

      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        webDiscoverySource: WebMusicDiscoverySource.withDio(dio: dio),
        explodeSearchOverride: (_, {page = 1}) {
          started++;
          final c = Completer<List<YouTubeVideo>>();
          gates.add(c);
          return c.future;
        },
      );

      for (var i = 0; i < 4; i++) {
        final token = CancelToken();
        final f = repo.search('exploded $i', cancelToken: token);
        await Future<void>.delayed(Duration.zero);
        token.cancel('superseded');
        expect(await f, isEmpty);
      }

      // Bounded to at most 2 unresolved YoutubeExplode operations.
      expect(started, lessThanOrEqualTo(2));

      // Completing late Explode futures must not cache their results.
      for (var i = 0; i < gates.length; i++) {
        gates[i].complete([_video('late_$i', 'exploded $i')]);
      }
      await Future<void>.delayed(Duration.zero);

      final checkNext = await repo.search('exploded 0');
      expect(checkNext, isEmpty);
      repo.dispose();
      dio.close(force: true);
    });

    test('17. existing YouTube retry/fallback behavior remains intact',
        () async {
      var explodeCalls = 0;
      final dio = Dio()
        ..httpClientAdapter = _Adapter(
          (_) async => ResponseBody.fromString(
            jsonEncode(_itunesResponse('Vaseegara', '999')),
            200,
          ),
        );

      final repo = YouTubeRepository(
        explodeRetryDelay: Duration.zero,
        explodeSearchOverride: (_, {page = 1}) async {
          explodeCalls++;
          throw StateError('transient explode error');
        },
        webDiscoverySource: WebMusicDiscoverySource.withDio(dio: dio),
      );

      final results = await repo.search('Vaseegara');
      // 1 initial + 1 retry = 2 Explode attempts, then WebMusicDiscoverySource fallback succeeds.
      expect(explodeCalls, equals(2));
      expect(results, hasLength(1));
      expect(results.single.metadataIdentifier, equals('999'));
      repo.dispose();
      dio.close(force: true);
    });
  });
}
