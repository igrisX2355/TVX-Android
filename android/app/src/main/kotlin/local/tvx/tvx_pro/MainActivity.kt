package local.tvx.tvx_pro

import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var chartPictures: ChartPictures? = null
    override fun configureFlutterEngine(flutterEngine: io.flutter.embedding.engine.FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        chartPictures = ChartPictures(this)
        io.flutter.plugin.common.MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tvx/media")
            .setMethodCallHandler(chartPictures)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tvx/external")
            .setMethodCallHandler { call, result ->
                if (call.method != "openUrl") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val url = call.arguments as? String
                if (url.isNullOrBlank()) {
                    result.error("INVALID_URL", "A URL is required", null)
                    return@setMethodCallHandler
                }
                try {
                    startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                    result.success(null)
                } catch (error: Exception) {
                    result.error("NO_HANDLER", error.message, null)
                }
            }
        PinePlugin.register(flutterEngine, applicationContext)
        DukaNodePlugin.register(flutterEngine, applicationContext)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        chartPictures?.onPermissionResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        chartPictures?.close()
        chartPictures = null
        super.onDestroy()
    }
}
