package app.deeplink.mobile

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.media.AudioAttributes
import android.media.RingtoneManager

/**
 * Notification channels used by Deeplink.
 *
 * [ensure] is idempotent: creating a channel that already exists is a no-op, so it
 * is safe to call from the activity and from the foreground service on every start.
 * Channel settings only take effect the first time a channel is created — the four
 * ids below are part of the public surface and should not be renamed.
 */
internal object NotificationChannels {
    /** Low priority, silent, no badge: "N sessions running". */
    const val WORKING = "working"

    /** Default priority with sound: a session finished a turn. */
    const val FINISHED = "finished"

    /** High priority with sound: approval or a question needs a human. */
    const val ACTION = "action"

    /** Lowest usable priority, ongoing, not dismissible: foreground service. */
    const val KEEP_ALIVE = "keep_alive"

    fun ensure(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        try {
            manager.createNotificationChannels(
                listOf(working(), finished(), action(), keepAlive()),
            )
        } catch (_: Exception) {
            // Channels are cosmetic: a failure here must never take a caller down.
        }
    }

    private fun working(): NotificationChannel =
        NotificationChannel(WORKING, "会话进度", NotificationManager.IMPORTANCE_LOW).apply {
            description = "有会话正在运行时显示的静默通知：不发声、不弹横幅、不显示角标"
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
            enableLights(false)
        }

    private fun finished(): NotificationChannel =
        NotificationChannel(FINISHED, "一轮结束", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "一个会话完成一轮回答时提醒"
            setShowBadge(true)
            setSound(notificationSound(), notificationAudioAttributes())
        }

    private fun action(): NotificationChannel =
        NotificationChannel(ACTION, "需要处理", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "等待审批或回答提问时提醒，会发出声音并弹出横幅"
            setShowBadge(true)
            setSound(notificationSound(), notificationAudioAttributes())
            enableVibration(true)
        }

    private fun keepAlive(): NotificationChannel =
        NotificationChannel(KEEP_ALIVE, "后台保活", NotificationManager.IMPORTANCE_LOW).apply {
            description = "与主机保持连接时常驻、无法划掉的通知"
            setShowBadge(false)
            setSound(null, null)
            enableVibration(false)
            enableLights(false)
        }

    private fun notificationSound() = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)

    private fun notificationAudioAttributes(): AudioAttributes =
        AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
}
