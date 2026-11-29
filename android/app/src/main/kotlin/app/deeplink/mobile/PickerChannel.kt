package app.deeplink.mobile

import android.app.Activity
import android.content.ContentResolver
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.lang.ref.WeakReference
import java.util.Locale
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/**
 * Platform side of the `app.deeplink/picker` method channel.
 *
 * Mirrors `lib/platform/media_picker.dart`. Picks images / arbitrary files through the
 * Storage Access Framework (`ACTION_OPEN_DOCUMENT`), copies them into the app private
 * `filesDir/attachments` directory and answers with
 * `[{path, name, mime, bytes}]`. Images are re-encoded as JPEG, downscaled to `maxEdge`
 * and shrunk until they fit `maxBytes`.
 *
 * Every failure path answers with an empty list instead of an error so the Dart facade
 * (and the chat UI behind it) can never crash on a picker problem.
 */
internal class PickerChannel(activity: Activity) {
    companion object {
        const val CHANNEL = "app.deeplink/picker"

        /** Must not collide with the document save (7421) or permission (7431) codes. */
        private const val REQUEST_PICK = 7441

        private const val DIRECTORY = "attachments"

        /** Where picked archives wait while they are imported. */
        private const val ARCHIVE_DIRECTORY = "imports"

        /** Files above this size are skipped without being copied. */
        private const val MAX_FILE_BYTES = 20L * 1024L * 1024L

        private const val JPEG_QUALITY = 82
        private const val JPEG_QUALITY_RETRY = 75
        private const val DOWNSCALE_STEPS = 3
        private const val MIN_EDGE = 16

        private val EMPTY: List<Map<String, Any?>> = emptyList()
    }

    private enum class Kind { IMAGES, FILES, ARCHIVE }

    /** One in-flight picker; only a single system dialog can be open at a time. */
    private class Pending(
        val kind: Kind,
        val max: Int,
        val maxEdge: Int,
        val maxBytes: Int,
        val result: MethodChannel.Result,
    )

    private val activityRef = WeakReference(activity)

