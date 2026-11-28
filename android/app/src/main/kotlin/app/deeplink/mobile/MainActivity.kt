package app.deeplink.mobile

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private var pendingSave: Pair<File, MethodChannel.Result>? = null
    private val saveRequest = 7421
    private var notifications: AppNotifications? = null
    private var picker: PickerChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.deeplink.mobile/documents")
            .setMethodCallHandler { call, result ->
                val source = cacheFile(call.argument<String>("source"))
                if (source == null) {
                    result.error("invalid_source", "The temporary file is unavailable.", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "save" -> saveDocument(source, call.argument<String>("name"), result)
                    "pdfPage" -> renderPdf(source, call.argument<Int>("index") ?: 0, result)
                    else -> result.notImplemented()
                }
            }
        // Notification channels are created once per process; creating them again is a no-op.
        NotificationChannels.ensure(this)
        val notificationBridge = AppNotifications(this)
        notifications = notificationBridge
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AppNotifications.CHANNEL)
            .setMethodCallHandler { call, result -> notificationBridge.onMethodCall(call, result) }
        val pickerBridge = PickerChannel(this)
        picker = pickerBridge
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PickerChannel.CHANNEL)
            .setMethodCallHandler { call, result -> pickerBridge.onMethodCall(call, result) }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        notifications?.onRequestPermissionsResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        notifications?.dispose()
        notifications = null
        picker?.dispose()
        picker = null
        super.onDestroy()
    }

    private fun cacheFile(path: String?): File? {
        if (path == null) return null
        return runCatching { File(path).canonicalFile }.getOrNull()?.takeIf {
            val directory = it.parentFile
            it.isFile && directory != null && directory.parentFile == cacheDir.canonicalFile &&
                directory.name.startsWith("deeplink-file-") && it.name == "data"
        }
    }

    private fun saveDocument(file: File, requestedName: String?, result: MethodChannel.Result) {
        if (pendingSave != null) {
            result.error("busy", "A document picker is already open.", null)
            return
        }
        val name = requestedName?.replace(Regex("[/\\\\\\p{Cntrl}]"), "_")?.take(180)
            ?.takeUnless(String::isBlank) ?: "Deeplink download"
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "application/octet-stream"
            putExtra(Intent.EXTRA_TITLE, name)
        }
        pendingSave = file to result
        try {
            startActivityForResult(intent, saveRequest)
        } catch (_: Exception) {
            pendingSave = null
            result.error("picker_failed", "The system file picker could not open.", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        // The media picker owns its own request code; forward before the save-only early return.
        picker?.onActivityResult(requestCode, resultCode, data)
        if (requestCode != saveRequest) return
        val (file, result) = pendingSave ?: return
        pendingSave = null
        val destination = data?.data
        if (resultCode != Activity.RESULT_OK || destination == null) {
            result.success(false)
            return
        }
        Thread {
            try {
                val output = contentResolver.openOutputStream(destination, "wt")
                    ?: error("Destination not writable")
                output.use { sink -> file.inputStream().use { it.copyTo(sink) } }
                runOnUiThread { result.success(true) }
            } catch (_: Exception) {
                runOnUiThread { result.error("save_failed", "Unable to save the document.", null) }
            }
        }.start()
    }

    private fun renderPdf(file: File, index: Int, result: MethodChannel.Result) {
        Thread {
            try {
                val payload = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
                    PdfRenderer(fd).use { renderer ->
                        renderer.openPage(index).use { page ->
                            val scale = (1440.0 / maxOf(page.width, page.height)).coerceAtMost(3.0)
                            val bitmap = Bitmap.createBitmap(
                                (page.width * scale).roundToInt().coerceAtLeast(1),
                                (page.height * scale).roundToInt().coerceAtLeast(1),
                                Bitmap.Config.ARGB_8888,
                            )
                            try {
                                bitmap.eraseColor(Color.WHITE)
                                page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                                val encoded = ByteArrayOutputStream().use { output ->
                                    bitmap.compress(Bitmap.CompressFormat.PNG, 100, output)
                                    output.toByteArray()
                                }
                                mapOf("bytes" to encoded, "count" to renderer.pageCount)
                            } finally {
                                bitmap.recycle()
                            }
                        }
                    }
                }
                runOnUiThread { result.success(payload) }
            } catch (_: Exception) {
                runOnUiThread { result.error("pdf_failed", "Unable to open this PDF page.", null) }
            }
        }.start()
    }
}
