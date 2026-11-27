package ru.jkh.vpn

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.net.TrafficStats
import android.net.VpnService
import android.os.BatteryManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.File

/// Точка входа Android: связывает Dart (MethodChannel `ru.jkh.vpn/native`)
/// с системной VPN-службой [JkhVpnService].
class MainActivity : FlutterActivity() {
    private val channel = "ru.jkh.vpn/native"
    private var pendingOptions: JSONObject? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connect" -> {
                        val name = call.argument<String>("name") ?: ""
                        val configText = call.argument<String>("config") ?: "{}"
                        val killSwitch = call.argument<Boolean>("killSwitch") ?: false
                        val options = try {
                            JSONObject()
                                .put("name", name)
                                .put("config", JSONObject(configText))
                                .put("killSwitch", killSwitch)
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
                    else -> result.notImplemented()
                }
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
        if (requestCode == REQUEST_VPN && resultCode == Activity.RESULT_OK) {
            pendingOptions?.let { startTunnel(it) }
            pendingOptions = null
        }
    }

    companion object {
        private const val REQUEST_VPN = 24

        private var startedAt = 0L
        private var startedCharge = 0
        private var lastNetAt = 0L
        private var lastNetRx = 0L
        private var lastNetTx = 0L

        fun sampleMetrics(context: Context, connected: Boolean): Map<String, Any?> {
            val now = android.os.SystemClock.elapsedRealtime()
            val battery = context.getSystemService(BatteryManager::class.java)
            val onBattery = battery != null && !battery.isCharging
            val charge = battery
                ?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CHARGE_COUNTER)
                ?: Int.MIN_VALUE
            val capacity = battery
                ?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
                ?: Int.MIN_VALUE

            var rate: Double? = null
            if (!connected || !onBattery || charge <= 0 || capacity <= 0 || capacity > 100) {
                startedAt = 0
            } else if (startedAt == 0L || charge > startedCharge) {
                startedAt = now
                startedCharge = charge
            } else if (now - startedAt >= 300_000 && startedCharge > charge) {
                rate = (startedCharge - charge) * capacity * 3_600_000.0 / (charge * (now - startedAt))
            }

            val memory = if (connected) JkhVpnService.memoryBytes() else null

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
                "memory" to memory,
                "onBattery" to onBattery,
                "batteryRate" to rate,
                "downloadBps" to downloadBps,
                "uploadBps" to uploadBps,
            )
        }
    }
}
