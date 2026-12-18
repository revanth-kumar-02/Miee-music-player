import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/metadata/data/musicbrainz_rate_limiter.dart';
import 'package:Miee/features/metadata/data/musicbrainz_service.dart';
import 'package:Miee/features/metadata/data/itunes_metadata_service.dart';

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

ResponseBody _json(Map<String, dynamic> value, {int status = 200}) =>
    ResponseBody.fromString(jsonEncode(value), status, headers: {
      Headers.contentTypeHeader: ['application/json']
    });

void main() {
  group('MusicBrainzRateLimiter slot reservation', () {
    test('preserves minimum request-start spacing for concurrent callers',
        () async {
      final limiter =
          MusicBrainzRateLimiter(minInterval: const Duration(milliseconds: 25));
      final starts = <DateTime>[];
      await Future.wait(List.generate(
          4,
          (_) => limiter.schedule(() async {
                starts.add(DateTime.now());
                return 1;
              })));
      for (var i = 1; i < starts.length; i++) {
        expect(starts[i].difference(starts[i - 1]),
            greaterThanOrEqualTo(const Duration(milliseconds: 20)));
      }
    });

    test('slow action does not block reservation of later start slots',
        () async {
      final limiter =
          MusicBrainzRateLimiter(minInterval: const Duration(milliseconds: 20));
      final firstStarted = Completer<void>();
      final secondStarted = Completer<void>();
      final holdFirst = Completer<void>();
      final first = limiter.schedule(() async {
        firstStarted.complete();
        await holdFirst.future;
      });
      await firstStarted.future;
      final timer = Stopwatch()..start();
      final second = limiter.schedule(() async {
        secondStarted.complete();
      });
      await secondStarted.future.timeout(const Duration(milliseconds: 150));
      expect(timer.elapsed, lessThan(const Duration(milliseconds: 150)));
      holdFirst.complete();
      await Future.wait([first, second]);
    });

    test('late scheduler wakeups do not bunch reserved request starts',
        () async {
      var clock = DateTime(2026, 1, 1);
      final limiter = MusicBrainzRateLimiter.withInterval(
        const Duration(milliseconds: 20),
        now: () => clock,
        sleep: (delay) async {
          clock = clock.add(delay + const Duration(milliseconds: 10));
        },
      );
      final starts = <DateTime>[];
      await Future.wait(List.generate(
          3,
          (_) => limiter.schedule(() async {
                starts.add(clock);
              })));
      for (var i = 1; i < starts.length; i++) {
        expect(starts[i].difference(starts[i - 1]),
            greaterThanOrEqualTo(const Duration(milliseconds: 20)));
      }
    });

    test('request failures do not poison later reservations', () async {
      final limiter =
          MusicBrainzRateLimiter(minInterval: const Duration(milliseconds: 5));
      await expectLater(
          limiter.schedule<int>(() async => throw StateError('x')),
          throwsStateError);
      expect(await limiter.schedule(() async => 7), 7);
    });

    test('queue has a finite bound while start slots are pending', () async {
      final limiter = MusicBrainzRateLimiter.withInterval(
        const Duration(seconds: 2),
        maxPendingRequests: 2,
      );
      final first = limiter.schedule(() async => 1);
      final second = limiter.schedule(() async => 2);
      await expectLater(
          limiter.schedule(() async => 3), throwsA(isA<StateError>()));
      expect(limiter.pendingReservations, lessThanOrEqualTo(2));
      await Future.wait([first, second]);
    });
  });

  group('MusicBrainz shared provider circuit', () {
    test('artist and recording 503s share threshold and open circuit',
        () async {
      final adapter = _Adapter((_) async => _json({}, status: 503));
      final dio = Dio()..httpClientAdapter = adapter;
      final service = MusicBrainzService.withTestOptions(
        dio,
        MusicBrainzRateLimiter(minInterval: Duration.zero),
      );

      expect(await service.searchArtistsAsArtistModels('artist one'), isEmpty);
      expect(service.consecutiveProviderFailures, 1);
      expect(await service.searchRecordings('recording two'), isEmpty);
      expect(service.isCircuitOpen, isTrue);
      expect(adapter.requests, hasLength(2));
      expect(
          await service.searchArtistsAsArtistModels('artist three'), isEmpty);
      expect(adapter.requests, hasLength(2));
      dio.close(force: true);
    });

    test('one half-open probe closes circuit on successful empty response',
        () async {
      var now = DateTime(2026, 1, 1);
      var calls = 0;
      final probeStarted = Completer<void>();
      final probeResponse = Completer<ResponseBody>();
      final adapter = _Adapter((options) async {
        calls++;
        if (calls <= 2) return _json({}, status: 503);
        if (calls == 3) {
          probeStarted.complete();
          return probeResponse.future;
        }
        return _json({'recordings': []});
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = MusicBrainzService.withTestOptions(
        dio,
        MusicBrainzRateLimiter(minInterval: Duration.zero),
        circuitCooldown: const Duration(seconds: 35),
        now: () => now,
      );

      await service.searchArtistsAsArtistModels('failing artist');
      await service.searchRecordings('failing recording');
      now = now.add(const Duration(seconds: 36));
      final probe = service.searchArtistsAsArtistModels('probe artist');
      await probeStarted.future;
      expect(service.isHalfOpenProbeInFlight, isTrue);
      expect(await service.searchRecordings('blocked second probe'), isEmpty);
      expect(calls, 3);

      probeResponse.complete(_json({'artists': []}));
      expect(await probe, isEmpty);
      expect(service.consecutiveProviderFailures, 0);
      expect(service.isCircuitOpen, isFalse);
      expect(await service.searchRecordings('after recovery'), isEmpty);
      expect(calls, 4);
      dio.close(force: true);
    });

    test('failed half-open probe reopens circuit for a full cooldown',
        () async {
      var now = DateTime(2026, 1, 1);
      var calls = 0;
      final adapter = _Adapter((_) async {
        calls++;
        return _json({}, status: 503);
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = MusicBrainzService.withTestOptions(
        dio,
        MusicBrainzRateLimiter(minInterval: Duration.zero),
        circuitCooldown: const Duration(seconds: 35),
        now: () => now,
      );

      await service.searchRecordings('one');
      await service.searchRecordings('two');
      now = now.add(const Duration(seconds: 36));
      await service.searchArtistsAsArtistModels('failed probe');
      expect(service.isCircuitOpen, isTrue);
      await service.searchRecordings('blocked after probe');
      expect(calls, 3);
      dio.close(force: true);
    });

    test('ordinary empty responses reset rather than increment failures',
        () async {
      var calls = 0;
      final adapter = _Adapter((_) async {
        calls++;
        if (calls == 1 || calls == 3 || calls == 4) {
          return _json({}, status: 503);
        }
        return _json({'recordings': []});
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = MusicBrainzService.withTestOptions(
        dio,
        MusicBrainzRateLimiter(minInterval: Duration.zero),
      );

      await service.searchRecordings('503 one');
      expect(service.consecutiveProviderFailures, 1);
      await service.searchRecordings('ordinary empty');
      expect(service.consecutiveProviderFailures, 0);
      await service.searchArtistsAsArtistModels('503 two');
      expect(service.isCircuitOpen, isFalse);
      await service.searchRecordings('503 three');
      expect(service.isCircuitOpen, isTrue);
      expect(calls, 4);
      dio.close(force: true);
    });

    test('caller cancellation is not counted and does not cache a late result',
        () async {
      final started = Completer<void>();
      final response = Completer<ResponseBody>();
      var calls = 0;
      final adapter = _Adapter((_) async {
        calls++;
        if (!started.isCompleted) started.complete();
        return response.future;
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = MusicBrainzService.withTestOptions(
        dio,
        MusicBrainzRateLimiter(minInterval: Duration.zero),
      );
      final token = CancelToken();
      final request = service.searchRecordings('cancel me', cancelToken: token);
      await started.future;
      final transportToken = adapter.requests.single.cancelToken;
      expect(transportToken, isNotNull);
      token.cancel('caller left');
      await pumpEventQueue();
      expect(transportToken!.isCancelled, isTrue);
      response.complete(_json({
        'recordings': [
          {'id': 'rec-1', 'title': 'Canceled result'}
        ]
      }));
      expect(await request, isEmpty);
      expect(service.consecutiveProviderFailures, 0);
      expect(await service.searchRecordings('cancel me'), hasLength(1));
      expect(calls, 2);
      dio.close(force: true);
    });

    test('iTunes request forwards caller CancelToken to Dio', () async {
      final started = Completer<void>();
      final response = Completer<ResponseBody>();
      final adapter = _Adapter((_) async {
        if (!started.isCompleted) started.complete();
        return response.future;
      });
      final dio = Dio()..httpClientAdapter = adapter;
      final service = ItunesMetadataService.withDio(dio);
      final token = CancelToken();
      final request = service.searchSongs('cancel me', cancelToken: token);

      await started.future;
      final transportToken = adapter.requests.single.cancelToken;
      expect(transportToken, isNotNull);
      token.cancel('caller left');
      await pumpEventQueue();
      expect(transportToken!.isCancelled, isTrue);
      response.complete(_json({'results': []}));
      expect(await request, isEmpty);
      dio.close(force: true);
    });

    test('503 is not retried and timeouts fail without unbounded requests',
        () async {
      var statusCalls = 0;
      final statusAdapter = _Adapter((_) async {
        statusCalls++;
        return _json({}, status: 503);
      });
      final statusDio = Dio()..httpClientAdapter = statusAdapter;
      final statusService = MusicBrainzService.withTestOptions(
        statusDio,
        MusicBrainzRateLimiter(minInterval: Duration.zero),
      );
      await statusService.searchRecordings('single attempt');
      expect(statusCalls, 1);

      final timeoutAdapter = _Adapter((options) async {
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      });
      final timeoutDio = Dio()..httpClientAdapter = timeoutAdapter;
      final timeoutService = MusicBrainzService.withTestOptions(
        timeoutDio,
        MusicBrainzRateLimiter(minInterval: Duration.zero),
      );
      expect(
          await timeoutService.searchArtistsAsArtistModels('timeout'), isEmpty);
      expect(timeoutService.consecutiveProviderFailures, 1);
      expect(timeoutAdapter.requests, hasLength(1));
      statusDio.close(force: true);
      timeoutDio.close(force: true);
    });
  });
}
