import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/core/network/shared_in_flight.dart';

void main() {
  group('SharedInFlightCoordinator', () {
    test('1. Initiator (A) cancels; joiner (B) receives full result & caches',
        () async {
      final coord = SharedInFlightCoordinator<List<String>>();
      final gate = Completer<List<String>>();
      final tokenA = CancelToken();
      final tokenB = CancelToken();
      CancelToken? observedTransport;
      var cacheWrites = 0;
      List<String>? cached;

      final fA = coord.run(
        key: 'k1',
        cancelToken: tokenA,
        onCancel: () => const <String>[],
        onSuccess: (res) {
          cacheWrites++;
          cached = res;
        },
        operation: (t) {
          observedTransport = t;
          return gate.future;
        },
      );

      final fB = coord.run(
        key: 'k1',
        cancelToken: tokenB,
        onCancel: () => const <String>[],
        onSuccess: (res) {
          cacheWrites++;
          cached = res;
        },
        operation: (_) async => fail('Should coalesce with initiator'),
      );

      expect(coord.subscriberCountFor('k1'), 2);

      tokenA.cancel('A cancelled');
      expect(await fA, isEmpty);
      expect(observedTransport!.isCancelled, isFalse);
      expect(coord.subscriberCountFor('k1'), 1);

      gate.complete(const ['track1', 'track2']);
      expect(await fB, equals(['track1', 'track2']));
      expect(cacheWrites, 1);
      expect(cached, equals(['track1', 'track2']));
      expect(coord.activeOperationCount, 0);
    });

    test('2. Joiner (B) cancels; initiator (A) receives full result', () async {
      final coord = SharedInFlightCoordinator<List<String>>();
      final gate = Completer<List<String>>();
      final tokenA = CancelToken();
      final tokenB = CancelToken();
      CancelToken? observedTransport;

      final fA = coord.run(
        key: 'k2',
        cancelToken: tokenA,
        onCancel: () => const <String>[],
        operation: (t) {
          observedTransport = t;
          return gate.future;
        },
      );

      final fB = coord.run(
        key: 'k2',
        cancelToken: tokenB,
        onCancel: () => const <String>[],
        operation: (_) async => fail('Should coalesce'),
      );

      tokenB.cancel('B cancelled');
      expect(await fB, isEmpty);
      expect(observedTransport!.isCancelled, isFalse);
      expect(coord.subscriberCountFor('k2'), 1);

      gate.complete(const ['ok']);
      expect(await fA, equals(['ok']));
      expect(coord.activeOperationCount, 0);
    });

    test(
        '3. Both A and B cancel; underlying transport cancels and no cache write occurs',
        () async {
      final coord = SharedInFlightCoordinator<List<String>>();
      final gate = Completer<List<String>>();
      final tokenA = CancelToken();
      final tokenB = CancelToken();
      CancelToken? observedTransport;
      var cacheWrites = 0;
      var allCancelledCalled = 0;

      final fA = coord.run(
        key: 'k3',
        cancelToken: tokenA,
        onCancel: () => const <String>[],
        onSuccess: (_) => cacheWrites++,
        onAllCancelled: () => allCancelledCalled++,
        operation: (t) {
          observedTransport = t;
          return gate.future;
        },
      );

      final fB = coord.run(
        key: 'k3',
        cancelToken: tokenB,
        onCancel: () => const <String>[],
        operation: (_) async => fail('Should coalesce'),
      );

      tokenA.cancel('A');
      tokenB.cancel('B');

      expect(await fA, isEmpty);
      expect(await fB, isEmpty);
      expect(observedTransport!.isCancelled, isTrue);
      expect(allCancelledCalled, 1);

      // Late completion after all subscribers cancelled must not cache.
      gate.complete(const ['late']);
      await pumpEventQueue();
      expect(cacheWrites, 0);
      expect(coord.activeOperationCount, 0);
    });

    test('4. Timeout of one subscriber does not cancel another subscriber',
        () async {
      final coord = SharedInFlightCoordinator<String>();
      final gate = Completer<String>();
      CancelToken? observedTransport;

      final fA = coord.run(
        key: 'k4',
        timeout: const Duration(milliseconds: 10),
        onCancel: () => 'timed_out',
        operation: (t) {
          observedTransport = t;
          return gate.future;
        },
      );

      final fB = coord.run(
        key: 'k4',
        onCancel: () => 'cancelled',
        operation: (_) async => fail('Should coalesce'),
      );

      expect(await fA, 'timed_out');
      expect(observedTransport!.isCancelled, isFalse);
      expect(coord.subscriberCountFor('k4'), 1);

      gate.complete('winner');
      expect(await fB, 'winner');
    });

    test(
        '5. Pre-cancelled caller completes immediately without creating/joining entry',
        () async {
      final coord = SharedInFlightCoordinator<String>();
      final preCancelled = CancelToken()..cancel('early');
      var calls = 0;

      final res = await coord.run(
        key: 'k5',
        cancelToken: preCancelled,
        onCancel: () => 'cancelled',
        operation: (_) async {
          calls++;
          return 'ok';
        },
      );

      expect(res, 'cancelled');
      expect(calls, 0);
      expect(coord.activeOperationCount, 0);
    });

    test(
        '6. forceRefresh supersedes old operation and old finally cannot remove new entry',
        () async {
      final coord = SharedInFlightCoordinator<String>();
      final gate1 = Completer<String>();
      final gate2 = Completer<String>();
      var calls = 0;
      final cachedValues = <String>[];

      final f1 = coord.run(
        key: 'k6',
        onCancel: () => 'cancelled',
        onSuccess: cachedValues.add,
        operation: (_) {
          calls++;
          return gate1.future;
        },
      );

      final f2 = coord.run(
        key: 'k6',
        forceRefresh: true,
        onCancel: () => 'cancelled',
        onSuccess: cachedValues.add,
        operation: (_) {
          calls++;
          return gate2.future;
        },
      );

      // A 3rd caller must join f2 (newer operation), not f1.
      final f3 = coord.run(
        key: 'k6',
        onCancel: () => 'cancelled',
        operation: (_) async => fail('Should join f2'),
      );

      expect(calls, 2);
      expect(coord.subscriberCountFor('k6'), 2); // f2 + f3

      // Old operation finishes first; must NOT remove f2 from _entries or write cache.
      gate1.complete('stale');
      expect(await f1, 'stale');
      expect(coord.hasActiveOperation('k6'), isTrue);
      expect(cachedValues, isEmpty);

      gate2.complete('fresh');
      expect(await f2, 'fresh');
      expect(await f3, 'fresh');
      expect(cachedValues, equals(['fresh']));
      expect(coord.activeOperationCount, 0);
    });

    test(
        '7. Synchronous throw cleans up entry cleanly and propagates to active subscribers',
        () async {
      final coord = SharedInFlightCoordinator<String>();

      final f = coord.run(
        key: 'k7',
        onCancel: () => 'cancelled',
        operation: (_) => throw StateError('sync boom'),
      );

      await expectLater(f, throwsA(isA<StateError>()));
      expect(coord.activeOperationCount, 0);
    });

    test(
        '8. Shared error propagates to multiple active subscribers without caching',
        () async {
      final coord = SharedInFlightCoordinator<String>();
      final gate = Completer<String>();
      var cacheWrites = 0;

      final fA = coord.run(
        key: 'k8',
        onCancel: () => 'cancelled',
        onSuccess: (_) => cacheWrites++,
        operation: (_) => gate.future,
      );
      final fB = coord.run(
        key: 'k8',
        onCancel: () => 'cancelled',
        operation: (_) async => fail('Should coalesce'),
      );

      gate.completeError(Exception('network error'));
      await expectLater(fA, throwsException);
      await expectLater(fB, throwsException);
      expect(cacheWrites, 0);
      expect(coord.activeOperationCount, 0);
    });

    test(
        '9. New caller joining while earlier caller is cancelling starts/joins safely',
        () async {
      final coord = SharedInFlightCoordinator<String>();
      final gate1 = Completer<String>();
      final tokenA = CancelToken();

      final fA = coord.run(
        key: 'k9',
        cancelToken: tokenA,
        onCancel: () => 'cancelled',
        operation: (_) => gate1.future,
      );

      tokenA.cancel('cancel A');
      // After A cancels, transportToken is cancelled -> hasActiveOperation is false,
      // so a new caller must NOT join the cancelled operation.
      expect(coord.hasActiveOperation('k9'), isFalse);

      final fNew = coord.run(
        key: 'k9',
        onCancel: () => 'cancelled',
        operation: (_) async => 'fresh_after_cancel',
      );

      expect(await fA, 'cancelled');
      expect(await fNew, 'fresh_after_cancel');
      gate1.complete('late_from_old');
      await pumpEventQueue();
      expect(coord.activeOperationCount, 0);
    });

    test(
        '10. dispose cancels active transports and rejects new runs with onCancel',
        () async {
      final coord = SharedInFlightCoordinator<String>();
      final gate = Completer<String>();
      CancelToken? observedTransport;

      final f = coord.run(
        key: 'k10',
        onCancel: () => 'disposed',
        operation: (t) {
          observedTransport = t;
          return gate.future;
        },
      );

      coord.dispose();
      expect(observedTransport!.isCancelled, isTrue);
      expect(coord.activeOperationCount, 0);

      final afterDispose = await coord.run(
        key: 'k10',
        onCancel: () => 'disposed',
        operation: (_) async => 'should_not_run',
      );
      expect(afterDispose, 'disposed');

      gate.complete('late');
      await f;
    });
  });
}
