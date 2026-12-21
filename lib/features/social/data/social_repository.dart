import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/sync/supabase_config.dart';
import '../domain/room_invitation_overlay_model.dart';
import '../domain/social_models.dart';

/// Supabase-backed repository for Miee's production Friends & Social system.
///
/// All authorization, privacy checks, duplicate prevention, and atomic
/// state transitions are enforced server-side via Postgres RPCs and RLS.
class SocialRepository {
  SupabaseClient? get _client {
    if (!SupabaseConfig.hasActiveSupabase || !SupabaseConfig.isInitialized) {
      return null;
    }
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  String? get currentUserId => _client?.auth.currentUser?.id;

  /// Searches registered users by username/display name without exposing emails.
  Future<List<SocialUserResult>> searchUsers({
    required String query,
    int limit = 20,
    int offset = 0,
  }) async {
    final client = _client;
    final trimmed = query.trim();
    if (client == null || trimmed.isEmpty) return const [];

    final res = await client.rpc<dynamic>(
      'search_miee_users',
      params: {
        'p_query': trimmed,
        'p_limit': limit,
        'p_offset': offset,
      },
    );

    if (res is! List) return const [];
    return res
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => SocialUserResult.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// Sends a friend request atomically (auto-accepts if reverse request exists).
  Future<Map<String, dynamic>> sendFriendRequest(String recipientId) async {
    final client = _client;
    if (client == null) {
      throw Exception('Please sign in to send friend requests.');
    }
    final res = await client.rpc<dynamic>(
      'send_friend_request',
      params: {'p_recipient_id': recipientId},
    );
    return res is Map
        ? Map<String, dynamic>.from(res)
        : <String, dynamic>{'status': 'pending'};
  }

  /// Accepts, declines, or cancels a friend request.
  Future<Map<String, dynamic>> respondFriendRequest({
    required String requestId,
    required String action, // 'accept' | 'decline' | 'cancel'
  }) async {
    final client = _client;
    if (client == null) {
      throw Exception('Please sign in to manage friend requests.');
    }
    final res = await client.rpc<dynamic>(
      'respond_friend_request',
      params: {
        'p_request_id': requestId,
        'p_action': action,
      },
    );
    return res is Map
        ? Map<String, dynamic>.from(res)
        : <String, dynamic>{'status': action};
  }

  /// Removes an accepted friendship.
  Future<bool> removeFriend(String friendId) async {
    final client = _client;
    if (client == null) return false;
    final res = await client.rpc<dynamic>(
      'remove_friend',
      params: {'p_friend_id': friendId},
    );
    return res == true;
  }

  /// Returns accepted friends list with safe public metadata only.
  Future<List<FriendSummary>> getAcceptedFriends() async {
    final client = _client;
    if (client == null || client.auth.currentUser == null) return const [];
    final res = await client.rpc<dynamic>('get_accepted_friends');
    if (res is! List) return const [];
    return res
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => FriendSummary.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  /// Fetches a single friend request row by ID for recipient & status verification.
  Future<Map<String, dynamic>?> getFriendRequestById(String requestId) async {
    final client = _client;
    final trimmed = requestId.trim();
    if (client == null || client.auth.currentUser == null || trimmed.isEmpty) {
      return null;
    }
    final row = await client
        .from('friend_requests')
        .select('id, sender_id, recipient_id, status, created_at')
        .eq('id', trimmed)
        .maybeSingle();
    if (row == null) return null;
    return Map<String, dynamic>.from(row);
  }

  /// Loads pending incoming and outgoing friend requests for the current user.
  Future<List<FriendRequestItem>> getPendingRequests() async {
    final client = _client;
    final uid = client?.auth.currentUser?.id;
    if (client == null || uid == null) return const [];

    final rows = await client
        .from('friend_requests')
        .select('id, sender_id, recipient_id, status, created_at')
        .eq('status', 'pending')
        .or('sender_id.eq.$uid,recipient_id.eq.$uid')
        .order('created_at', ascending: false);

    final rawList = (rows as List).cast<Map<String, dynamic>>();
    if (rawList.isEmpty) return const [];

    final otherIds = rawList
        .map((r) => (r['sender_id'] == uid ? r['recipient_id'] : r['sender_id'])
            .toString())
        .toSet()
        .toList();

    final profileMap = <String, Map<String, dynamic>>{};
    try {
      final profiles = await client
          .from('profiles')
          .select('id, display_name, username, avatar_url')
          .inFilter('id', otherIds);
      for (final p in (profiles as List)) {
        final pm = Map<String, dynamic>.from(p as Map);
        profileMap[pm['id'].toString()] = pm;
      }
    } catch (e) {
      debugPrint('[SocialRepository] Profile enrichment fallback: $e');
    }

    return rawList.map((r) {
      final senderId = r['sender_id'].toString();
      final recipientId = r['recipient_id'].toString();
      final isIncoming = recipientId == uid;
      final otherId = isIncoming ? senderId : recipientId;
      final p = profileMap[otherId];
      return FriendRequestItem(
        id: r['id'].toString(),
        senderId: senderId,
        recipientId: recipientId,
        otherUserId: otherId,
        otherDisplayName:
            (p?['display_name']?.toString().trim().isNotEmpty == true)
                ? p!['display_name'].toString().trim()
                : 'Miee Listener',
        otherUsername: p?['username']?.toString(),
        otherAvatarUrl: (p?['avatar_url'] ?? '').toString(),
        status: (r['status'] ?? 'pending').toString(),
        isIncoming: isIncoming,
        createdAt: DateTime.tryParse(r['created_at']?.toString() ?? '')?.toUtc() ??
            DateTime.now().toUtc(),
      );
    }).toList();
  }

  /// Fetches listening activity for an accepted friend (server enforces privacy).
  Future<FriendActivity> getFriendActivity(String friendId) async {
    final client = _client;
    if (client == null || client.auth.currentUser == null) {
      return const FriendActivity(sharingEnabled: false);
    }
    final res = await client.rpc<dynamic>(
      'get_friend_activity',
      params: {'p_friend_id': friendId},
    );
    if (res is Map) {
      return FriendActivity.fromMap(Map<String, dynamic>.from(res));
    }
    return const FriendActivity(sharingEnabled: false);
  }

  /// Publishes current playback state to social activity tables (respects privacy).
  Future<void> publishPlaybackActivity({
    required String? trackId,
    required String? title,
    required String? artist,
    required String? imageUrl,
    required bool isPlaying,
    bool recordRecent = false,
  }) async {
    final client = _client;
    if (client == null || client.auth.currentUser == null) return;
    try {
      await client.rpc<dynamic>(
        'publish_social_playback',
        params: {
          'p_track_id': trackId ?? '',
          'p_title': title ?? '',
          'p_artist': artist ?? '',
          'p_image_url': imageUrl ?? '',
          'p_is_playing': isPlaying,
          'p_record_recent': recordRecent,
        },
      );
    } catch (e) {
      debugPrint('[SocialRepository] Playback activity publish skipped: $e');
    }
  }

  /// Reads the current user's `share_listening_activity` preference from Supabase.
  Future<bool> getShareListeningActivity() async {
    final client = _client;
    final uid = client?.auth.currentUser?.id;
    if (client == null || uid == null) return true;
    try {
      final row = await client
          .from('profiles')
          .select('share_listening_activity')
          .eq('id', uid)
          .maybeSingle();
      return (row?['share_listening_activity'] as bool?) ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Persists the `share_listening_activity` privacy preference on Supabase.
  /// When disabled, clears active `social_now_playing` immediately server-side.
  Future<void> setShareListeningActivity(bool enabled) async {
    final client = _client;
    final uid = client?.auth.currentUser?.id;
    if (client == null || uid == null) {
      throw Exception('Please sign in to update privacy settings.');
    }
    await client
        .from('profiles')
        .update({'share_listening_activity': enabled})
        .eq('id', uid);

    if (!enabled) {
      await publishPlaybackActivity(
        trackId: '',
        title: '',
        artist: '',
        imageUrl: '',
        isPlaying: false,
      );
    }
  }

  /// Fetches persisted notifications for the signed-in recipient.
  Future<List<SocialNotificationItem>> getNotifications({
    int limit = 40,
  }) async {
    final client = _client;
    final uid = client?.auth.currentUser?.id;
    if (client == null || uid == null) return const [];

    final rows = await client
        .from('social_notifications')
        .select()
        .eq('recipient_id', uid)
        .order('created_at', ascending: false)
        .limit(limit);

    return (rows as List)
        .whereType<Map<dynamic, dynamic>>()
        .map((m) => SocialNotificationItem.fromMap(Map<String, dynamic>.from(m)))
        .toList();
  }

  Future<void> markNotificationRead(String notificationId) async {
    final client = _client;
    final uid = client?.auth.currentUser?.id;
    if (client == null || uid == null) return;
    await client
        .from('social_notifications')
        .update({'is_read': true})
        .eq('id', notificationId)
        .eq('recipient_id', uid);
  }

  Future<void> markAllNotificationsRead() async {
    final client = _client;
    final uid = client?.auth.currentUser?.id;
    if (client == null || uid == null) return;
    await client
        .from('social_notifications')
        .update({'is_read': true})
        .eq('recipient_id', uid)
        .eq('is_read', false);
  }

  Future<void> deleteNotification(String notificationId) async {
    final client = _client;
    final uid = client?.auth.currentUser?.id;
    if (client == null || uid == null) return;
    await client
        .from('social_notifications')
        .delete()
        .eq('id', notificationId)
        .eq('recipient_id', uid);
  }

  /// Host-only room invitation.
  Future<Map<String, dynamic>> sendRoomInvitation({
    required String roomId,
    required String recipientId,
  }) async {
    final client = _client;
    if (client == null) {
      throw Exception('Please sign in to invite friends.');
    }
    final res = await client.rpc<dynamic>(
      'send_room_invitation',
      params: {
        'p_room_id': roomId,
        'p_recipient_id': recipientId,
      },
    );
    return res is Map
        ? Map<String, dynamic>.from(res)
        : <String, dynamic>{'status': 'sent'};
  }

  /// Recipient accepts/declines a room invitation. Returns `join_code` when accepted.
  Future<Map<String, dynamic>> respondRoomInvitation({
    required String invitationId,
    required String action, // 'accept' | 'decline'
  }) async {
    final client = _client;
    if (client == null) {
      throw Exception('Please sign in to respond to invitations.');
    }
    final res = await client.rpc<dynamic>(
      'respond_room_invitation',
      params: {
        'p_invitation_id': invitationId,
        'p_action': action,
      },
    );
    return res is Map
        ? Map<String, dynamic>.from(res)
        : <String, dynamic>{'status': action};
  }

  /// Resolves live invitation, host profile, room metadata, listener count,
  /// and current room playback state for the in-app Room Invitation overlay.
  Future<RoomInvitationDetails?> getRoomInvitationDetails(
    String invitationId, {
    String? notificationId,
    String? fallbackTitle,
    String? fallbackActorId,
  }) async {
    final client = _client;
    if (client == null || client.auth.currentUser == null) return null;

    final invRow = await client
        .from('room_invitations')
        .select('id, room_id, host_id, status, expires_at')
        .eq('id', invitationId)
        .maybeSingle();

    if (invRow == null) return null;

    final roomId = (invRow['room_id'] ?? '').toString();
    final hostId = (invRow['host_id'] ?? fallbackActorId ?? '').toString();
    final status = (invRow['status'] ?? 'pending').toString();
    final expiresAt = invRow['expires_at'] != null
        ? DateTime.tryParse(invRow['expires_at'].toString())?.toUtc()
        : null;

    final fallback = RoomInvitationDetails.parseTitleFallback(fallbackTitle);
    String hostName = fallback.hostName;
    String? hostUsername;
    String hostAvatarUrl = '';
    String roomName = fallback.roomName;
    String roomStatus = 'active';
    int? listenerCount;
    String? trackTitle;
    String? trackArtist;
    String? trackArtworkUrl;
    bool? isTrackPlaying;

    if (hostId.isNotEmpty) {
      try {
        final profile = await client
            .from('profiles')
            .select('display_name, username, avatar_url')
            .eq('id', hostId)
            .maybeSingle();
        if (profile != null) {
          final dn = profile['display_name']?.toString().trim();
          if (dn != null && dn.isNotEmpty) hostName = dn;
          hostUsername = profile['username']?.toString();
          hostAvatarUrl = (profile['avatar_url'] ?? '').toString();
        }
      } catch (e) {
        debugPrint('[SocialRepository] Host profile lookup skipped: $e');
      }
    }

    if (roomId.isNotEmpty) {
      try {
        final room = await client
            .from('rooms')
            .select('name, status')
            .eq('id', roomId)
            .maybeSingle();
        if (room != null) {
          final rn = room['name']?.toString().trim();
          if (rn != null && rn.isNotEmpty) roomName = rn;
          roomStatus = (room['status'] ?? 'active').toString();
        }
      } catch (e) {
        debugPrint('[SocialRepository] Room metadata lookup skipped: $e');
      }

      try {
        final members = await client
            .from('room_members')
            .select('id')
            .eq('room_id', roomId);
        listenerCount = (members as List).length;
      } catch (e) {
        debugPrint('[SocialRepository] Room member count lookup skipped: $e');
      }

      try {
        final roomState = await client
            .from('room_state')
            .select('title, artist, image_url, playback_status')
            .eq('room_id', roomId)
            .maybeSingle();
        if (roomState != null) {
          final title = roomState['title']?.toString().trim();
          if (title != null && title.isNotEmpty) {
            trackTitle = title;
            trackArtist = roomState['artist']?.toString().trim();
            trackArtworkUrl = roomState['image_url']?.toString().trim();
            final pStatus = roomState['playback_status']?.toString().trim();
            if (pStatus == 'playing') {
              isTrackPlaying = true;
            } else if (pStatus == 'paused') {
              isTrackPlaying = false;
            }
          }
        }
      } catch (e) {
        debugPrint('[SocialRepository] Room state lookup skipped: $e');
      }
    }

    return RoomInvitationDetails(
      invitationId: invRow['id'].toString(),
      notificationId: notificationId,
      roomId: roomId,
      hostId: hostId,
      hostDisplayName: hostName,
      hostUsername: hostUsername,
      hostAvatarUrl: hostAvatarUrl,
      roomName: roomName,
      listenerCount: listenerCount,
      roomStatus: roomStatus,
      status: status,
      expiresAt: expiresAt,
      currentTrackTitle: trackTitle,
      currentTrackArtist: trackArtist,
      currentTrackArtworkUrl: trackArtworkUrl,
      isTrackPlaying: isTrackPlaying,
    );
  }
}
