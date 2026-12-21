/// Pure domain model and deep-link resolver for Miee social push notifications.
/// Kept free of Flutter/Supabase dependencies for deterministic unit testing.
class PushNotificationPayload {
  static const String channelSocialRequests = 'miee_social_requests';
  static const String channelRoomInvitations = 'miee_room_invitations';

  static const Set<String> supportedEventTypes = {
    'friend_request_received',
    'friend_request_accepted',
    'room_invitation_received',
  };

  final String notificationId;
  final String eventType;
  final String actorId;
  final String entityId;
  final String title;
  final String body;

  const PushNotificationPayload({
    required this.notificationId,
    required this.eventType,
    required this.actorId,
    required this.entityId,
    required this.title,
    this.body = '',
  });

  /// Returns the target Android notification channel ID for this event type.
  String get androidChannelId => eventType == 'room_invitation_received'
      ? channelRoomInvitations
      : channelSocialRequests;

  /// Resolves the safe in-app GoRouter destination when the user taps the notification.
  ///
  /// Room invitations deliberately navigate to the Inbox (`/friends?tab=2`) so
  /// the recipient must explicitly tap **Join Room** or **Dismiss** — never
  /// auto-joining a room purely from a notification tap.
  String get deepLinkRoute {
    switch (eventType) {
      case 'friend_request_received':
        return '/friends?tab=1';
      case 'friend_request_accepted':
        return actorId.isNotEmpty ? '/friends/$actorId' : '/friends';
      case 'room_invitation_received':
        return '/friends?tab=2';
      default:
        return '/friends';
    }
  }

  /// Parses a raw FCM/native data payload safely. Returns `null` if required
  /// fields are missing or the event type is unrecognized.
  static PushNotificationPayload? tryFromMap(Map<String, dynamic> map) {
    final id = (map['notification_id'] ?? map['id'] ?? '').toString().trim();
    final eventType = (map['event_type'] ?? '').toString().trim();
    if (id.isEmpty || !supportedEventTypes.contains(eventType)) return null;

    return PushNotificationPayload(
      notificationId: id,
      eventType: eventType,
      actorId: (map['actor_id'] ?? '').toString().trim(),
      entityId: (map['entity_id'] ?? '').toString().trim(),
      title: (map['title'] ?? 'Miee').toString(),
      body: (map['body'] ?? '').toString(),
    );
  }
}

/// Validates and sanitizes an incoming deep-link route string from Android intents.
String? sanitizeSocialNotificationRoute(String? rawRoute) {
  if (rawRoute == null) return null;
  final trimmed = rawRoute.trim();
  if (trimmed.isEmpty || !trimmed.startsWith('/')) return null;
  if (!trimmed.startsWith('/friends')) return null;
  // Never allow arbitrary external URLs or direct auto-join room routes via push tap
  return trimmed;
}
