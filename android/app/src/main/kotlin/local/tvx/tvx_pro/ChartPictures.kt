package local.tvx.tvx_pro

import android.Manifest
import android.app.Activity
import android.content.ContentValues
import android.content.pm.PackageManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** App-owned PNG writes only; other document exports keep their existing picker. */
class ChartPictures(private val activity: Activity) : MethodChannel.MethodCallHandler {
    companion object { const val PERMISSION_REQUEST = 4817 }
    private data class Save(val name: String, val bytes: ByteArray, val result: MethodChannel.Result)
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var permissionSave: Save? = null
    private var closed = false

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "saveChartImage") { result.notImplemented(); return }
        val name = call.argument<String>("name")
        val bytes = call.argument<ByteArray>("bytes")
        if (name == null || !Regex("[A-Za-z0-9_-]+\\.png").matches(name) ||
            bytes == null || bytes.isEmpty()) {
            result.error("invalid_image", "A PNG filename and nonempty image are required", null)
            return
        }
        if (closed) { result.error("unavailable", "Activity closed", null); return }
        val save = Save(name, bytes, result)
        if (Build.VERSION.SDK_INT <= 28 &&
            activity.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED) {
            if (permissionSave != null) {
                result.error("busy", "A Pictures permission request is already pending", null)
                return
            }
            permissionSave = save
            activity.requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE), PERMISSION_REQUEST)
        } else write(save)
    }

    fun onPermissionResult(request: Int, grants: IntArray): Boolean {
        if (request != PERMISSION_REQUEST) return false
        val save = permissionSave ?: return true
        permissionSave = null
        if (grants.isNotEmpty() && grants[0] == PackageManager.PERMISSION_GRANTED) write(save)
        else save.result.error("permission_denied", "Pictures storage permission was denied", null)
        return true
    }

    @Suppress("DEPRECATION")
    private fun write(save: Save) {
        worker.execute {
            val resolver = activity.applicationContext.contentResolver
            var uri: android.net.Uri? = null
            var legacyFile: File? = null
            try {
                val values = ContentValues().apply {
                    put(MediaStore.Images.Media.DISPLAY_NAME, save.name)
                    put(MediaStore.Images.Media.MIME_TYPE, "image/png")
                    if (Build.VERSION.SDK_INT >= 29) {
                        put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES)
                        put(MediaStore.Images.Media.IS_PENDING, 1)
                    } else {
                        val directory = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES)
                        check(directory.isDirectory || directory.mkdirs()) { "Pictures directory unavailable" }
                        // Reserve a unique file, never overwrite an existing picture.
                        val stem = save.name.removeSuffix(".png")
                        var candidate = File(directory, save.name)
                        var suffix = 1
                        while (!candidate.createNewFile()) candidate = File(directory, "$stem-${suffix++}.png")
                        legacyFile = candidate
                        put(MediaStore.Images.Media.DATA, candidate.absolutePath)
                    }
                }
                val image = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
                    ?: error("Could not create Pictures entry")
                uri = image
                val stream = resolver.openOutputStream(image, "w") ?: error("Could not open Pictures image")
                stream.use { it.write(save.bytes) }
                if (Build.VERSION.SDK_INT >= 29) {
                    val published = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
                    check(resolver.update(image, published, null, null) == 1) { "Could not publish Pictures image" }
                }
                main.post { save.result.success(image.toString()) }
            } catch (error: Exception) {
                // Do not leave a partial or permanently pending picture after an I/O failure.
                try { uri?.let { resolver.delete(it, null, null) } } catch (_: Exception) { }
                try { legacyFile?.delete() } catch (_: Exception) { }
                main.post { save.result.error("pictures_save_failed", error.message ?: "Pictures write failed", null) }
            }
        }
    }

    fun close() {
        closed = true
        permissionSave?.result?.error("cancelled", "Activity closed before permission completed", null)
        permissionSave = null
        // Already accepted writes finish on their worker, without blocking the UI thread.
        worker.shutdown()
    }
}
