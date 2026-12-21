package app.miee.music.notifications

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import app.miee.music.MainActivity
import app.miee.music.R
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native Android bridge for Miee social notification channels, Android 13+
 * POST_NOTIFICATIONS runtime permission, and notification tap deep-link routing.
 *
 * Remote background/terminated delivery is handled by Firebase Cloud Messaging
 * (FCM HTTP v1 via Supabase Edge Function `send-social-push`) targeting the
 * channel IDs created here.
 */
class SocialNotificationHelper(private val context: Context) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "app.miee.music/push"
        const val CHANNEL_SOCIAL_ID = "miee_social_requests"
        const val CHANNEL_ROOMS_ID = "miee_room_invitations"
        const val EXTRA_SOCIAL_ROUTE = "route"
        const val REQUEST_CODE_POST_NOTIFICATIONS = 4207

        fun ensureChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                ?: return

            val socialChannel = NotificationChannel(
                CHANNEL_SOCIAL_ID,
                "Friend Requests & Activity",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Alerts when someone sends or accepts a friend request."
                enableVibration(true)
            }

            val roomsChannel = NotificationChannel(
                CHANNEL_ROOMS_ID,
                "Room Invitations",
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Alerts when a friend invites you to a listening room."
                enableVibration(true)
            }

            nm.createNotificationChannel(socialChannel)
            nm.createNotificationChannel(roomsChannel)
        }
    }

    private var activity: Activity? = null
    private var methodChannel: MethodChannel? = null
    private var pendingRoute: String? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    fun attachActivity(activity: Activity) {
        this.activity = activity
    }

    fun detachActivity() {
        this.activity = null
    }

    fun bindChannel(channel: MethodChannel) {
        this.methodChannel = channel
        channel.setMethodCallHandler(this)
    }

    fun handleIntent(intent: Intent?) {
        val route = intent?.getStringExtra(EXTRA_SOCIAL_ROUTE)?.trim()
        if (route.isNullOrEmpty() || !route.startsWith("/")) return

        val ch = methodChannel
        if (ch != null) {
            ch.invokeMethod("onNotificationTap", route)
        } else {
            pendingRoute = route
        }
    }

    fun handlePermissionsResult(
        requestCode: Int,
        grantResults: IntArray
    ): Boolean {
        if (requestCode != REQUEST_CODE_POST_NOTIFICATIONS) return false
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        pendingPermissionResult?.success(granted)
        pendingPermissionResult = null
        return true
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            return NotificationManagerCompat.from(context).areNotificationsEnabled()
        }
        return ContextCompat.checkSelfPermission(
            context,
            Manifest.permission.POST_NOTIFICATIONS
        ) == PackageManager.PERMISSION_GRANTED
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "ensureChannels" -> {
                ensureChannels(context)
                result.success(true)
            }
            "hasPermission" -> {
                result.success(hasNotificationPermission())
            }
            "requestPermission" -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || hasNotificationPermission()) {
                    result.success(hasNotificationPermission())
                    return
                }
                val act = activity
                if (act == null) {
                    result.success(false)
                    return
                }
                pendingPermissionResult = result
                ActivityCompat.requestPermissions(
                    act,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    REQUEST_CODE_POST_NOTIFICATIONS
                )
            }
            "getInitialNotificationRoute" -> {
                val route = pendingRoute
                pendingRoute = null
                result.success(route)
            }
            "showForegroundNotification" -> {
                if (!hasNotificationPermission()) {
                    result.success(false)
                    return
                }
                val id = call.argument<String>("id")?.hashCode() ?: (System.currentTimeMillis().toInt())
                val title = call.argument<String>("title") ?: "Miee"
                val body = call.argument<String>("body") ?: ""
                val route = call.argument<String>("route") ?: "/friends?tab=2"
                val channelId = call.argument<String>("channelId") ?: CHANNEL_SOCIAL_ID

                ensureChannels(context)

                val tapIntent = Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
                    putExtra(EXTRA_SOCIAL_ROUTE, route)
                }
                val pendingIntent = PendingIntent.getActivity(
                    context,
                    id,
                    tapIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )

                val notification = NotificationCompat.Builder(context, channelId)
                    .setSmallIcon(R.mipmap.launcher_icon)
                    .setContentTitle(title)
                    .setContentText(body)
                    .setPriority(NotificationCompat.PRIORITY_HIGH)
                    .setAutoCancel(true)
                    .setContentIntent(pendingIntent)
                    .build()

                try {
                    NotificationManagerCompat.from(context).notify(id, notification)
                    result.success(true)
                } catch (_: SecurityException) {
                    result.success(false)
                }
            }
            else -> result.notImplemented()
        }
    }
}
