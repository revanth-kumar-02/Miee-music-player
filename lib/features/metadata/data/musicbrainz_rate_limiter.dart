import 'dart:async';

import 'package:flutter/foundation.dart';

/// Reserves globally spaced MusicBrainz request-start slots.
///
/// Reservation scheduling is serialized, but [action] runs independently after
/// its slot begins. Slow HTTP lifetimes therefore do not block later slots.
class MusicBrainzRateLimiter {
  static final MusicBrainzRateLimiter _instance =
      MusicBrainzRateLimiter._internal();

  factory MusicBrainzRateLimiter({Duration? minInterval}) {
    if (minInterval != null) {
      return MusicBrainzRateLimiter.withInterval(minInterval);
    }
    return _instance;
  }

  MusicBrainzRateLimiter._internal()
      : _minInterval = const Duration(milliseconds: 1050),
        _maxPendingRequests = 64,
        _now = DateTime.now,
        _sleep = Future<void>.delayed;

  @visibleForTesting
  MusicBrainzRateLimiter.withInterval(
    Duration interval, {
    int maxPendingRequests = 64,
    DateTime Function()? now,
    Future<void> Function(Duration)? sleep,
  })  : _minInterval = interval,
        _maxPendingRequests = maxPendingRequests,
        _now = now ?? DateTime.now,
        _sleep = sleep ?? Future<void>.delayed;

  final Duration _minInterval;
  final int _maxPendingRequests;
  final DateTime Function() _now;
  final Future<void> Function(Duration) _sleep;
  DateTime? _nextStartAt;
  Future<void> _reservationChain = Future<void>.value();
  int _pendingReservations = 0;

  /// Schedules [action] at a reserved start time, rejecting excessive backlog.
  Future<T> schedule<T>(
    Future<T> Function() action, {
    bool Function()? isCancelled,
    T Function()? onCancelled,
  }) {
    if (isCancelled != null && isCancelled() && onCancelled != null) {
      return Future<T>.value(onCancelled());
    }
    if (_pendingReservations >= _maxPendingRequests) {
      return Future<T>.error(
        StateError('MusicBrainz request queue is full'),
      );
    }
    _pendingReservations++;
    final result = Completer<T>();

    final reservation = _reservationChain.then((_) async {
      try {
        if (isCancelled != null && isCancelled()) {
          _pendingReservations--;
          if (!result.isCompleted && onCancelled != null) {
            result.complete(onCancelled());
          }
          return;
        }
        final now = _now();
        final startAt = _nextStartAt == null || _nextStartAt!.isBefore(now)
            ? now
            : _nextStartAt!;
        final wait = startAt.difference(now);
        if (wait > Duration.zero) await _sleep(wait);
        if (isCancelled != null && isCancelled()) {
          _pendingReservations--;
          if (!result.isCompleted && onCancelled != null) {
            result.complete(onCancelled());
          }
          return;
        }
        // Base the next slot on the actual start boundary. If the scheduler
        // wakes late, subsequent requests must not bunch up to catch up.
        _nextStartAt = _now().add(_minInterval);
        _pendingReservations--;

        // Invoke synchronously at the reserved start boundary, then detach
        // its lifetime from the reservation chain.
        unawaited(Future<T>.sync(action).then(
          result.complete,
          onError: result.completeError,
        ));
      } catch (error, stackTrace) {
        _pendingReservations--;
        if (!result.isCompleted) result.completeError(error, stackTrace);
        rethrow;
      }
    });

    // Keep reservation scheduling healthy after a scheduler error. The action
    // itself is deliberately not part of this chain.
    _reservationChain = reservation.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );

    return result.future;
  }

  @visibleForTesting
  int get pendingReservations => _pendingReservations;

  @visibleForTesting
  void reset() {
    _nextStartAt = null;
    _reservationChain = Future<void>.value();
    _pendingReservations = 0;
  }
}
