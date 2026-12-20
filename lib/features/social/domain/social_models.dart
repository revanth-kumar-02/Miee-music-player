/// Relationship state between the current authenticated user and another user.
enum FriendshipRelation {
  none,
  pendingIncoming,
  pendingOutgoing,
  accepted;

  static FriendshipRelation fromRpc({
    required String? status,
    required bool isIncoming,
  }) {
    switch (status) {
      case 'accepted':
        return FriendshipRelation.accepted;
      case 'pending':
        return isIncoming
            ? FriendshipRelation.pendingIncoming
            : FriendshipRelation.pendingOutgoing;
      default:
        return FriendshipRelation.none;
    }
  }
}

/// Safe public user representation returned by `search_miee_users`.
/// Never contains email addresses or private account settings.
class SocialUserResult {
  final String id;
  final String displayName;
  final String? username;
  final String avatarUrl;
  final FriendshipRelation relation;
  final String? requestId;

  const SocialUserResult({
    required this.id,
    required this.displayName,
    this.username,
    this.avatarUrl = '',
    this.relation = FriendshipRelation.none,
    this.requestId,
  });

  factory SocialUserResult.fromMap(Map<String, dynamic> map) {
    return SocialUserResult(
      id: (map['id'] ?? '').toString(),
      displayName: (map['display_name'] ?? 'Miee Listener').toString(),
      username: map['username']?.toString(),
      avatarUrl: (map['avatar_url'] ?? '').toString(),
      relation: FriendshipRelation.fromRpc(
        status: map['relationship_status']?.toString(),
        isIncoming: map['is_incoming'] as bool? ?? false,
      ),
      requestId: map['request_id']?.toString(),
    );
  }

  SocialUserResult copyWith({
    FriendshipRelation? relation,
    String? requestId,
    bool clearRequestId = false,
  }) {
    return SocialUserResult(
      id: id,
      displayName: displayName,
      username: username,
      avatarUrl: avatarUrl,
      relation: relation ?? this.relation,
      requestId: clearRequestId ? null : (requestId ?? this.requestId),
    );
  }
}

/// Accepted friend record returned by `get_accepted_friends`.
class FriendSummary {
  final String friendId;
  final String displayName;
  final String? username;
  final String avatarUrl;
  final bool shareListeningActivity;
  final DateTime? friendsSince;

  const FriendSummary({
    required this.friendId,
    required this.displayName,
    this.username,
    this.avatarUrl = '',
    this.shareListeningActivity = true,
    this.friendsSince,
  });

  factory FriendSummary.fromMap(Map<String, dynamic> map) {
    return FriendSummary(
      friendId: (map['friend_id'] ?? '').toString(),
      displayName: (map['display_name'] ?? 'Miee Listener').toString(),
      username: map['username']?.toString(),
      avatarUrl: (map['avatar_url'] ?? '').toString(),
      shareListeningActivity: map['share_listening_activity'] as bool? ?? true,
      friendsSince: map['friends_since'] != null
          ? DateTime.tryParse(map['friends_since'].toString())
          : null,
    );
  }
}

/// Incoming or outgoing friend request.
class FriendRequestItem {
  final String id;
  final String senderId;
  final String recipientId;
  final String otherUserId;
  final String otherDisplayName;
  final String? otherUsername;
  final String otherAvatarUrl;
  final String status; // pending | accepted | declined | cancelled
  final bool isIncoming;
  final DateTime createdAt;

  const FriendRequestItem({
    required this.id,
    required this.senderId,
    required this.recipientId,
    required this.otherUserId,
    required this.otherDisplayName,
    this.otherUsername,
    this.otherAvatarUrl = '',
    required this.status,
    required this.isIncoming,
    required this.createdAt,
  });
}

/// Currently playing social snapshot (strictly separate from private history).
class SocialNowPlaying {
  final String trackId;
  final String title;
  final String artist;
  final String imageUrl;
  final bool isPlaying;
  final DateTime updatedAt;

  const SocialNowPlaying({
    required this.trackId,
    required this.title,
    required this.artist,
    this.imageUrl = '',
    required this.isPlaying,
    required this.updatedAt,
  });

  static const Duration staleThreshold = Duration(minutes: 10);

  bool isStaleAt(DateTime now) {
    return now.toUtc().difference(updatedAt.toUtc()) > staleThreshold;
  }

  factory SocialNowPlaying.fromMap(Map<String, dynamic> map) {
    return SocialNowPlaying(
      trackId: (map['track_id'] ?? '').toString(),
      title: (map['title'] ?? 'Unknown').toString(),
      artist: (map['artist'] ?? 'Unknown').toString(),
      imageUrl: (map['image_url'] ?? '').toString(),
      isPlaying: map['is_playing'] as bool? ?? false,
      updatedAt: map['updated_at'] != null
          ? (DateTime.tryParse(map['updated_at'].toString())?.toUtc() ??
              DateTime.now().toUtc())
          : DateTime.now().toUtc(),
    );
  }
}

