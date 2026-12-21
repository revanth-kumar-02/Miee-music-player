/// Outcome of validating a tapped friend-request notification against Supabase.
enum FriendRequestTapStatus {
  openPending,
  alreadyAccepted,
  alreadyDeclined,
  cancelled,
  notFound,
  wrongRecipient,
  unauthenticated,
  error,
}

class FriendRequestTapValidation {
  final FriendRequestTapStatus status;
  final String? requestId;
  final String? message;

  const FriendRequestTapValidation({
    required this.status,
    this.requestId,
    this.message,
  });

  bool get shouldOpenPendingRequests =>
      status == FriendRequestTapStatus.openPending;
}

/// Evaluates an actual Supabase `friend_requests` row against the active user.
/// Never trusts notification payload data alone.
FriendRequestTapValidation validateFriendRequestTap({
  required String? currentUserId,
  required Map<String, dynamic>? requestRow,
  required String requestedId,
}) {
  if (currentUserId == null || currentUserId.trim().isEmpty) {
    return const FriendRequestTapValidation(
      status: FriendRequestTapStatus.unauthenticated,
      message: 'Please sign in to view this friend request.',
    );
  }
  if (requestRow == null) {
    return FriendRequestTapValidation(
      status: FriendRequestTapStatus.notFound,
      requestId: requestedId,
      message: 'This friend request is no longer available.',
    );
  }

  final recipientId = (requestRow['recipient_id'] ?? '').toString().trim();
  if (recipientId != currentUserId.trim()) {
    return FriendRequestTapValidation(
      status: FriendRequestTapStatus.wrongRecipient,
      requestId: requestedId,
      message: 'This friend request belongs to a different account.',
    );
  }

  final status = (requestRow['status'] ?? '').toString().trim().toLowerCase();
  switch (status) {
    case 'pending':
      return FriendRequestTapValidation(
        status: FriendRequestTapStatus.openPending,
        requestId: requestedId,
      );
    case 'accepted':
      return FriendRequestTapValidation(
        status: FriendRequestTapStatus.alreadyAccepted,
        requestId: requestedId,
        message: 'You have already accepted this friend request.',
      );
    case 'declined':
      return FriendRequestTapValidation(
        status: FriendRequestTapStatus.alreadyDeclined,
        requestId: requestedId,
        message: 'This friend request was already declined.',
      );
    case 'cancelled':
      return FriendRequestTapValidation(
        status: FriendRequestTapStatus.cancelled,
        requestId: requestedId,
        message: 'This friend request was cancelled by the sender.',
      );
    default:
      return FriendRequestTapValidation(
        status: FriendRequestTapStatus.notFound,
        requestId: requestedId,
        message: 'This friend request is no longer available.',
      );
  }
}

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
        if (entityId.isNotEmpty) {
          return '/friends?tab=1&requestId=${Uri.encodeQueryComponent(entityId)}';
        }
        return '/friends?tab=1';
      case 'friend_request_accepted':
        return actorId.isNotEmpty ? '/friends/$actorId' : '/friends';
      case 'room_invitation_received':
        return '/friends?tab=2';
      default:
        return '/friends';
    }
  }

  /// Parses a raw FCM/native data payload safely. Supports both canonical
  /// `event_type` / `entity_id` / `actor_id` fields and `type: friend_request`
  /// / `request_id` / `sender_id` aliases.
  static PushNotificationPayload? tryFromMap(Map<String, dynamic> map) {
    final rawType = (map['event_type'] ?? map['type'] ?? '').toString().trim();
    final eventType = rawType == 'friend_request'
        ? 'friend_request_received'
        : rawType;
    final entityId =
        (map['entity_id'] ?? map['request_id'] ?? '').toString().trim();
    final actorId =
        (map['actor_id'] ?? map['sender_id'] ?? '').toString().trim();
    final id = (map['notification_id'] ?? map['id'] ?? entityId)
        .toString()
        .trim();

    if (id.isEmpty || !supportedEventTypes.contains(eventType)) return null;

    final senderName = (map['sender_name'] ?? '').toString().trim();
    final rawTitle = (map['title'] ?? '').toString().trim();
    final title = rawTitle.isNotEmpty
        ? rawTitle
        : (senderName.isNotEmpty && eventType == 'friend_request_received'
            ? '$senderName sent you a friend request'
            : 'Miee');

    return PushNotificationPayload(
      notificationId: id,
      eventType: eventType,
      actorId: actorId,
      entityId: entityId,
      title: title,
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
