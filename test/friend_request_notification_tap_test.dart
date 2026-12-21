import 'package:Miee/features/social/data/social_push_service.dart';
import 'package:Miee/features/social/domain/push_notification_payload.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PushNotificationPayload friend request parsing & routing', () {
    test(
        'parses canonical friend_request_received payload with requestId route',
        () {
      final parsed = PushNotificationPayload.tryFromMap({
        'notification_id': 'notif_1',
        'event_type': 'friend_request_received',
        'entity_id': 'req_42',
        'actor_id': 'user_a',
        'title': 'Asha sent you a friend request',
      });

      expect(parsed, isNotNull);
      expect(parsed!.eventType, 'friend_request_received');
      expect(parsed.entityId, 'req_42');
      expect(parsed.actorId, 'user_a');
      expect(parsed.deepLinkRoute, '/friends?tab=1&requestId=req_42');
    });

    test(
        'parses type=friend_request alias payload with request_id, sender_id, sender_name',
        () {
      final parsed = PushNotificationPayload.tryFromMap({
        'type': 'friend_request',
        'request_id': 'req_99',
        'sender_id': 'user_sender',
        'sender_name': 'Karthik',
      });

      expect(parsed, isNotNull);
      expect(parsed!.eventType, 'friend_request_received');
      expect(parsed.entityId, 'req_99');
      expect(parsed.actorId, 'user_sender');
      expect(parsed.title, 'Karthik sent you a friend request');
      expect(parsed.deepLinkRoute, '/friends?tab=1&requestId=req_99');
    });

    test('preserves room invitation routing unchanged (never auto-joins)', () {
      final parsed = PushNotificationPayload.tryFromMap({
        'notification_id': 'notif_r1',
        'event_type': 'room_invitation_received',
        'entity_id': 'inv_1',
        'actor_id': 'host_1',
      });

      expect(parsed, isNotNull);
      expect(parsed!.deepLinkRoute, '/friends?tab=2');
      expect(
        parsed.androidChannelId,
        PushNotificationPayload.channelRoomInvitations,
      );
    });
  });

  group('validateFriendRequestTap', () {
    test('returns openPending when recipient matches and status is pending',
        () {
      final res = validateFriendRequestTap(
        currentUserId: 'user_b',
        requestedId: 'req_1',
        requestRow: {
          'id': 'req_1',
          'sender_id': 'user_a',
          'recipient_id': 'user_b',
          'status': 'pending',
        },
      );

      expect(res.status, FriendRequestTapStatus.openPending);
      expect(res.shouldOpenPendingRequests, isTrue);
      expect(res.requestId, 'req_1');
    });

    test(
        'handles already accepted, already declined, cancelled, and missing requests',
        () {
      final accepted = validateFriendRequestTap(
        currentUserId: 'user_b',
        requestedId: 'req_1',
        requestRow: {'recipient_id': 'user_b', 'status': 'accepted'},
      );
      expect(accepted.status, FriendRequestTapStatus.alreadyAccepted);
      expect(accepted.shouldOpenPendingRequests, isFalse);

      final declined = validateFriendRequestTap(
        currentUserId: 'user_b',
        requestedId: 'req_1',
        requestRow: {'recipient_id': 'user_b', 'status': 'declined'},
      );
      expect(declined.status, FriendRequestTapStatus.alreadyDeclined);

      final cancelled = validateFriendRequestTap(
        currentUserId: 'user_b',
        requestedId: 'req_1',
        requestRow: {'recipient_id': 'user_b', 'status': 'cancelled'},
      );
      expect(cancelled.status, FriendRequestTapStatus.cancelled);

      final missing = validateFriendRequestTap(
        currentUserId: 'user_b',
        requestedId: 'req_1',
        requestRow: null,
      );
      expect(missing.status, FriendRequestTapStatus.notFound);
    });

    test('rejects wrong recipient and unauthenticated user', () {
      final wrong = validateFriendRequestTap(
        currentUserId: 'user_c',
        requestedId: 'req_1',
        requestRow: {'recipient_id': 'user_b', 'status': 'pending'},
      );
      expect(wrong.status, FriendRequestTapStatus.wrongRecipient);
      expect(wrong.shouldOpenPendingRequests, isFalse);

      final unauth = validateFriendRequestTap(
        currentUserId: null,
        requestedId: 'req_1',
        requestRow: {'recipient_id': 'user_b', 'status': 'pending'},
      );
      expect(unauth.status, FriendRequestTapStatus.unauthenticated);
      expect(unauth.shouldOpenPendingRequests, isFalse);
    });
  });

  group('SocialPushService.handleNotificationDataTap', () {
    test('routes friend request tap to callback and suppresses duplicate taps',
        () async {
      final calls = <String>[];
      final service = SocialPushService(
        onFriendRequestTap: (requestId, {senderId, notificationId}) async {
          calls.add('$requestId:$senderId:$notificationId');
        },
      );

      const data = {
        'notification_id': 'notif_10',
        'event_type': 'friend_request_received',
        'entity_id': 'req_10',
        'actor_id': 'sender_10',
      };

      await service.handleNotificationDataTap(data);
      // Duplicate tap (e.g. concurrent callback) must be ignored.
      await service.handleNotificationDataTap(data);

      expect(calls, ['req_10:sender_10:notif_10']);
    });

    test(
        'routes room invitation tap to room callback without affecting friend requests',
        () async {
      final roomCalls = <String>[];
      final friendCalls = <String>[];
      final service = SocialPushService(
        onRoomInvitationTap: (invId, {notificationId, title, actorId}) {
          roomCalls.add(invId);
        },
        onFriendRequestTap: (reqId, {senderId, notificationId}) async {
          friendCalls.add(reqId);
        },
      );

      await service.handleNotificationDataTap({
        'notification_id': 'n_room',
        'event_type': 'room_invitation_received',
        'entity_id': 'inv_99',
        'actor_id': 'host_1',
      });

      expect(roomCalls, ['inv_99']);
      expect(friendCalls, isEmpty);
    });
  });
}
