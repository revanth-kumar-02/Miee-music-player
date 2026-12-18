import 'dart:async';
import 'package:dio/dio.dart';

/// Represents an active shared in-flight operation keyed by [key].
class _SharedOperationEntry<T> {
  final String key;
  final CancelToken transportToken = CancelToken();
  final Map<Object, CancelToken?> activeSubscribers = <Object, CancelToken?>{};
  final List<void Function()> onAllCancelledCallbacks = <void Function()>[];
  late final Future<T> future;
  bool completed = false;
  bool superseded = false;
  bool disposed = false;
  bool allCancelledFired = false;

  _SharedOperationEntry(this.key);

  bool get hasUncancelledSubscriber =>
      activeSubscribers.values.any((t) => t == null || !t.isCancelled);

  bool get canJoin =>
      !superseded &&
      !disposed &&
      !completed &&
      !transportToken.isCancelled &&
      hasUncancelledSubscriber;

  void fireAllCancelledOnce() {
    if (allCancelledFired) return;
    allCancelledFired = true;
    for (final cb in onAllCancelledCallbacks) {
      cb();
    }
  }
}

/// Coordinates shared in-flight async operations with subscriber-isolated
/// cancellation, identity-guarded cleanup, and shared cache ownership.
class SharedInFlightCoordinator<T> {
  final Map<String, _SharedOperationEntry<T>> _entries = {};
  bool _disposed = false;

  /// Number of currently active shared operations (for diagnostics/testing).
  int get activeOperationCount => _entries.length;

  /// Active subscriber count for [key] (0 if not in-flight).
  int subscriberCountFor(String key) =>
      _entries[key]?.activeSubscribers.length ?? 0;

  /// Whether [key] currently has a joinable in-flight operation.
  bool hasActiveOperation(String key) => _entries[key]?.canJoin ?? false;

  /// Subscribes to or initiates a shared operation for [key].
  ///
  /// - If [cancelToken] is already cancelled before subscribing, [onCancel] is
  ///   returned immediately without touching [_entries].
  /// - If [forceRefresh] is true or an existing entry cannot be joined, any
  ///   prior entry for [key] is marked superseded and replaced.
  /// - [onSuccess] runs once on the shared operation when [operation] resolves
  ///   if at least one subscriber remains active and the operation was neither
  ///   cancelled nor superseded.
  /// - [timeout] bounds only this subscriber's wait (never cancelling the shared
  ///   transport while other subscribers remain active).
  Future<T> run({
    required String key,
    required Future<T> Function(CancelToken transportToken) operation,
    required T Function() onCancel,
    CancelToken? cancelToken,
    bool forceRefresh = false,
    Duration? timeout,
    void Function(T result)? onSuccess,
    void Function()? onAllCancelled,
  }) async {
    if (_disposed || (cancelToken?.isCancelled ?? false)) {
      return onCancel();
    }

    final existing = _entries[key];
    late final _SharedOperationEntry<T> entry;

    if (!forceRefresh && existing != null && existing.canJoin) {
      entry = existing;
    } else {
      if (existing != null) {
        existing.superseded = true;
      }
      entry = _SharedOperationEntry<T>(key);
      // Register subscriber BEFORE starting operation so synchronous throws or
      // immediate completion always see an active subscriber and identity match.
      final initiatorHandle = Object();
      entry.activeSubscribers[initiatorHandle] = cancelToken;
      if (onAllCancelled != null) {
        entry.onAllCancelledCallbacks.add(onAllCancelled);
      }
      _entries[key] = entry;

      entry.future = Future<T>.sync(() => operation(entry.transportToken)).then(
        (value) {
          entry.completed = true;
          if (!entry.transportToken.isCancelled &&
              !entry.superseded &&
              !entry.disposed &&
              entry.hasUncancelledSubscriber) {
            onSuccess?.call(value);
          }
          return value;
        },
        onError: (Object error, StackTrace st) {
          entry.completed = true;
          Error.throwWithStackTrace(error, st);
        },
      ).whenComplete(() {
        if (identical(_entries[key], entry)) {
          _entries.remove(key);
        }
      });

      return _awaitAsSubscriber(
        entry: entry,
        subscriberHandle: initiatorHandle,
        cancelToken: cancelToken,
        timeout: timeout,
        onCancel: onCancel,
      );
    }

    final joinerHandle = Object();
    entry.activeSubscribers[joinerHandle] = cancelToken;
    if (onAllCancelled != null) {
      entry.onAllCancelledCallbacks.add(onAllCancelled);
    }
    return _awaitAsSubscriber(
      entry: entry,
      subscriberHandle: joinerHandle,
      cancelToken: cancelToken,
      timeout: timeout,
      onCancel: onCancel,
    );
  }

