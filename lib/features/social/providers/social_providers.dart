import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../app/router/app_router.dart';
import '../../../core/audio/playback_state.dart';
import '../../../core/audio/providers.dart';
import '../../../core/sync/supabase_config.dart';
import '../../auth/providers/auth_providers.dart';
import '../data/social_push_service.dart';
import '../data/social_repository.dart';
import '../domain/push_notification_payload.dart';
import '../domain/social_models.dart';
import 'room_invitation_overlay_provider.dart';

final socialRepositoryProvider = Provider<SocialRepository>((ref) {
  return SocialRepository();
});

final socialPushServiceProvider = Provider<SocialPushService>((ref) {
  final router = ref.watch(appRouterProvider);
  final service = SocialPushService(
    router: router,
    onRoomInvitationTap: (invitationId, {notificationId, title, actorId}) {
      unawaited(
        ref.read(roomInvitationOverlayProvider.notifier).enqueueById(
              invitationId,
              notificationId: notificationId,
              fallbackTitle: title,
              fallbackActorId: actorId,
              fromUserTap: true,
            ),
      );
    },
    onFriendRequestTap: (requestId, {senderId, notificationId}) async {
      final repo = ref.read(socialRepositoryProvider);
      final currentUserId = repo.currentUserId;

      Map<String, dynamic>? row;
      try {
        row = await repo.getFriendRequestById(requestId);
      } catch (e) {
        final ctx = rootNavigatorKey.currentContext;
        if (ctx != null && ctx.mounted) {
          ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
            const SnackBar(
              content: Text('Could not verify this friend request. Please try again.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }

      final validation = validateFriendRequestTap(
        currentUserId: currentUserId,
        requestRow: row,
        requestedId: requestId,
      );

      // Refresh live social lists regardless of state so UI matches backend.
      ref.invalidate(friendRequestsProvider);
      ref.invalidate(friendsListProvider);
      ref.invalidate(socialNotificationsProvider);

      if (validation.shouldOpenPendingRequests) {
        await router.push<void>(
          '/friends?tab=1&requestId=${Uri.encodeQueryComponent(requestId)}',
        );
        return;
      }

      final msg = validation.message;
      if (msg != null && msg.isNotEmpty) {
        final ctx = rootNavigatorKey.currentContext;
        if (ctx != null && ctx.mounted) {
          ScaffoldMessenger.maybeOf(ctx)?.showSnackBar(
            SnackBar(
              content: Text(msg),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
      if (validation.status == FriendRequestTapStatus.alreadyAccepted) {
        await router.push<void>('/friends');
      }
    },
  );
  ref.onDispose(service.dispose);
  return service;
});

/// Accepted friends list for the currently authenticated user.
final friendsListProvider = FutureProvider<List<FriendSummary>>((ref) async {
  final authUser = ref.watch(currentAuthUserProvider);
  if (authUser == null) return const [];
  return ref.watch(socialRepositoryProvider).getAcceptedFriends();
});

/// Pending incoming and outgoing friend requests.
final friendRequestsProvider =
    FutureProvider<List<FriendRequestItem>>((ref) async {
  final authUser = ref.watch(currentAuthUserProvider);
  if (authUser == null) return const [];
  return ref.watch(socialRepositoryProvider).getPendingRequests();
});

/// Incoming pending friend request count badge.
final incomingFriendRequestCountProvider = Provider<int>((ref) {
  final reqs = ref.watch(friendRequestsProvider).valueOrNull ?? const [];
  return reqs.where((r) => r.isIncoming && r.status == 'pending').length;
});

/// Server-enforced listening activity for a single accepted friend.
final friendActivityProvider =
    FutureProvider.family<FriendActivity, String>((ref, friendId) async {
  final authUser = ref.watch(currentAuthUserProvider);
  if (authUser == null) {
    return const FriendActivity(sharingEnabled: false);
  }
  return ref.watch(socialRepositoryProvider).getFriendActivity(friendId);
});

/// Listening activity privacy toggle persisted on Supabase `profiles`.
final shareListeningActivityProvider =
    StateNotifierProvider<ShareListeningActivityNotifier, bool>((ref) {
  final authUser = ref.watch(currentAuthUserProvider);
  final repo = ref.watch(socialRepositoryProvider);
  return ShareListeningActivityNotifier(repo: repo, userId: authUser?.uid);
});

class ShareListeningActivityNotifier extends StateNotifier<bool> {
  final SocialRepository _repo;
  final String? _userId;

  ShareListeningActivityNotifier({
    required SocialRepository repo,
    required String? userId,
  })  : _repo = repo,
        _userId = userId,
        super(true) {
    _load();
  }

  Future<void> _load() async {
    if (_userId == null) return;
    final val = await _repo.getShareListeningActivity();
    if (mounted) state = val;
  }

  Future<void> setEnabled(bool enabled) async {
    final prev = state;
    state = enabled;
    try {
      await _repo.setShareListeningActivity(enabled);
    } catch (_) {
      if (mounted) state = prev;
      rethrow;
    }
  }
}

/// Real persisted social notifications inbox for the current user.
final socialNotificationsProvider =
    FutureProvider<List<SocialNotificationItem>>((ref) async {
  final authUser = ref.watch(currentAuthUserProvider);
  if (authUser == null) return const [];
  return ref.watch(socialRepositoryProvider).getNotifications();
});

final unreadSocialNotificationsCountProvider = Provider<int>((ref) {
  final items = ref.watch(socialNotificationsProvider).valueOrNull ?? const [];
  return items.where((n) => !n.isRead).length;
});

/// Realtime subscription coordinator that keeps friends, requests, and
/// notifications fresh while cleaning up cleanly on sign-out / account switch.
final socialRealtimeProvider = Provider<void>((ref) {
  final authUser = ref.watch(currentAuthUserProvider);
  if (authUser == null ||
      !SupabaseConfig.hasActiveSupabase ||
      !SupabaseConfig.isInitialized) {
    return;
  }

  final client = Supabase.instance.client;
  final uid = authUser.uid;
  final channel = client.channel('miee_social_$uid');

  // Bind the current Android FCM token whenever an authenticated session starts
  // or switches accounts.
  unawaited(ref.read(socialPushServiceProvider).syncFcmToken());

  channel
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'friend_requests',
        callback: (_) {
          ref.invalidate(friendRequestsProvider);
          ref.invalidate(friendsListProvider);
        },
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'friendships',
        callback: (_) {
          ref.invalidate(friendsListProvider);
        },
      )
      .onPostgresChanges(
        event: PostgresChangeEvent.all,
        schema: 'public',
        table: 'social_notifications',
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: 'recipient_id',
          value: uid,
        ),
        callback: (payload) {
          ref.invalidate(socialNotificationsProvider);
          if (payload.eventType == PostgresChangeEvent.insert) {
            final parsed = PushNotificationPayload.tryFromMap(
              Map<String, dynamic>.from(payload.newRecord),
            );
            if (parsed != null) {
              if (parsed.eventType == 'room_invitation_received' &&
                  parsed.entityId.isNotEmpty) {
                unawaited(
                  ref.read(roomInvitationOverlayProvider.notifier).enqueueById(
                        parsed.entityId,
                        notificationId: parsed.notificationId,
                        fallbackTitle: parsed.title,
                        fallbackActorId: parsed.actorId,
                      ),
                );
              }
              unawaited(
                ref
                    .read(socialPushServiceProvider)
                    .showForegroundNotification(parsed),
              );
            }
          }
        },
      )
      .subscribe();

  ref.onDispose(() {
    client.removeChannel(channel);
  });
});

/// Publishes real player state changes to `social_now_playing` and
/// `social_recent_tracks` while honoring `shareListeningActivityProvider`.
final socialPlaybackPublisherProvider = Provider<void>((ref) {
  final authUser = ref.watch(currentAuthUserProvider);
  if (authUser == null) return;

  final repo = ref.watch(socialRepositoryProvider);
  String? lastTrackId;
  bool lastIsPlaying = false;

  ref.listen<PlaybackState>(playerControllerProvider, (prev, next) {
    final sharing = ref.read(shareListeningActivityProvider);
    final track = next.currentTrack;
    final isPlaying = next.status == PlaybackStatus.playing;
    final isStopped = next.status == PlaybackStatus.idle ||
        next.status == PlaybackStatus.completed ||
        track == null;

    if (!sharing || isStopped) {
      if (lastTrackId != null || lastIsPlaying) {
        lastTrackId = null;
        lastIsPlaying = false;
        unawaited(
          repo.publishPlaybackActivity(
            trackId: '',
            title: '',
            artist: '',
            imageUrl: '',
            isPlaying: false,
          ),
        );
      }
      return;
    }

    final trackChanged = track.id != lastTrackId;
    final playStateChanged = isPlaying != lastIsPlaying;
    if (!trackChanged && !playStateChanged) return;

    lastTrackId = track.id;
    lastIsPlaying = isPlaying;

    unawaited(
      repo.publishPlaybackActivity(
        trackId: track.id,
        title: track.title,
        artist: track.artist,
        imageUrl: track.imageUrl,
        isPlaying: isPlaying,
        recordRecent: trackChanged && isPlaying,
      ),
    );
  });
});
