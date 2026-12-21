import 'dart:async';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/sync/supabase_config.dart';
import '../domain/push_notification_payload.dart';

/// Manages Android notification channels, Android 13+ permission checks,
/// FCM device token persistence on Supabase, foreground notification display,
/// and notification tap deep-link routing into [GoRouter].
class SocialPushService {
  static const MethodChannel _channel = MethodChannel('app.miee.music/push');

  final GoRouter? _router;
  final void Function(String invitationId,
      {String? notificationId, String? title, String? actorId})? _onRoomInvitationTap;
  final Future<void> Function(
    String requestId, {
    String? senderId,
    String? notificationId,
  })? _onFriendRequestTap;
  final Set<String> _shownNotificationIds = <String>{};
  final Set<String> _handledTapKeys = <String>{};
  String? _currentRegisteredToken;
  bool _initialized = false;
  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<RemoteMessage>? _foregroundMsgSub;
  StreamSubscription<RemoteMessage>? _openedAppSub;

  SocialPushService({
    GoRouter? router,
    void Function(String invitationId,
            {String? notificationId, String? title, String? actorId})?
        onRoomInvitationTap,
    Future<void> Function(
      String requestId, {
      String? senderId,
      String? notificationId,
    })? onFriendRequestTap,
  })  : _router = router,
        _onRoomInvitationTap = onRoomInvitationTap,
        _onFriendRequestTap = onFriendRequestTap;

  bool get isAndroidSupported => !kIsWeb && Platform.isAndroid;
  bool get _isFirebaseReady => isAndroidSupported && Firebase.apps.isNotEmpty;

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

  Future<void> _navigateFromRawRoute(String? rawRoute) async {
    final route = sanitizeSocialNotificationRoute(rawRoute);
    final router = _router;
    if (route != null && router != null) {
      await router.push<void>(route);
    }
  }

  /// Centralized handler for all notification taps (foreground local banner,
  /// background `onMessageOpenedApp`, and terminated `getInitialMessage`).
  Future<void> handleNotificationDataTap(
    Map<String, dynamic> data, {
    String? fallbackRoute,
  }) async {
    final payload = PushNotificationPayload.tryFromMap(data);
    final tapKey = payload != null
        ? '${payload.eventType}:${payload.notificationId}:${payload.entityId}'
        : 'route:${fallbackRoute ?? data['route'] ?? ''}';

    if (!_handledTapKeys.add(tapKey)) {
      return;
    }

    if (payload != null &&
        payload.eventType == 'room_invitation_received' &&
        payload.entityId.isNotEmpty) {
      final roomHandler = _onRoomInvitationTap;
      if (roomHandler != null) {
        roomHandler(
          payload.entityId,
          notificationId: payload.notificationId,
          title: payload.title,
          actorId: payload.actorId,
        );
        return;
      }
    }

    if (payload != null &&
        payload.eventType == 'friend_request_received' &&
        payload.entityId.isNotEmpty) {
      final frHandler = _onFriendRequestTap;
      if (frHandler != null) {
        await frHandler(
          payload.entityId,
          senderId: payload.actorId.isNotEmpty ? payload.actorId : null,
          notificationId: payload.notificationId,
        );
        return;
      }
    }

    final route = fallbackRoute ?? data['route']?.toString();
    await _navigateFromRawRoute(route ?? payload?.deepLinkRoute);
  }

  Future<void> _handleRawRouteTap(String? rawRoute) async {
    final route = sanitizeSocialNotificationRoute(rawRoute);
    if (route == null) return;
    final uri = Uri.tryParse(route);
    final requestId = uri?.queryParameters['requestId']?.trim();
    if (uri != null &&
        uri.path == '/friends' &&
        uri.queryParameters['tab'] == '1' &&
        requestId != null &&
        requestId.isNotEmpty) {
      await handleNotificationDataTap(
        {
          'event_type': 'friend_request_received',
          'entity_id': requestId,
        },
        fallbackRoute: route,
      );
      return;
    }
    await _navigateFromRawRoute(route);
  }