  Future<T> _awaitAsSubscriber({
    required _SharedOperationEntry<T> entry,
    required Object subscriberHandle,
    required CancelToken? cancelToken,
    required Duration? timeout,
    required T Function() onCancel,
  }) async {
    var unsubscribed = false;
    void unsubscribe({bool cancelTransportIfEmpty = true}) {
      if (unsubscribed) return;
      unsubscribed = true;
      if (!entry.activeSubscribers.containsKey(subscriberHandle)) return;
      entry.activeSubscribers.remove(subscriberHandle);
      if (cancelTransportIfEmpty &&
          !entry.hasUncancelledSubscriber &&
          !entry.completed &&
          !entry.transportToken.isCancelled) {
        entry.transportToken.cancel('All shared subscribers cancelled');
        entry.fireAllCancelledOnce();
      }
    }

    final cancelRace = Completer<T>();
    if (cancelToken != null) {
      if (cancelToken.isCancelled) {
        unsubscribe();
        return onCancel();
      }
      unawaited(cancelToken.whenCancel.then((_) {
        unsubscribe();
        if (!cancelRace.isCompleted) {
          try {
            cancelRace.complete(onCancel());
          } catch (error, st) {
            cancelRace.completeError(error, st);
          }
        }
      }));
    }

    // Prevent unhandled async error on entry.future if this subscriber exits
    // early due to cancellation or timeout while entry.future later rejects.
    final guardedFuture = entry.future.then<T>(
      (v) => v,
      onError: (Object error, StackTrace st) {
        if (unsubscribed || (cancelToken?.isCancelled ?? false)) {
          return onCancel();
        }
        Error.throwWithStackTrace(error, st);
      },
    );

    try {
      final Future<T> raced = (cancelToken != null)
          ? Future.any<T>(<Future<T>>[guardedFuture, cancelRace.future])
          : guardedFuture;

      if (timeout != null) {
        return await raced.timeout(
          timeout,
          onTimeout: () {
            unsubscribe();
            return onCancel();
          },
        );
      }
      return await raced;
    } finally {
      // Normal completion or error: remove subscriber without cancelling
      // transport unless the subscriber itself cancelled/timed out above.
      unsubscribe(cancelTransportIfEmpty: false);
    }
  }

  /// Marks any in-flight entry for [key] as superseded and removes it from
  /// future joins. If [cancelTransport] is true, cancels its internal token.
  void invalidate(String key, {bool cancelTransport = false}) {
    final entry = _entries.remove(key);
    if (entry == null) return;
    entry.superseded = true;
    if (cancelTransport &&
        !entry.completed &&
        !entry.transportToken.isCancelled) {
      entry.transportToken.cancel('Shared operation invalidated');
    }
  }

  /// Invalidates all active entries and optionally cancels their transports.
  void invalidateAll({bool cancelTransports = true}) {
    final snapshot = _entries.values.toList(growable: false);
    _entries.clear();
    for (final entry in snapshot) {
      entry.superseded = true;
      entry.disposed = true;
      if (cancelTransports &&
          !entry.completed &&
          !entry.transportToken.isCancelled) {
        entry.transportToken.cancel('SharedInFlightCoordinator disposed');
      }
    }
  }

  /// Disposes the coordinator, cancelling all active shared transports.
  void dispose() {
    _disposed = true;
    invalidateAll(cancelTransports: true);
  }
}
