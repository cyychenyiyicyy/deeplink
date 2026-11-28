package app.deeplink.mobile

import android.Manifest
import android.app.Activity
import android.app.NotificationManager
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.lang.ref.WeakReference

private fun Map<*, *>.string(key: String): String = this[key] as? String ?: ""

private fun Map<*, *>.integer(key: String): Int = (this[key] as? Number)?.toInt() ?: 0

/**
 * Platform side of the `app.deeplink/notifications` method channel.
 *
 * Mirrors `lib/platform/app_notifications.dart`. Every call answers in the shape the
 * Dart facade expects (`false` / nothing) instead of throwing, so a notification
 * failure can never surface as an unhandled platform exception in the app.
 */
internal class AppNotifications(activity: Activity) {
    companion object {
        const val CHANNEL = "app.deeplink/notifications"

        private const val REQUEST_POST_NOTIFICATIONS = 7431
    }

    private val activityRef = WeakReference(activity)

    /** Set while the POST_NOTIFICATIONS dialog is open; answered in the override below. */
    private var pendingPermission: MethodChannel.Result? = null

    fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val activity = activityRef.get()
        if (activity == null) {
            result.success(fallbackValue(call.method))
            return
        }
        // Async: answered from onRequestPermissionsResult, never from inside the try below.
        if (call.method == "requestPermission") {
            requestPermission(activity, result)
            return
        }
        val args: Map<*, *> = (call.arguments as? Map<*, *>) ?: emptyMap<String, Any?>()
        val value: Any? = try {
            when (call.method) {
                "available" -> true
                "showWorking" -> {
                    AppNotifier.showWorking(activity, args.integer("count"))
                    null
                }
                "clearWorking" -> {
                    AppNotifier.clearWorking(activity)
                    null
                }
                "showFinished" -> {
                    AppNotifier.showFinished(activity, args.string("title"), args.string("body"))
                    null
                }
                "showAction" -> {
                    AppNotifier.showAction(
                        activity,
                        args.string("id"),
                        args.string("title"),
                        args.string("body"),
                    )
                    null
                }
                "cancelAction" -> {
                    AppNotifier.cancelAction(activity, args.string("id"))
                    null
                }
                "startKeepAlive" -> {
                    KeepAliveService.start(activity, args.string("body"))
                    null
                }
                "updateKeepAlive" -> {
                    KeepAliveService.update(activity, args.string("body"))
                    null
                }
                "stopKeepAlive" -> {
                    KeepAliveService.stop(activity)
                    null
                }
                "isIgnoringBatteryOptimizations" -> isIgnoringBatteryOptimizations(activity)
                "requestIgnoreBatteryOptimizations" -> {
                    requestIgnoreBatteryOptimizations(activity)
                    null
                }
                "openNotificationSettings" -> {
                    openNotificationSettings(activity)
                    null
                }
                else -> return result.notImplemented()
            }
        } catch (_: Exception) {
            fallbackValue(call.method)
        }
        result.success(value)
    }

    /** Called from MainActivity.onRequestPermissionsResult. */
    fun onRequestPermissionsResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != REQUEST_POST_NOTIFICATIONS) return
        val result = pendingPermission ?: return
        pendingPermission = null
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        result.success(granted)
    }

    fun dispose() {
        pendingPermission = null
        activityRef.clear()
    }

    private fun fallbackValue(method: String): Any? = when (method) {
        "available", "requestPermission", "isIgnoringBatteryOptimizations" -> false
        else -> null
    }

    private fun requestPermission(activity: Activity, result: MethodChannel.Result) {
        val granted = notificationsEnabled(activity)
        if (granted || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            // Pre-Android 13 the permission is implicit: report whether the user has
            // notifications switched on for the app instead of asking for nothing.
            result.success(granted)
            return
        }
        if (pendingPermission != null) {
            // A dialog is already open; answer with the current state instead of queueing.
            result.success(false)
            return
        }
        pendingPermission = result
        try {
            activity.requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_POST_NOTIFICATIONS,
            )
        } catch (_: Exception) {
            pendingPermission = null
            result.success(false)
        }
    }

    private fun notificationsEnabled(activity: Activity): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        val manager = activity.getSystemService(NotificationManager::class.java) ?: return false
        return manager.areNotificationsEnabled()
    }

    private fun isIgnoringBatteryOptimizations(activity: Activity): Boolean {
        val powerManager = activity.getSystemService(PowerManager::class.java) ?: return false
        return powerManager.isIgnoringBatteryOptimizations(activity.packageName)
    }

    private fun requestIgnoreBatteryOptimizations(activity: Activity) {
        val packageUri = Uri.parse("package:" + activity.packageName)
        val direct = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, packageUri)
        if (open(activity, direct)) return
        // Some ROMs hide the direct dialog; the list of battery settings is the fallback.
        open(activity, Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
    }

    private fun openNotificationSettings(activity: Activity) {
        val appSettings = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, activity.packageName)
        if (open(activity, appSettings)) return
        open(
            activity,
            Intent(
                Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                Uri.parse("package:" + activity.packageName),
            ),
        )
    }

    private fun open(activity: Activity, intent: Intent): Boolean =
        try {
            activity.startActivity(intent)
            true
        } catch (_: Exception) {
            false
        }
}
