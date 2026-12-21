import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/social/domain/push_notification_payload.dart';

void main() {
  group('PushNotificationPayload parsing & deep-link routing', () {
    test('friend_request_received routes to Requests tab on social channel', () {
      final p = PushNotificationPayload.tryFromMap({
        'notification_id': 'n-101',
        'event_type': 'friend_request_received',
        'actor_id': 'user-a',
        'entity_id': 'req-55',
        'title': 'Rev sent you a friend request',
        'body': 'Tap to respond.',
      });

      expect(p, isNotNull);
      expect(p!.androidChannelId, PushNotificationPayload.channelSocialRequests);
      expect(p.deepLinkRoute, '/friends?tab=1&requestId=req-55');
    });

    test('friend_request_accepted routes to acceptor friend profile', () {
      final p = PushNotificationPayload.tryFromMap({
        'notification_id': 'n-102',
        'event_type': 'friend_request_accepted',
        'actor_id': 'user-b',
        'entity_id': 'user-b',
        'title': 'Anirudh accepted your friend request',
      });

      expect(p, isNotNull);
      expect(p!.androidChannelId, PushNotificationPayload.channelSocialRequests);
      expect(p.deepLinkRoute, '/friends/user-b');
    });

    test('room_invitation_received routes to Inbox (never auto-joins room)', () {
      final p = PushNotificationPayload.tryFromMap({
        'notification_id': 'n-103',
        'event_type': 'room_invitation_received',
        'actor_id': 'host-1',
        'entity_id': 'inv-77',
        'title': 'Rev invited you to "Late Night Jam"',
        'body': 'Tap to join the listening room.',
      });

      expect(p, isNotNull);
      expect(p!.androidChannelId, PushNotificationPayload.channelRoomInvitations);
      // Recipient must explicitly accept/decline — never auto-join!
      expect(p.deepLinkRoute, '/friends?tab=2');
      expect(p.deepLinkRoute.contains('/rooms/'), isFalse);
    });

    test('rejects unknown event types and missing notification IDs', () {
      expect(
        PushNotificationPayload.tryFromMap({
          'event_type': 'friend_request_received',
        }),
        isNull,
      );
      expect(
        PushNotificationPayload.tryFromMap({
          'notification_id': 'n-200',
          'event_type': 'unknown_event',
        }),
        isNull,
      );
    });

    test('sanitizeSocialNotificationRoute blocks non-friends or external routes', () {
      expect(sanitizeSocialNotificationRoute('/friends?tab=1'), '/friends?tab=1');
      expect(sanitizeSocialNotificationRoute('/friends/abc-123'), '/friends/abc-123');
      expect(sanitizeSocialNotificationRoute('/rooms/active'), isNull);
      expect(sanitizeSocialNotificationRoute('https://evil.example/'), isNull);
      expect(sanitizeSocialNotificationRoute(''), isNull);
      expect(sanitizeSocialNotificationRoute(null), isNull);
    });
  });
}
