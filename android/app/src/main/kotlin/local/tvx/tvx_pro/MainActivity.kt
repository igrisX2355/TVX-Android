package local.tvx.tvx_pro

import android.content.Intent
import android.net.Uri
import android.util.Base64
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var chartPictures: ChartPictures? = null
    override fun configureFlutterEngine(flutterEngine: io.flutter.embedding.engine.FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        chartPictures = ChartPictures(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "tvx/session")
            .setMethodCallHandler { call, result ->
                val prefs = getSharedPreferences("tvx_session", MODE_PRIVATE)
                when (call.method) {
                    "readSession" -> try {
                        val activeId = prefs.getString("active", null)
                        val accountKeys = prefs.all.keys.filter { it.startsWith("account:") }
                        val selected = activeId?.let { prefs.getString("account:$it", null) }
                        val legacy = if (activeId == null && accountKeys.isEmpty()) prefs.getString("token", null) else null
                        val edit = prefs.edit()
                        prefs.all.keys.filter {
                            it.startsWith("meta:") || (it.startsWith("account:") && it != "account:$activeId")
                        }.forEach { edit.remove(it) }
                        if (selected == null) edit.remove("active")
                        if (legacy == null) edit.remove("token")
                        if (!edit.commit()) throw IllegalStateException("Could not migrate session")
                        val raw = selected ?: legacy
                        result.success(raw?.let {
                            val session = mutableMapOf("token" to decryptSession(it))
                            if (selected != null && activeId != null) session["id"] = activeId
                            session
                        })
                    } catch (error: Exception) { result.error("SESSION_READ", "Could not read saved session", null) }
                    "writeSession" -> try {
                        val args = call.arguments as? Map<*, *> ?: throw IllegalArgumentException("Account data required")
                        val id = args["id"] as? String ?: throw IllegalArgumentException("Account id required")
                        val token = args["token"] as? String ?: throw IllegalArgumentException("Token required")
                        require(id.matches(Regex("[A-Za-z0-9_-]{1,128}")))
                        val encrypted = encryptSession(token)
                        val edit = prefs.edit().remove("token")
                        prefs.all.keys.filter { it.startsWith("account:") || it.startsWith("meta:") }.forEach { edit.remove(it) }
                        if (!edit.putString("account:$id", encrypted).putString("active", id).commit()) throw IllegalStateException("Could not save account session")
                        result.success(null)
                    } catch (error: Exception) { result.error("SESSION_WRITE", "Could not save session", null) }
                    "clearSession" -> try {
                        val edit = prefs.edit().remove("active").remove("token")
                        prefs.all.keys.filter { it.startsWith("account:") || it.startsWith("meta:") }.forEach { edit.remove(it) }
                        if (!edit.commit()) throw IllegalStateException("Could not remove session")
                        result.success(null)
                    } catch (error: Exception) { result.error("SESSION_REMOVE", "Could not remove session", null) }
                    else -> result.notImplemented()
                }
            }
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

    private fun sessionKey(): SecretKey {
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey("tvx_session_key", null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        generator.init(KeyGenParameterSpec.Builder("tvx_session_key", KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).setRandomizedEncryptionRequired(true).build())
        return generator.generateKey()
    }

    private fun encryptSession(token: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, sessionKey())
        return Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" +
            Base64.encodeToString(cipher.doFinal(token.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
    }

    private fun decryptSession(raw: String): String {
        val parts = raw.split(":", limit = 2)
        require(parts.size == 2)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, sessionKey(), GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)))
        return String(cipher.doFinal(Base64.decode(parts[1], Base64.NO_WRAP)), Charsets.UTF_8)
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
