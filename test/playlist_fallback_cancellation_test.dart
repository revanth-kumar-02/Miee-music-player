import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/search/domain/online_playlist.dart';
import 'package:Miee/features/search/data/search_repository.dart';
import 'package:Miee/features/youtube/data/youtube_repository.dart';

class _PendingAdapter implements HttpClientAdapter {
  final Completer<ResponseBody> response = Completer<ResponseBody>();
  final Completer<void> requestStarted = Completer<void>();
  final List<RequestOptions> requests = [];
  bool transportCancellationSignaled = false;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    requests.add(options);
    cancelFuture?.then((_) => transportCancellationSignaled = true);
    if (!requestStarted.isCompleted) requestStarted.complete();
    return response.future;
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  group('Soundtrack playlist fallback eligibility', () {
    test('accepts contextual theme and score queries', () {
      for (final query in [
        'Avengers main theme',
        'Captain America main theme',
        'Loki TVA theme',
        'Interstellar main theme',
        'Interstellar film score',
        'theme song',
        'character theme',
        'franchise theme',
      ]) {
        expect(
          SearchRepository.isPlaylistExpansionEligibleForQuery(query),
          isTrue,
          reason: query,
        );
      }
    });

    test('accepts explicit soundtrack and existing collection queries', () {
      expect(
        SearchRepository.isPlaylistExpansionEligibleForQuery(
          'Iron Man soundtrack',
        ),
        isTrue,
      );
      expect(
        SearchRepository.isPlaylistExpansionEligibleForQuery('movie songs'),
        isTrue,
      );
      expect(
        SearchRepository.isPlaylistExpansionEligibleForQuery('artist hits'),
        isTrue,
      );
    });

    test('rejects tribute and ordinary song queries', () {
      for (final query in [
        'Wanda emotional tribute song',
        'Imagine John Lennon',
        'Loki',
        'Avengers fan reactions',
      ]) {
        expect(
          SearchRepository.isPlaylistExpansionEligibleForQuery(query),
          isFalse,
          reason: query,
        );
      }
    });
  });

  test('caller cancellation reaches the playlist Dio request', () async {
    final adapter = _PendingAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    final repository = YouTubeRepository(playlistDioFactory: () => dio);
    final token = CancelToken();

    final request = repository.getPlaylistVideos(
      'PL_test',
      limit: 12,
      cancelToken: token,
    );
    final cancellationExpectation =
        expectLater(request, throwsA(isA<DioException>()));
    await adapter.requestStarted.future;
    final dioToken = adapter.requests.single.cancelToken;
    expect(dioToken, isNotNull);
    expect(dioToken, isNot(same(token)));

    final secondToken = CancelToken();
    final secondRequest = repository.getPlaylistVideos(
      'PL_test',
      limit: 12,
      cancelToken: secondToken,
    );
    final secondCancellation =
        expectLater(secondRequest, throwsA(isA<DioException>()));
    expect(adapter.requests, hasLength(1));

    secondToken.cancel('only the second caller left');
    await secondCancellation;
    expect(dioToken!.isCancelled, isFalse);

    token.cancel('caller moved to another query');
    await Future<void>.delayed(Duration.zero);
    expect(dioToken.isCancelled, isTrue);
    await cancellationExpectation;

    adapter.response.complete(
      ResponseBody.fromString('{}', 200),
    );
    dio.close(force: true);
  });

  test('caps unresolved YoutubeExplode playlist searches at two', () async {
    final gates = <Completer<List<OnlinePlaylist>>>[];
    final repository = YouTubeRepository(
      playlistSearchTimeout: const Duration(milliseconds: 20),
      playlistSearchOverride: (_) {
        final gate = Completer<List<OnlinePlaylist>>();
        gates.add(gate);
        return gate.future;
      },
    );

    final first = repository.searchPlaylists('query one');
    final second = repository.searchPlaylists('query two');
    final third = await repository.searchPlaylists('query three');
    expect(third, isEmpty);

    await expectLater(first, throwsA(isA<TimeoutException>()));
    await expectLater(second, throwsA(isA<TimeoutException>()));
    expect(gates, hasLength(2));

    for (final gate in gates) {
      gate.complete(const []);
    }
    await Future<void>.delayed(Duration.zero);

    final fourth = repository.searchPlaylists('query four');
    expect(gates, hasLength(3));
    gates.last.complete(const []);
    expect(await fourth, isEmpty);
  });

  test('playlist video deadline cancels its active Dio transport', () async {
    final adapter = _PendingAdapter();
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ),
    )..httpClientAdapter = adapter;
    final repository = YouTubeRepository(
      playlistDioFactory: () => dio,
      playlistVideosTimeout: const Duration(milliseconds: 30),
    );

    final request = repository.getPlaylistVideos('PL_timeout');
    final cancellationExpectation =
        expectLater(request, throwsA(isA<DioException>()));
    await adapter.requestStarted.future;
    final dioToken = adapter.requests.single.cancelToken!;

    await cancellationExpectation;

    expect(dioToken.isCancelled, isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(adapter.transportCancellationSignaled, isTrue);
    adapter.response.complete(ResponseBody.fromString('{}', 200));
    dio.close(force: true);
  });
}
