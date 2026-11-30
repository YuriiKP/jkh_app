package ru.jkh.vpn

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.net.Uri
import android.net.TrafficStats
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File

/// Точка входа Android: связывает Dart (MethodChannel `ru.jkh.vpn/native`)
/// с системной VPN-службой [JkhVpnService].
class MainActivity : FlutterActivity() {
    private val channel = "ru.jkh.vpn/native"
    private var pendingOptions: JSONObject? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Android 13+: без этого разрешения уведомление VPN не покажется в шторке.
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_NOTIFICATIONS,
            )
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connect" -> {
                        val name = call.argument<String>("name") ?: ""
                        val configText = call.argument<String>("config") ?: "{}"
                        // Сплит-туннель: off / only (только выбранные) / except.
                        val splitMode = call.argument<String>("splitMode") ?: "off"
                        val splitApps = call.argument<List<String>>("splitApps") ?: emptyList()
                        // Каталог геофайлов провайдера (XRAY_LOCATION_ASSET):
                        // без него ядро не найдёт категории вроде geosite:torrent.
                        val assetDir = call.argument<String>("assetDir") ?: ""
                        val options = try {
                            JSONObject()
                                .put("name", name)
                                .put("config", JSONObject(configText))
                                .put("splitMode", splitMode)
                                .put("splitApps", JSONArray(splitApps))
                                .put("assetDir", assetDir)
                        } catch (e: Exception) {
                            result.error("bad_config", "Некорректная конфигурация.", null)
                            return@setMethodCallHandler
                        }
                        val consent = VpnService.prepare(this)
                        if (consent == null) {
                            startTunnel(options)
                            result.success(JkhVpnService.status())
                        } else {
                            pendingOptions = options
                            JkhVpnService.resetError()
                            startActivityForResult(consent, REQUEST_VPN)
                            result.success(mapOf("state" to "connecting", "serverName" to name))
                        }
                    }
                    "disconnect" -> {
                        JkhVpnService.disconnect(this) { value, error ->
                            result.success(
                                value ?: mapOf("state" to "idle", "error" to error),
                            )
                        }
                    }
                    "status" -> result.success(JkhVpnService.status())
                    "coreVersion" -> result.success(JkhVpnService.coreVersion())
                    "metrics" -> result.success(
                        sampleMetrics(this, JkhVpnService.status()["state"] == "connected"),
                    )
                    "installApk" -> {
                        installApk()
                        result.success(JkhVpnService.status())
                    }
                    // Список приложений для маршрутизации отдельных приложений.
                    "packages" -> result.success(installedPackages())
                    "packageIcon" -> {
                        val name = call.argument<String>("package") ?: ""
                        result.success(packageIcon(name))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun installedPackages(): List<Map<String, Any?>> {
        val manager = packageManager
        val apps = manager.getInstalledApplications(PackageManager.GET_META_DATA)
        val result = ArrayList<Map<String, Any?>>(apps.size)
        for (app in apps) {
            if (app.packageName == packageName) continue
            val label = try {
                manager.getApplicationLabel(app).toString()
            } catch (e: Exception) {
                app.packageName
            }
            result.add(
                mapOf(
                    "package" to app.packageName,
                    "label" to label,
                    "system" to ((app.flags and ApplicationInfo.FLAG_SYSTEM) != 0),
                ),
            )
        }
        result.sortBy { (it["label"] as? String)?.lowercase() ?: "" }
        return result
    }

    /// Иконка приложения в base64 PNG — грузится поштучно, когда строка видна.
    private fun packageIcon(name: String): String? {
        return try {
            val info = packageManager.getApplicationInfo(name, 0)
            val drawable = packageManager.getApplicationIcon(info)
            val size = (48 * resources.displayMetrics.density).toInt().coerceIn(48, 192)
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(canvas)
            val stream = ByteArrayOutputStream()
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, stream)
            bitmap.recycle()
            Base64.encodeToString(stream.toByteArray(), Base64.NO_WRAP)
        } catch (e: Exception) {
            null
        }
    }

    private fun startTunnel(options: JSONObject) {
        JkhVpnService.connect(this, options) { _, _ ->
            // Текущее состояние доступно через status().
        }
    }

    private fun installApk() {
        val apk = File(cacheDir, "update.apk")
        if (!apk.isFile) throw IllegalStateException("Загрузите обновление повторно.")
        if (!packageManager.canRequestPackageInstalls()) {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ),
            )
            throw IllegalStateException("Разрешите установку приложений для Jkh и нажмите «Установить» ещё раз.")
        }
        val uri = Uri.parse("content://$packageName.updates/update.apk")
        startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION),
        )
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_VPN) return
        val options = pendingOptions
        pendingOptions = null
        if (resultCode == Activity.RESULT_OK) {
            if (options != null) startTunnel(options)
        } else {
            // Отказ от разрешения VPN: иначе статус остался бы «connecting».
            JkhVpnService.refuse("Подключение отменено: нет разрешения на VPN.")
        }
    }

    companion object {
        private const val REQUEST_VPN = 24
        private const val REQUEST_NOTIFICATIONS = 25

        private var lastNetAt = 0L
        private var lastNetRx = 0L
        private var lastNetTx = 0L

        fun sampleMetrics(context: Context, connected: Boolean): Map<String, Any?> {
            val now = android.os.SystemClock.elapsedRealtime()

            // Скорость: разница счётчиков трафика приложения (в нём работает Xray).
            var downloadBps: Double? = null
            var uploadBps: Double? = null
            if (connected) {
                val uid = android.os.Process.myUid()
                val rx = TrafficStats.getUidRxBytes(uid)
                val tx = TrafficStats.getUidTxBytes(uid)
                if (rx >= 0 && tx >= 0) {
                    if (lastNetAt > 0 && now > lastNetAt && rx >= lastNetRx && tx >= lastNetTx) {
                        val dt = (now - lastNetAt) / 1000.0
                        downloadBps = (rx - lastNetRx) / dt
                        uploadBps = (tx - lastNetTx) / dt
                    }
                    lastNetRx = rx
                    lastNetTx = tx
                    lastNetAt = now
                }
            } else {
                lastNetAt = 0
            }

            return mapOf(
                "downloadBps" to downloadBps,
                "uploadBps" to uploadBps,
            )
        }
    }
}