/// Single recent track item visible to accepted friends when sharing is enabled.
class SocialRecentTrack {
  final String trackId;
  final String title;
  final String artist;
  final String imageUrl;
  final DateTime playedAt;

  const SocialRecentTrack({
    required this.trackId,
    required this.title,
    required this.artist,
    this.imageUrl = '',
    required this.playedAt,
  });

  factory SocialRecentTrack.fromMap(Map<String, dynamic> map) {
    return SocialRecentTrack(
      trackId: (map['track_id'] ?? '').toString(),
      title: (map['title'] ?? 'Unknown').toString(),
      artist: (map['artist'] ?? 'Unknown').toString(),
      imageUrl: (map['image_url'] ?? '').toString(),
      playedAt: map['played_at'] != null
          ? (DateTime.tryParse(map['played_at'].toString())?.toUtc() ??
              DateTime.now().toUtc())
          : DateTime.now().toUtc(),
    );
  }
}

/// Combined server-enforced friend listening activity payload.
class FriendActivity {
  final bool sharingEnabled;
  final SocialNowPlaying? nowPlaying;
  final List<SocialRecentTrack> recentTracks;

  const FriendActivity({
    required this.sharingEnabled,
    this.nowPlaying,
    this.recentTracks = const [],
  });

  factory FriendActivity.fromMap(Map<String, dynamic> map, {DateTime? now}) {
    final sharing = map['sharing_enabled'] as bool? ?? false;
    if (!sharing) {
      return const FriendActivity(sharingEnabled: false);
    }

    SocialNowPlaying? np;
    final rawNow = map['now_playing'];
    if (rawNow is Map) {
      final parsed = SocialNowPlaying.fromMap(Map<String, dynamic>.from(rawNow));
      if (!parsed.isStaleAt(now ?? DateTime.now().toUtc())) {
        np = parsed;
      }
    }

    final rawRecent = map['recent_tracks'];
    final recent = <SocialRecentTrack>[];
    if (rawRecent is List) {
      for (final item in rawRecent) {
        if (item is Map) {
          recent.add(SocialRecentTrack.fromMap(Map<String, dynamic>.from(item)));
        }
      }
    }

    return FriendActivity(
      sharingEnabled: true,
      nowPlaying: np,
      recentTracks: recent,
    );
  }
}

/// Persisted social notification item delivered to a single recipient.
class SocialNotificationItem {
  final String id;
  final String recipientId;
  final String actorId;
  final String eventType; // friend_request_received | friend_request_accepted | room_invitation_received
  final String entityId;
  final String title;
  final String body;
  final bool isRead;
  final DateTime createdAt;

  const SocialNotificationItem({
    required this.id,
    required this.recipientId,
    required this.actorId,
    required this.eventType,
    required this.entityId,
    required this.title,
    this.body = '',
    this.isRead = false,
    required this.createdAt,
  });

  factory SocialNotificationItem.fromMap(Map<String, dynamic> map) {
    return SocialNotificationItem(
      id: (map['id'] ?? '').toString(),
      recipientId: (map['recipient_id'] ?? '').toString(),
      actorId: (map['actor_id'] ?? '').toString(),
      eventType: (map['event_type'] ?? '').toString(),
      entityId: (map['entity_id'] ?? '').toString(),
      title: (map['title'] ?? '').toString(),
      body: (map['body'] ?? '').toString(),
      isRead: map['is_read'] as bool? ?? false,
      createdAt: map['created_at'] != null
          ? (DateTime.tryParse(map['created_at'].toString())?.toUtc() ??
              DateTime.now().toUtc())
          : DateTime.now().toUtc(),
    );
  }

  SocialNotificationItem copyWith({bool? isRead}) {
    return SocialNotificationItem(
      id: id,
      recipientId: recipientId,
      actorId: actorId,
      eventType: eventType,
      entityId: entityId,
      title: title,
      body: body,
      isRead: isRead ?? this.isRead,
      createdAt: createdAt,
    );
  }
}

/// Pure formatting helper for approximate relative play times shown to friends.
String formatRelativeSocialTime(DateTime utcTimestamp, {DateTime? now}) {
  final diff = (now ?? DateTime.now().toUtc()).toUtc().difference(utcTimestamp.toUtc());
  if (diff.inSeconds < 60) return 'Just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${utcTimestamp.day}/${utcTimestamp.month}/${utcTimestamp.year}';
}
