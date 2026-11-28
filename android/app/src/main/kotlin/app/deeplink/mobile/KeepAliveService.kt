package app.deeplink.mobile

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Foreground service that keeps the Deeplink process alive while remote sessions run.
 *
 * The persistent notification lives on the `keep_alive` channel, so it is low
 * priority, silent and cannot be swiped away. Dart drives it through the
 * `app.deeplink/notifications` channel (`startKeepAlive` / `updateKeepAlive` /
 * `stopKeepAlive`).
 *
 * Deliberately START_NOT_STICKY: if the process dies the Flutter engine that owns the
 * session sockets is gone too, and a blind system restart of a bare service would only
 * leave a notification with nothing behind it.
 */
class KeepAliveService : Service() {
    companion object {
        const val ACTION_START = "app.deeplink.mobile.keepalive.START"
        const val ACTION_UPDATE = "app.deeplink.mobile.keepalive.UPDATE"
        const val ACTION_STOP = "app.deeplink.mobile.keepalive.STOP"
        const val EXTRA_BODY = "body"

        private const val DEFAULT_BODY = "正在保持与主机的连接"

        fun start(context: Context, body: String) {
            dispatch(context, ACTION_START, body)
        }

        fun update(context: Context, body: String) {
            dispatch(context, ACTION_UPDATE, body)
        }

        fun stop(context: Context) {
            try {
                context.stopService(Intent(context, KeepAliveService::class.java))
            } catch (_: Exception) {
                // Nothing to stop.
            }
        }

        private fun dispatch(context: Context, action: String, body: String) {
            val intent = Intent(context, KeepAliveService::class.java).apply {
                this.action = action
                putExtra(EXTRA_BODY, body)
            }
            try {
                context.startForegroundService(intent)
            } catch (_: Exception) {
                // Android 12+ throws ForegroundServiceStartNotAllowedException when a
                // foreground service is started from the background; some OEM builds throw
                // a SecurityException. Dropping the keep-alive is far better than crashing
                // the app, and Dart can retry the next time the app is in the foreground.
            }
        }
    }

    private var currentBody = DEFAULT_BODY

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        NotificationChannels.ensure(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            shutdown()
            return START_NOT_STICKY
        }
        val body = intent?.getStringExtra(EXTRA_BODY)?.takeUnless { it.isBlank() } ?: currentBody
        currentBody = body
        if (!promote(body)) {
            // Without a foreground notification the service is pointless, and Android
            // would kill us for never calling startForeground().
            shutdown()
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        shutdown()
        super.onDestroy()
    }

    /** Calls startForeground(); false when the platform refuses the service type. */
    private fun promote(body: String): Boolean =
        try {
            val notification = AppNotifier.buildKeepAlive(this, body)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                startForeground(
                    AppNotifier.ID_KEEP_ALIVE,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
                )
            } else {
                startForeground(AppNotifier.ID_KEEP_ALIVE, notification)
            }
            true
        } catch (_: Exception) {
            false
        }

    private fun shutdown() {
        try {
            stopForeground(Service.STOP_FOREGROUND_REMOVE)
        } catch (_: Exception) {
            // Already detached.
        }
        try {
            stopSelf()
        } catch (_: Exception) {
            // Already stopping.
        }
    }
}
