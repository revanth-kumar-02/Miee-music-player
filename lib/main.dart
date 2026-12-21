import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:permission_handler/permission_handler.dart';

import 'app/app.dart';
import 'core/audio/audio_handler.dart';
import 'core/audio/providers.dart';
import 'core/storage/hive_service.dart';
import 'core/sync/supabase_config.dart';

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp();
    }
  } catch (e) {
    debugPrint('[FCM Background] Firebase init skipped: $e');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await HiveService.init();
  await SupabaseConfig.initialize();

  // Initialize Firebase Cloud Messaging on Android for social push notifications.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp();
      }
      FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
    } catch (e) {
      debugPrint('[Startup] Firebase init skipped: $e');
    }
  }

  // On Android 13+ (API 33+), request POST_NOTIFICATIONS runtime permission
  // asynchronously so it never blocks first-frame rendering.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    unawaited(() async {
      try {
        final status = await Permission.notification.status;
        if (!status.isGranted) {
          debugPrint('[Startup] Requesting notification permission for system media controls');
          await Permission.notification.request();
        }
      } catch (e) {
        debugPrint('[Startup] Notification permission request error: $e');
      }
    }());
  }

  // On Web and Desktop (Windows, macOS, Linux), native Android foreground
  // services and notification channel configurations are not applicable;
  // use direct MieeAudioHandler.
  final isDesktop = !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  if (kIsWeb || isDesktop) {
    debugPrint('Running on non-mobile platform: using direct MieeAudioHandler');
    if (isDesktop) {
      JustAudioMediaKit.ensureInitialized();
    }
    final directHandler = MieeAudioHandler();
    await directHandler.initialize();

    runApp(
      ProviderScope(
        overrides: [audioHandlerProvider.overrideWithValue(directHandler)],
        child: const MieeApp(),
      ),
    );
    return;
  }

  // AudioService.init() starts the Android foreground service and returns the
  // fully registered handler.
  final MieeAudioHandler audioHandler;
  try {
    audioHandler = await AudioService.init<MieeAudioHandler>(
      builder: () => MieeAudioHandler(),
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.miee.music.channel.audio',
        androidNotificationChannelName: 'Miee Music',
        androidNotificationChannelDescription: 'Miee playback controls and system media player',
        androidNotificationIcon: 'drawable/ic_notification',
        // androidNotificationOngoing: false allows user to swipe away notification
        // when paused or finished, and allows androidStopForegroundOnPause: false.
        androidNotificationOngoing: false,
        // androidStopForegroundOnPause: false keeps the foreground service alive
        // during pauses, track transitions, and background execution so Android OS
        // does not kill the process or freeze playback when switching to other apps.
        androidStopForegroundOnPause: false,
        androidNotificationClickStartsActivity: true,
        notificationColor: Color(0xFF244A91), // Nordic Cobalt
        preloadArtwork: true,
      ),
    );

    // Configure AudioSession AFTER the foreground service is fully started.
    // Doing this inside the constructor (while AudioService.init is in progress)
    // causes a deadlock — hence the separate initialize() call here.
    await audioHandler.initialize();
  } catch (e, stack) {
    // If AudioService fails for any reason, fall back to a plain handler so
    // the app can still start and play audio (foreground only, no notification).
    debugPrint('AudioService.init failed, using direct handler: $e\n$stack');
    final fallback = MieeAudioHandler();
    await fallback.initialize();

    runApp(
      ProviderScope(
        overrides: [audioHandlerProvider.overrideWithValue(fallback)],
        child: const MieeApp(),
      ),
    );
    return;
  }

  runApp(
    ProviderScope(
      overrides: [audioHandlerProvider.overrideWithValue(audioHandler)],
      child: const MieeApp(),
    ),
  );
}