    /**
     * Image decoding is memory hungry, so calls are handled one after another on a
     * single worker thread instead of a pool. Daemon threads keep the process free to
     * exit while a copy is still running.
     */
    private val worker: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "deeplink-picker").apply { setDaemon(true) }
    }

    private var pending: Pending? = null

    fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val kind = when (call.method) {
            "pickImages" -> Kind.IMAGES
            "pickFiles" -> Kind.FILES
            "pickArchive" -> Kind.ARCHIVE
            else -> {
                result.notImplemented()
                return
            }
        }
        val activity = activityRef.get() ?: run {
            result.success(EMPTY)
            return
        }
        if (pending != null) {
            // A dialog is already open; refuse politely instead of stacking results.
            result.success(EMPTY)
            return
        }
        val operation = Pending(
            kind = kind,
            max = intArgument(call, "max", 6).coerceIn(1, 20),
            maxEdge = intArgument(call, "maxEdge", 1600).coerceIn(MIN_EDGE, 8192),
            maxBytes = intArgument(call, "maxBytes", 900 * 1024).coerceAtLeast(0),
            result = result,
        )
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = when (kind) {
                Kind.IMAGES -> "image/*"
                Kind.ARCHIVE -> "application/zip"
                Kind.FILES -> "*/*"
            }
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, kind != Kind.ARCHIVE)
        }
        pending = operation
        try {
            activity.startActivityForResult(intent, REQUEST_PICK)
        } catch (_: Exception) {
            // No documents UI on this device / activity not in a launchable state.
            pending = null
            result.success(EMPTY)
        }
    }

    /** Forwarded from [MainActivity.onActivityResult] after its `super` call. */
    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != REQUEST_PICK) return
        val operation = pending ?: return
        pending = null
        val activity = activityRef.get()
        if (activity == null) {
            respond(operation, EMPTY)
            return
        }
        val uris = selectedUris(resultCode, data, operation.max)
        if (uris.isEmpty()) {
            respond(operation, EMPTY)
            return
        }
        worker.execute { deliver(activity, operation, uris) }
    }

    fun dispose() {
        worker.shutdownNow()
        val operation = pending ?: return
        pending = null
        respond(operation, EMPTY)
    }

    /**
     * Copies every selection, skipping the ones that cannot be read, then answers once
     * with whatever succeeded. Runs on [worker]; the reply happens on the UI thread.
     */
    private fun deliver(activity: Activity, operation: Pending, uris: List<Uri>) {
        val items = ArrayList<Map<String, Any?>>(uris.size)
        try {
            for (uri in uris) {
                val item = try {
                    when (operation.kind) {
                        Kind.IMAGES -> saveImage(activity, uri, operation.maxEdge, operation.maxBytes)
                        Kind.FILES -> saveFile(activity, uri)
                        Kind.ARCHIVE -> saveArchive(activity, uri)
                    }
                } catch (_: OutOfMemoryError) {
                    null
                } catch (_: Exception) {
                    null
                }
                if (item != null) items.add(item)
            }
        } finally {
            respond(operation, items)
        }
    }

    private fun respond(operation: Pending, items: List<Map<String, Any?>>) {
        val activity = activityRef.get()
        val reply = Runnable {
            try {
                operation.result.success(items)
            } catch (_: Exception) {
                // The engine went away; nothing left to answer to.
            }
        }
        if (activity == null) {
            reply.run()
        } else {
            activity.runOnUiThread(reply)
        }
    }

    private fun selectedUris(resultCode: Int, data: Intent?, max: Int): List<Uri> {
        if (resultCode != Activity.RESULT_OK || data == null) return emptyList()
        val uris = LinkedHashSet<Uri>()
        val clip = data.clipData
        if (clip != null) {
            for (index in 0 until clip.itemCount) {
                val uri = clip.getItemAt(index)?.uri ?: continue
                uris.add(uri)
            }
        } else {
            data.data?.let(uris::add)
        }
        return uris.take(max)
    }

    private fun saveImage(activity: Activity, uri: Uri, maxEdge: Int, maxBytes: Int): Map<String, Any?>? {
        val resolver = activity.contentResolver
        val sourceMime = resolver.getType(uri)
        val bounds = readBounds(resolver, uri) ?: return null
        if (bounds.first <= 0 || bounds.second <= 0) return null
        val decoded = decode(resolver, uri, sampleSize(bounds.first, bounds.second, maxEdge)) ?: return null
        var bitmap: Bitmap? = null
        try {
            var working = orient(resolver, uri, decoded)
            working = scaleToEdge(working, maxEdge)
            if (mayHaveAlpha(sourceMime)) working = flattenAlpha(working)
            bitmap = working
            val payload = compress(working, maxBytes) ?: return null
            val file = File(attachmentsDir(activity), UUID.randomUUID().toString() + ".jpg")
            try {
                FileOutputStream(file).use { it.write(payload) }
            } catch (error: Exception) {
                // Never leave a half written attachment behind.
                file.delete()
                throw error
            }
            val name = entryOf(resolver, uri)?.name?.takeIf(String::isNotBlank)
                ?: "image_" + System.currentTimeMillis()
            // The file on disk is a JPEG whatever the source format was, so the mime has
            // to describe the bytes we return, not the original selection.
            return mapOf(
                "path" to file.absolutePath,
                "name" to name,
                "mime" to "image/jpeg",
                "bytes" to file.length().toInt(),
            )
        } finally {
            bitmap?.recycle()
        }
    }

    private fun saveFile(activity: Activity, uri: Uri): Map<String, Any?>? {
        val resolver = activity.contentResolver
        val entry = entryOf(resolver, uri)
        val knownSize = entry?.size
        // Skip oversized files before copying a single byte.
        if (knownSize != null && knownSize > MAX_FILE_BYTES) return null
        val mime = resolver.getType(uri)?.takeIf(String::isNotBlank)
            ?: guessMime(entry?.name)
            ?: "application/octet-stream"
        val file = File(
            attachmentsDir(activity),
            UUID.randomUUID().toString() + "." + extensionFor(entry?.name, mime),
        )
        var copied = 0L
        try {
            val input = resolver.openInputStream(uri) ?: return null
            input.use { source ->
                FileOutputStream(file).use { sink ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        val read = source.read(buffer)
                        if (read <= 0) break
                        copied += read
                        // The provider may under-report the size, so the cap is enforced
                        // while streaming as well.
                        if (copied > MAX_FILE_BYTES) break
                        sink.write(buffer, 0, read)
                    }
                }
            }
            if (copied <= 0L || copied > MAX_FILE_BYTES) {
                file.delete()
                return null
            }
            return mapOf(
                "path" to file.absolutePath,
                "name" to (entry?.name?.takeIf(String::isNotBlank) ?: "file_" + System.currentTimeMillis()),
                "mime" to mime,
                "bytes" to copied.toInt(),
            )
        } catch (_: Exception) {
            file.delete()
            return null
        }
    }

    /**
     * Copies a picked archive into `filesDir/imports` with **no size cap**: the history
     * importer streams the ZIP from here, so the copy must not truncate it. The file is
     * removed by the Dart side once the import is over.
     */
    private fun saveArchive(activity: Activity, uri: Uri): Map<String, Any?>? {
        val resolver = activity.contentResolver
        val entry = entryOf(resolver, uri)
        val name = entry?.name?.takeIf(String::isNotBlank)
            ?: "archive_" + System.currentTimeMillis()
        val mime = resolver.getType(uri)?.takeIf(String::isNotBlank) ?: "application/zip"
        val directory = File(activity.filesDir, ARCHIVE_DIRECTORY)
        if (!directory.isDirectory) directory.mkdirs()
        val file = File(
            directory,
            UUID.randomUUID().toString() + "-" + name.replace(Regex("[^\\w.\\-]+"), "_").take(80),
        )
        var copied = 0L
        try {
            val input = resolver.openInputStream(uri) ?: return null
            input.use { source ->
                FileOutputStream(file).use { sink ->
                    val buffer = ByteArray(256 * 1024)
                    while (true) {
                        val read = source.read(buffer)
                        if (read <= 0) break
                        copied += read
                        sink.write(buffer, 0, read)
                    }
                }
            }
            if (copied <= 0L) {
                file.delete()
                return null
            }
            return mapOf(
                "path" to file.absolutePath,
                "name" to name,
                "mime" to mime,
                "bytes" to copied,
            )
        } catch (_: Exception) {
            file.delete()
            return null
        }
    }

    private fun attachmentsDir(activity: Activity): File {
        val directory = File(activity.filesDir, DIRECTORY)
        if (!directory.isDirectory) directory.mkdirs()
        return directory
    }

    private fun readBounds(resolver: ContentResolver, uri: Uri): Pair<Int, Int>? = try {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
        options.outWidth to options.outHeight
    } catch (_: Exception) {
        null
    }

    private fun decode(resolver: ContentResolver, uri: Uri, sample: Int): Bitmap? = try {
        val options = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) }
    } catch (_: Exception) {
        null
    }

    /** Power of two sample factor that leaves the long edge just above [maxEdge]. */
    private fun sampleSize(width: Int, height: Int, maxEdge: Int): Int {
        var sample = 1
        var longest = maxOf(width, height)
        while (longest / 2 >= maxEdge && sample < 8) {
            sample *= 2
            longest /= 2
        }
        return sample
    }

    /** Applies the EXIF orientation so portrait shots are not returned sideways. */
    private fun orient(resolver: ContentResolver, uri: Uri, bitmap: Bitmap): Bitmap {
        val orientation = try {
            resolver.openInputStream(uri)?.use { stream ->
                ExifInterface(BufferedInputStream(stream)).getAttributeInt(
                    ExifInterface.TAG_ORIENTATION,
                    ExifInterface.ORIENTATION_NORMAL,
                )
            } ?: ExifInterface.ORIENTATION_NORMAL
        } catch (_: Exception) {
            // No EXIF (PNG / WebP / some providers): keep the decoded bitmap as is.
            ExifInterface.ORIENTATION_NORMAL
        }
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }

            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }

            else -> return bitmap
        }
        val oriented = Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
        if (oriented !== bitmap) bitmap.recycle()
        return oriented
    }

    /** Exact (non power of two) scale so the long edge lands on [maxEdge]. */
    private fun scaleToEdge(bitmap: Bitmap, maxEdge: Int): Bitmap {
        val longest = maxOf(bitmap.width, bitmap.height)
        if (maxEdge <= 0 || longest <= maxEdge) return bitmap
        val ratio = maxEdge.toFloat() / longest.toFloat()
        val width = maxOf(1, (bitmap.width * ratio).roundToInt())
        val height = maxOf(1, (bitmap.height * ratio).roundToInt())
        val scaled = Bitmap.createScaledBitmap(bitmap, width, height, true)
        if (scaled !== bitmap) bitmap.recycle()
        return scaled
    }

    private fun scaleBy(bitmap: Bitmap, factor: Float): Bitmap? {
        val width = (bitmap.width * factor).roundToInt()
        val height = (bitmap.height * factor).roundToInt()
        if (width < 1 || height < 1) return null
        return try {
            Bitmap.createScaledBitmap(bitmap, width, height, true)
        } catch (_: Exception) {
            null
        }
    }

    /**
     * JPEG has no alpha channel: transparent PNG / WebP pixels would turn black, so the
     * bitmap is composited onto white first.
     */
    private fun mayHaveAlpha(mime: String?): Boolean = when (mime?.lowercase(Locale.US)) {
        "image/png", "image/webp", "image/gif", "image/heic", "image/heif" -> true
        else -> false
    }

    private fun flattenAlpha(bitmap: Bitmap): Bitmap {
        val flattened = Bitmap.createBitmap(bitmap.width, bitmap.height, Bitmap.Config.ARGB_8888)
        Canvas(flattened).apply {
            drawColor(Color.WHITE)
            drawBitmap(bitmap, 0f, 0f, null)
        }
        bitmap.recycle()
        return flattened
    }

    /**
     * Encodes at quality 82, retries at 75, then keeps downscaling by a quarter until the
     * payload fits [maxBytes]. `maxBytes <= 0` means "no budget"; the smallest attempt is
     * returned if the budget cannot be met, so the caller still gets an image.
     */
    private fun compress(bitmap: Bitmap, maxBytes: Int): ByteArray? {
        var working = bitmap
        var owned = false
        try {
            var payload = encode(working, JPEG_QUALITY) ?: return null
            if (maxBytes <= 0 || payload.size <= maxBytes) return payload
            payload = encode(working, JPEG_QUALITY_RETRY) ?: return null
            var steps = 0
            while (payload.size > maxBytes && steps < DOWNSCALE_STEPS) {
                val next = scaleBy(working, 0.75f) ?: return payload
                if (next !== working) {
                    if (owned) working.recycle()
                    working = next
                    owned = true
                }
                payload = encode(working, JPEG_QUALITY_RETRY) ?: return payload
                steps++
            }
            return payload
        } finally {
            if (owned) working.recycle()
        }
    }

    private fun encode(bitmap: Bitmap, quality: Int): ByteArray? = try {
        ByteArrayOutputStream().use { output ->
            if (bitmap.compress(Bitmap.CompressFormat.JPEG, quality, output)) output.toByteArray() else null
        }
    } catch (_: Exception) {
        null
    }

    private class Entry(val name: String?, val size: Long?)

    private fun entryOf(resolver: ContentResolver, uri: Uri): Entry? = try {
        resolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null,
        )?.use { cursor ->
            if (!cursor.moveToFirst()) {
                null
            } else {
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                val name = if (nameIndex >= 0 && !cursor.isNull(nameIndex)) cursor.getString(nameIndex) else null
                val size = if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) cursor.getLong(sizeIndex) else null
                Entry(name, size)
            }
        }
    } catch (_: Exception) {
        null
    }

    private fun guessMime(name: String?): String? {
        val extension = name?.substringAfterLast('.', "")?.trim()?.lowercase(Locale.US)
        if (extension.isNullOrEmpty()) return null
        return try {
            MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
        } catch (_: Exception) {
            null
        }
    }

    private fun extensionFor(name: String?, mime: String?): String {
        val fromName = name?.substringAfterLast('.', "")?.trim()?.lowercase(Locale.US)
        if (fromName != null && fromName.length <= 8 && fromName.all { it.isLetterOrDigit() }) {
            return fromName
        }
        val fromMime = try {
            MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
        } catch (_: Exception) {
            null
        }
        if (!fromMime.isNullOrEmpty()) return fromMime
        return "bin"
    }

    private fun intArgument(call: MethodCall, key: String, fallback: Int): Int {
        val value = (call.arguments as? Map<*, *>)?.get(key) as? Number
        return value?.toInt() ?: fallback
    }
}