  /// Ensures Android notification channels exist, wires tap callbacks,
  /// and connects Firebase Cloud Messaging listeners when Firebase is ready.
  Future<void> initialize() async {
    if (_initialized || !isAndroidSupported) return;
    _initialized = true;

    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onNotificationTap') {
        await _handleRawRouteTap(call.arguments?.toString());
      }
    });

    try {
      await _channel.invokeMethod<bool>('ensureChannels');
      final initialRoute =
          await _channel.invokeMethod<String>('getInitialNotificationRoute');
      if (initialRoute != null && initialRoute.isNotEmpty) {
        await _handleRawRouteTap(initialRoute);
      }
    } catch (e) {
      debugPrint('[SocialPush] Channel init skipped: $e');
    }

    if (!_isFirebaseReady) return;

    try {
      final messaging = FirebaseMessaging.instance;

      _tokenRefreshSub = messaging.onTokenRefresh.listen((token) {
        unawaited(
          registerDeviceToken(token).catchError((Object e) {
            debugPrint('[SocialPush] Token refresh registration failed: $e');
          }),
        );
      });

      _foregroundMsgSub = FirebaseMessaging.onMessage.listen((message) {
        final data = <String, dynamic>{
          ...message.data,
          if (message.notification?.title != null)
            'title': message.notification!.title,
          if (message.notification?.body != null)
            'body': message.notification!.body,
        };
        final payload = PushNotificationPayload.tryFromMap(data);
        if (payload != null) {
          unawaited(showForegroundNotification(payload));
        }
      });

      _openedAppSub = FirebaseMessaging.onMessageOpenedApp.listen((message) {
        unawaited(handleNotificationDataTap(message.data));
      });

      final initialMessage = await messaging.getInitialMessage();
      if (initialMessage != null) {
        await handleNotificationDataTap(initialMessage.data);
      }

      await syncFcmToken();
    } catch (e) {
      debugPrint('[SocialPush] FCM listener setup skipped: $e');
    }
  }

  /// Fetches the current Android FCM token and registers it with Supabase
  /// for the active authenticated user.
  Future<void> syncFcmToken({String? deviceLabel}) async {
    if (!_isFirebaseReady) return;
    final client = _client;
    if (client == null || client.auth.currentUser == null) return;
    try {
      final token = await FirebaseMessaging.instance.getToken();
      if (token != null && token.isNotEmpty && token != _currentRegisteredToken) {
        await registerDeviceToken(token, deviceLabel: deviceLabel);
      }
    } catch (e) {
      debugPrint('[SocialPush] FCM token fetch skipped: $e');
    }
  }

  void dispose() {
    unawaited(_tokenRefreshSub?.cancel());
    unawaited(_foregroundMsgSub?.cancel());
    unawaited(_openedAppSub?.cancel());
    _tokenRefreshSub = null;
    _foregroundMsgSub = null;
    _openedAppSub = null;
  }

  Future<bool> hasPermission() async {
    if (!isAndroidSupported) return false;
    try {
      return (await _channel.invokeMethod<bool>('hasPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestPermission() async {
    if (!isAndroidSupported) return false;
    try {
      return (await _channel.invokeMethod<bool>('requestPermission')) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Registers or refreshes an FCM token for the currently signed-in user.
  Future<void> registerDeviceToken(
    String fcmToken, {
    String? deviceLabel,
  }) async {
    final client = _client;
    final trimmed = fcmToken.trim();
    if (client == null ||
        client.auth.currentUser == null ||
        trimmed.length < 20) {
      return;
    }

    await client.rpc<dynamic>(
      'register_device_token',
      params: {
        'p_token': trimmed,
        'p_platform': 'android',
        'p_device_label': deviceLabel,
      },
    );
    _currentRegisteredToken = trimmed;
  }

  /// Removes the registered FCM token on sign-out so signed-out devices
  /// stop receiving account notifications.
  Future<void> unregisterCurrentDeviceToken() async {
    final token = _currentRegisteredToken;
    _currentRegisteredToken = null;
    final client = _client;
    if (client == null ||
        client.auth.currentUser == null ||
        token == null ||
        token.isEmpty) {
      return;
    }
    try {
      await client.rpc<dynamic>(
        'unregister_device_token',
        params: {'p_token': token},
      );
    } catch (e) {
      debugPrint('[SocialPush] Token unregister skipped: $e');
    }
  }

  /// Displays a system notification when a new social notification arrives
  /// while the app is open in the foreground (deduplicated by notification ID).
  Future<bool> showForegroundNotification(
    PushNotificationPayload payload,
  ) async {
    if (!isAndroidSupported) return false;
    if (!_shownNotificationIds.add(payload.notificationId)) {
      return false;
    }
    try {
      return (await _channel.invokeMethod<bool>(
            'showForegroundNotification',
            {
              'id': payload.notificationId,
              'title': payload.title,
              'body': payload.body,
              'route': payload.deepLinkRoute,
              'channelId': payload.androidChannelId,
            },
          )) ??
          false;
    } catch (e) {
      debugPrint('[SocialPush] Foreground notification failed: $e');
      return false;
    }
  }
}
