package app.deeplink.mobile

import android.app.Notification
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent

/**
 * Builds and posts the Deeplink notifications.
 *
 * Only platform notification APIs are used (no AndroidX dependency), so nothing
 * here needs a Gradle change. Every helper tolerates a missing [NotificationManager]
 * and must stay callable from any thread the method channel handler runs on.
 *
 * Ids:
 *  - [ID_WORKING]   one slot, updated in place while sessions run
 *  - [ID_FINISHED]  one slot, replaced by the next finished turn
 *  - [ID_KEEP_ALIVE] the foreground service notification, never cancelled by Dart
 *  - `2000..2999`   action notifications, one bucket per Dart-side id
 */
internal object AppNotifier {
    const val ID_WORKING = 1001
    const val ID_FINISHED = 1002
    const val ID_KEEP_ALIVE = 1003

    private const val ID_ACTION_BASE = 2000
    private const val ID_ACTION_SLOTS = 1000
    private const val OPEN_ACTION = "app.deeplink.mobile.action.OPEN_FROM_NOTIFICATION"

    /** Maps a Dart-side action id onto a stable notification id (same id overwrites). */
    fun actionId(key: String): Int {
        val slot = (key.hashCode() % ID_ACTION_SLOTS + ID_ACTION_SLOTS) % ID_ACTION_SLOTS
        return ID_ACTION_BASE + slot
    }

    /** "N sessions running": low priority, silent, not tappable, no big-text expansion. */
    fun showWorking(context: Context, count: Int) {
        if (count <= 0) {
            cancel(context, ID_WORKING)
            return
        }
        val text = if (count == 1) "1 个会话在运行" else "$count 个会话在运行"
        val notification = Notification.Builder(context, NotificationChannels.WORKING)
            .setSmallIcon(R.drawable.deeplink_mark)
            .setContentTitle("Deeplink 正在工作")
            .setContentText(text)
            .setOnlyAlertOnce(true)
            .setAutoCancel(false)
            .setShowWhen(false)
            .setSilent(true)
            .setOngoing(false)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .build()
        post(context, ID_WORKING, notification)
    }

    fun clearWorking(context: Context) {
        cancel(context, ID_WORKING)
    }

    /** A turn finished: default priority, sound, tapping opens the app. */
    fun showFinished(context: Context, title: String, body: String) {
        val notification = Notification.Builder(context, NotificationChannels.FINISHED)
            .setSmallIcon(R.drawable.deeplink_mark)
            .setContentTitle(title.ifBlank { "Deeplink" })
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openApp(context, ID_FINISHED))
            .setCategory(Notification.CATEGORY_MESSAGE)
            .build()
        post(context, ID_FINISHED, notification)
    }

    /** Approval / question: high priority + sound, keyed by the caller's id. */
    fun showAction(context: Context, id: String, title: String, body: String) {
        val notificationId = actionId(id)
        val notification = Notification.Builder(context, NotificationChannels.ACTION)
            .setSmallIcon(R.drawable.deeplink_mark)
            .setContentTitle(title.ifBlank { "Deeplink" })
            .setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openApp(context, notificationId))
            .setCategory(Notification.CATEGORY_MESSAGE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .build()
        post(context, notificationId, notification)
    }

    fun cancelAction(context: Context, id: String) {
        cancel(context, actionId(id))
    }

    /** Ongoing, silent, not dismissible: used by [KeepAliveService.startForeground]. */
    fun buildKeepAlive(context: Context, body: String): Notification =
        Notification.Builder(context, NotificationChannels.KEEP_ALIVE)
            .setSmallIcon(R.drawable.deeplink_mark)
            .setContentTitle("Deeplink 后台运行中")
            .setContentText(body.ifBlank { "正在保持与主机的连接" })
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setSilent(true)
            .setContentIntent(openApp(context, ID_KEEP_ALIVE))
            .setCategory(Notification.CATEGORY_SERVICE)
            .build()

    /**
     * Tapping any notification brings the running activity forward.
     *
     * No task flags are added here beyond reuse: the system already applies
     * FLAG_ACTIVITY_NEW_TASK to notification intents, and CLEAR_TOP + SINGLE_TOP make
     * it reuse the existing task/activity instead of stacking a second one.
     */
    private fun openApp(context: Context, requestCode: Int): PendingIntent {
        val intent = Intent(context, MainActivity::class.java).apply {
            action = OPEN_ACTION
            flags = Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        return PendingIntent.getActivity(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun post(context: Context, id: Int, notification: Notification) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        manager.notify(id, notification)
    }

    fun cancel(context: Context, id: Int) {
        try {
            context.getSystemService(NotificationManager::class.java)?.cancel(id)
        } catch (_: Exception) {
            // Cancelling a notification that is already gone is not an error.
        }
    }
}
