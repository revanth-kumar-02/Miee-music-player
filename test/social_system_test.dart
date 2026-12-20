import 'package:flutter_test/flutter_test.dart';
import 'package:Miee/features/social/domain/social_models.dart';

void main() {
  group('Social Models & Relationship State', () {
    test('maps RPC relationship states accurately including directionality', () {
      expect(
        FriendshipRelation.fromRpc(status: 'accepted', isIncoming: false),
        FriendshipRelation.accepted,
      );
      expect(
        FriendshipRelation.fromRpc(status: 'pending', isIncoming: true),
        FriendshipRelation.pendingIncoming,
      );
      expect(
        FriendshipRelation.fromRpc(status: 'pending', isIncoming: false),
        FriendshipRelation.pendingOutgoing,
      );
      expect(
        FriendshipRelation.fromRpc(status: 'none', isIncoming: false),
        FriendshipRelation.none,
      );
      expect(
        FriendshipRelation.fromRpc(status: null, isIncoming: false),
        FriendshipRelation.none,
      );
    });

    test('parses SocialUserResult safely without exposing email fields', () {
      final result = SocialUserResult.fromMap({
        'id': 'user-123',
        'display_name': 'Rev',
        'username': 'rev',
        'avatar_url': 'https://example.com/a.jpg',
        'relationship_status': 'pending',
        'request_id': 'req-1',
        'is_incoming': true,
      });

      expect(result.id, 'user-123');
      expect(result.displayName, 'Rev');
      expect(result.username, 'rev');
      expect(result.relation, FriendshipRelation.pendingIncoming);
      expect(result.requestId, 'req-1');

      final accepted = result.copyWith(
        relation: FriendshipRelation.accepted,
        clearRequestId: true,
      );
      expect(accepted.relation, FriendshipRelation.accepted);
      expect(accepted.requestId, isNull);
    });

    test('parses FriendSummary with defaults for missing optional fields', () {
      final friend = FriendSummary.fromMap({
        'friend_id': 'f-1',
        'display_name': 'Anirudh',
      });

      expect(friend.friendId, 'f-1');
      expect(friend.displayName, 'Anirudh');
      expect(friend.username, isNull);
      expect(friend.avatarUrl, '');
      expect(friend.shareListeningActivity, isTrue);
      expect(friend.friendsSince, isNull);
    });
  });

  group('Listening Activity Privacy & Stale Expiration', () {
    test('hides now_playing and recent_tracks when sharing_enabled is false', () {
      final activity = FriendActivity.fromMap({
        'sharing_enabled': false,
        'now_playing': {
          'track_id': 't1',
          'title': 'Secret Song',
          'artist': 'Artist',
          'is_playing': true,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        },
        'recent_tracks': [
          {
            'track_id': 't2',
            'title': 'Old Song',
            'artist': 'Artist',
            'played_at': DateTime.now().toUtc().toIso8601String(),
          }
        ],
      });

      expect(activity.sharingEnabled, isFalse);
      expect(activity.nowPlaying, isNull);
      expect(activity.recentTracks, isEmpty);
    });

    test('filters out stale currently-playing entries older than 10 minutes', () {
      final now = DateTime.utc(2026, 12, 20, 19, 30);
      final stale = now.subtract(const Duration(minutes: 11));
      final fresh = now.subtract(const Duration(minutes: 2));

      final staleActivity = FriendActivity.fromMap(
        {
          'sharing_enabled': true,
          'now_playing': {
            'track_id': 't1',
            'title': 'Stale Track',
            'artist': 'Composer',
            'is_playing': true,
            'updated_at': stale.toIso8601String(),
          },
          'recent_tracks': <Map<String, dynamic>>[],
        },
        now: now,
      );
      expect(staleActivity.sharingEnabled, isTrue);
      expect(staleActivity.nowPlaying, isNull);

      final freshActivity = FriendActivity.fromMap(
        {
          'sharing_enabled': true,
          'now_playing': {
            'track_id': 't2',
            'title': 'Live Track',
            'artist': 'Composer',
            'is_playing': true,
            'updated_at': fresh.toIso8601String(),
          },
          'recent_tracks': [
            {
              'track_id': 't3',
              'title': 'Prev Track',
              'artist': 'Composer',
              'played_at': stale.toIso8601String(),
            }
          ],
        },
        now: now,
      );
      expect(freshActivity.nowPlaying, isNotNull);
      expect(freshActivity.nowPlaying!.title, 'Live Track');
      expect(freshActivity.recentTracks.length, 1);
    });
  });

  group('Social Notifications & Relative Time', () {
    test('parses SocialNotificationItem and supports mark-read copyWith', () {
      final notif = SocialNotificationItem.fromMap({
        'id': 'n-1',
        'recipient_id': 'u-2',
        'actor_id': 'u-1',
        'event_type': 'room_invitation_received',
        'entity_id': 'inv-9',
        'title': 'Rev invited you to "Late Night Jam"',
        'body': 'Tap to join the listening room.',
        'is_read': false,
        'created_at': '2026-12-20T19:00:00Z',
      });

      expect(notif.eventType, 'room_invitation_received');
      expect(notif.entityId, 'inv-9');
      expect(notif.isRead, isFalse);

      final readNotif = notif.copyWith(isRead: true);
      expect(readNotif.isRead, isTrue);
      expect(readNotif.id, 'n-1');
    });

    test('formats relative social timestamps cleanly', () {
      final now = DateTime.utc(2026, 12, 20, 19, 30);
      expect(
        formatRelativeSocialTime(now.subtract(const Duration(seconds: 20)), now: now),
        'Just now',
      );
      expect(
        formatRelativeSocialTime(now.subtract(const Duration(minutes: 7)), now: now),
        '7m ago',
      );
      expect(
        formatRelativeSocialTime(now.subtract(const Duration(hours: 3)), now: now),
        '3h ago',
      );
      expect(
        formatRelativeSocialTime(now.subtract(const Duration(days: 2)), now: now),
        '2d ago',
      );
      expect(
        formatRelativeSocialTime(DateTime.utc(2026, 11, 1), now: now),
        '1/11/2026',
      );
    });
  });
}
