import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../rooms/providers/room_providers.dart';
import '../data/social_repository.dart';
import '../domain/room_invitation_overlay_model.dart';
import '../domain/social_models.dart';
import 'social_providers.dart';

/// Immutable UI state for Miee's global in-app Room Invitation overlay.
class RoomInvitationOverlayState {
  final RoomInvitationDetails? current;
  final List<RoomInvitationDetails> queue;
  final Set<String> seenIds;
  final Set<String> dismissedIds;
  final bool isJoining;
  final bool isDeclining;
  final String? errorMessage;

  const RoomInvitationOverlayState({
    this.current,
    this.queue = const [],
    this.seenIds = const {},
    this.dismissedIds = const {},
    this.isJoining = false,
    this.isDeclining = false,
    this.errorMessage,
  });

  bool get isBusy => isJoining || isDeclining;

  RoomInvitationOverlayState copyWith({
    RoomInvitationDetails? current,
    bool clearCurrent = false,
    List<RoomInvitationDetails>? queue,
    Set<String>? seenIds,
    Set<String>? dismissedIds,
    bool? isJoining,
    bool? isDeclining,
    String? errorMessage,
    bool clearError = false,
  }) {
    return RoomInvitationOverlayState(
      current: clearCurrent ? null : (current ?? this.current),
      queue: queue ?? this.queue,
      seenIds: seenIds ?? this.seenIds,
      dismissedIds: dismissedIds ?? this.dismissedIds,
      isJoining: isJoining ?? this.isJoining,
      isDeclining: isDeclining ?? this.isDeclining,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }
}

/// Manages foreground room invitation queueing, deduplication, dismissal,
/// and reuse of the existing `SocialRepository` + `RoomController` flows.
class RoomInvitationOverlayNotifier
    extends StateNotifier<RoomInvitationOverlayState> {
  final SocialRepository _socialRepo;
  final Future<String?> Function(String joinCode) _joinRoomByCode;
  final DateTime Function() _now;
  final Set<String> _inFlightLookups = <String>{};

  RoomInvitationOverlayNotifier({
    required SocialRepository socialRepo,
    required Future<String?> Function(String joinCode) joinRoomByCode,
    DateTime Function()? now,
  })  : _socialRepo = socialRepo,
        _joinRoomByCode = joinRoomByCode,
        _now = now ?? (() => DateTime.now().toUtc()),
        super(const RoomInvitationOverlayState());

  bool _isAlreadyTracked(String invitationId) {
    if (state.current?.invitationId == invitationId) return true;
    if (state.queue.any((i) => i.invitationId == invitationId)) return true;
    if (state.seenIds.contains(invitationId)) return true;
    if (state.dismissedIds.contains(invitationId)) return true;
    return false;
  }

  /// Resolves an incoming realtime or notification-tap invitation by ID.
  ///
  /// When [fromUserTap] is `false`, non-actionable (expired/ended/declined)
  /// or previously dismissed invitations are silently ignored.
  /// When [fromUserTap] is `true`, non-actionable invitations are still shown
  /// once with a clear reason so the user understands why they cannot join.
  Future<void> enqueueById(
    String invitationId, {
    String? notificationId,
    String? fallbackTitle,
    String? fallbackActorId,
    bool fromUserTap = false,
  }) async {
    final trimmed = invitationId.trim();
    if (trimmed.isEmpty) return;

    if (!fromUserTap && _isAlreadyTracked(trimmed)) return;
    if (fromUserTap &&
        (state.current?.invitationId == trimmed ||
            state.queue.any((i) => i.invitationId == trimmed))) {
      return;
    }
    if (!_inFlightLookups.add(trimmed)) return;

    try {
      final details = await _socialRepo.getRoomInvitationDetails(
        trimmed,
        notificationId: notificationId,
        fallbackTitle: fallbackTitle,
        fallbackActorId: fallbackActorId,
      );
      if (!mounted) return;
      if (details == null) {
        if (fromUserTap) {
          final parsed =
              RoomInvitationDetails.parseTitleFallback(fallbackTitle);
          enqueueDirect(
            RoomInvitationDetails(
              invitationId: trimmed,
              notificationId: notificationId,
              roomId: '',
              hostId: fallbackActorId ?? '',
              hostDisplayName: parsed.hostName,
              roomName: parsed.roomName,
              roomStatus: 'ended',
              status: 'expired',
            ),
            fromUserTap: true,
          );
        }
        return;
      }
      enqueueDirect(details, fromUserTap: fromUserTap);
    } catch (e) {
      debugPrint('[RoomInviteOverlay] Lookup skipped for $trimmed: $e');
    } finally {
      _inFlightLookups.remove(trimmed);
    }
  }

  /// Convenience wrapper for `room_invitation_received` notification items.
  Future<void> enqueueFromNotification(
    SocialNotificationItem item, {
    bool fromUserTap = false,
  }) {
    if (item.eventType != 'room_invitation_received') return Future.value();
    return enqueueById(
      item.entityId,
      notificationId: item.id,
      fallbackTitle: item.title,
      fallbackActorId: item.actorId,
      fromUserTap: fromUserTap,
    );
  }

  /// Enqueues an already-resolved invitation without creating duplicate or
  /// overlapping dialogs.
  void enqueueDirect(
    RoomInvitationDetails details, {
    bool fromUserTap = false,
  }) {
    final id = details.invitationId.trim();
    if (id.isEmpty) return;

    if (!fromUserTap && _isAlreadyTracked(id)) return;
    if (fromUserTap &&
        (state.current?.invitationId == id ||
            state.queue.any((i) => i.invitationId == id))) {
      return;
    }

    if (!fromUserTap && !details.isActionableAt(_now())) {
      state = state.copyWith(seenIds: {...state.seenIds, id});
      return;
    }

    final nextSeen = {...state.seenIds, id};
    if (state.current == null) {
      state = state.copyWith(
        current: details,
        seenIds: nextSeen,
        clearError: true,
      );
    } else {
      state = state.copyWith(
        queue: [...state.queue, details],
        seenIds: nextSeen,
      );
    }
  }

  void _advanceQueue({bool markDismissed = false}) {
    final finishedId = state.current?.invitationId;
    final nextDismissed = markDismissed && finishedId != null
        ? {...state.dismissedIds, finishedId}
        : state.dismissedIds;

    if (state.queue.isEmpty) {
      state = state.copyWith(
        clearCurrent: true,
        queue: const [],
        dismissedIds: nextDismissed,
        isJoining: false,
        isDeclining: false,
        clearError: true,
      );
      return;
    }

    final next = state.queue.first;
    final rest = state.queue.sublist(1);
    state = state.copyWith(
      current: next,
      queue: rest,
      dismissedIds: nextDismissed,
      isJoining: false,
      isDeclining: false,
      clearError: true,
    );
  }

  /// Visually dismisses the overlay WITHOUT declining the invitation server-side.
  /// The dismissed invitation ID will not pop up again automatically.
  void dismissCurrent() {
    if (state.current == null || state.isBusy) return;
    _advanceQueue(markDismissed: true);
  }

  /// Validates and accepts the current invitation via existing backend flows.
  /// Returns `true` when the user joined successfully and navigation should open `/rooms/active`.
  Future<bool> joinCurrent() async {
    final current = state.current;
    if (current == null || state.isBusy) return false;

    final reason = current.unavailableReasonAt(_now());
    if (reason != null) {
      state = state.copyWith(errorMessage: reason);
      return false;
    }

    state = state.copyWith(isJoining: true, clearError: true);
    try {
      final res = await _socialRepo.respondRoomInvitation(
        invitationId: current.invitationId,
        action: 'accept',
      );
      final notifId = current.notificationId;
      if (notifId != null && notifId.isNotEmpty) {
        unawaited(_socialRepo.markNotificationRead(notifId));
      }

      final joinCode = res['join_code']?.toString();
      if (joinCode == null || joinCode.isEmpty) {
        throw Exception('This room is no longer available.');
      }

      final joinedRoomId = await _joinRoomByCode(joinCode);
      if (joinedRoomId == null || joinedRoomId.isEmpty) {
        throw Exception('Could not join the room. Please try again.');
      }

      if (!mounted) return true;
      _advanceQueue(markDismissed: true);
      return true;
    } catch (e) {
      if (!mounted) return false;
      final cleaned = e.toString().replaceFirst('Exception: ', '');
      state = state.copyWith(
        isJoining: false,
        errorMessage: cleaned,
      );
      return false;
    }
  }

  /// Declines the current invitation via existing backend flow and advances queue.
  Future<bool> declineCurrent() async {
    final current = state.current;
    if (current == null || state.isBusy) return false;

    state = state.copyWith(isDeclining: true, clearError: true);
    try {
      await _socialRepo.respondRoomInvitation(
        invitationId: current.invitationId,
        action: 'decline',
      );
      final notifId = current.notificationId;
      if (notifId != null && notifId.isNotEmpty) {
        unawaited(_socialRepo.markNotificationRead(notifId));
      }
      if (!mounted) return true;
      _advanceQueue(markDismissed: true);
      return true;
    } catch (e) {
      if (!mounted) return false;
      final cleaned = e.toString().replaceFirst('Exception: ', '');
      state = state.copyWith(
        isDeclining: false,
        errorMessage: cleaned,
      );
      return false;
    }
  }
}

final roomInvitationOverlayProvider = StateNotifierProvider<
    RoomInvitationOverlayNotifier, RoomInvitationOverlayState>((ref) {
  final socialRepo = ref.watch(socialRepositoryProvider);
  return RoomInvitationOverlayNotifier(
    socialRepo: socialRepo,
    joinRoomByCode: (joinCode) async {
      await ref.read(roomControllerProvider.notifier).joinRoom(joinCode);
      return ref.read(roomControllerProvider).activeRoom?.id;
    },
  );
});
