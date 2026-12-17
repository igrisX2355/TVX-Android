package local.tvx.tvx_pro

import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    private var chartPictures: ChartPictures? = null
    override fun configureFlutterEngine(flutterEngine: io.flutter.embedding.engine.FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        chartPictures = ChartPictures(this)
        io.flutter.plugin.common.MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tvx/media")
            .setMethodCallHandler(chartPictures)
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
