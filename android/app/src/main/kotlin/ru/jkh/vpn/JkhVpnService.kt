package ru.jkh.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.VpnService
import android.os.ParcelFileDescriptor
import android.util.Base64
import libXray.DialerController
import libXray.LibXray
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.ServerSocket
import java.net.URL
import java.util.UUID
import java.util.concurrent.Executors
import java.util.regex.Pattern

/// Системная VPN-служба: поднимает TUN-интерфейс и запускает Xray-core (libXray).
class JkhVpnService : VpnService() {
    companion object {
        private const val ACTION_START = "ru.jkh.vpn.START"
        private const val ACTION_STOP = "ru.jkh.vpn.STOP"
        private const val DNS = "1.1.1.1"
        private const val NOTIFICATION_ID = 5401

        private val GEOIP = Pattern.compile("geoip:|(?:ext|ext-ip):geoip\\.dat:")
        private val GEOSITE = Pattern.compile("geosite:|(?:ext|ext-domain|ext-site):geosite\\.dat:")

        private val CORE = Executors.newSingleThreadExecutor()

        @Volatile private var state = "idle"
        @Volatile private var activeName: String? = null
        @Volatile private var lastError: String? = null
        @Volatile private var activeService: JkhVpnService? = null
        @Volatile private var protectorRegistered = false

        @Volatile var memoryPort = 0
        @Volatile var memoryPassword = ""

        private var pending: JSONObject? = null
        private var onConnect: ((Map<String, Any?>?, String?) -> Unit)? = null
        private var onDisconnect: ((Map<String, Any?>?, String?) -> Unit)? = null

        fun status(): Map<String, Any?> = mapOf(
            "state" to state,
            "serverName" to activeName,
            "error" to lastError,
        )

        fun coreVersion(): String? = try {
            val envelope = LibXray.invoke(
                JSONObject().put("apiVersion", 3).put("method", "xrayVersion").toString(),
            )
            JSONObject(envelope).getJSONObject("data").getString("version")
        } catch (e: Exception) {
            null
        }

        fun memoryBytes(): Long? {            val port = memoryPort
            val password = memoryPassword
            if (port <= 0 || password.isEmpty() || state != "connected") return null
            return try {
                val proxy = Proxy(Proxy.Type.HTTP, InetSocketAddress("127.0.0.1", port))
                val connection =
                    URL("http://127.0.0.1/debug/vars").openConnection(proxy) as HttpURLConnection
                connection.instanceFollowRedirects = false
                connection.connectTimeout = 900
                connection.readTimeout = 1200
                val credentials = Base64.encodeToString(
                    "jkh:$password".toByteArray(Charsets.UTF_8),
                    Base64.NO_WRAP,
                )
                connection.setRequestProperty("Proxy-Authorization", "Basic $credentials")
                val body = connection.inputStream.bufferedReader().use { it.readText() }
                connection.disconnect()
                val alloc = JSONObject(body).getJSONObject("memstats").getLong("Alloc")
                if (alloc >= 0) alloc else null
            } catch (e: Exception) {
                null
            }
        }

        @Synchronized
        fun connect(context: Context, options: JSONObject, result: (Map<String, Any?>?, String?) -> Unit) {
            if (state != "idle") {
                result(null, "Сначала отключите текущий VPN.")
                return
            }
            state = "connecting"
            lastError = null
            pending = options
            onConnect = result
            try {
                context.startService(
                    Intent(context, JkhVpnService::class.java).setAction(ACTION_START),
                )
            } catch (e: RuntimeException) {
                pending = null
                finishStart("Не удалось запустить службу VPN.")
            }
        }

        @Synchronized
        fun disconnect(context: Context, result: (Map<String, Any?>?, String?) -> Unit) {
            if (state == "idle") {
                result(status(), null)
                return
            }
            if (state == "disconnecting") {
                result(null, "VPN уже отключается.")
                return
            }
            state = "disconnecting"
            onDisconnect = result
            try {
                context.startService(
                    Intent(context, JkhVpnService::class.java).setAction(ACTION_STOP),
                )
            } catch (e: RuntimeException) {
                state = "connected"
                onDisconnect = null
                result(null, "Не удалось остановить службу VPN.")
            }
        }

        @Synchronized
        private fun finishStart(error: String?) {
            if (state != "disconnecting") state = if (error == null) "connected" else "idle"
            lastError = error
            val cb = onConnect
            onConnect = null
            cb?.invoke(status(), error)
        }

        @Synchronized
        private fun finishStop(error: String?) {
            state = "idle"
            activeName = null
            lastError = error
            val startCb = onConnect
            val stopCb = onDisconnect
            onConnect = null
            onDisconnect = null
            pending = null
            startCb?.invoke(null, error ?: "Подключение отменено.")
            stopCb?.invoke(status(), null)
        }
    }

    private var tun: ParcelFileDescriptor? = null
    private var coreRunning = false
    private var resolverRunning = false

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                var options: JSONObject? = null
                synchronized(JkhVpnService::class.java) {
                    options = pending
                    pending = null
                }
                try {
                    CORE.execute { start(options) }
                } catch (e: RuntimeException) {
                    finishStart("Android не разрешил запустить службу VPN.")
                    stopSelf()
                }
            }
            ACTION_STOP -> CORE.execute { shutdown(null) }
            else -> stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun start(options: JSONObject?) {
        try {
            if (options == null) throw IOException("Нет конфигурации VPN.")
            val config = options.getJSONObject("config")
            val connectivity = getSystemService(ConnectivityManager::class.java)
            val network: Network? = connectivity.activeNetwork
            val properties: LinkProperties? = network?.let { connectivity.getLinkProperties(it) }
            var upstream = "$DNS:53"
            if (properties != null && properties.dnsServers.isNotEmpty()) {
                val host = properties.dnsServers[0].hostAddress
                if (host != null) upstream = if (host.contains(":")) "[$host]:53" else "$host:53"
            }
            val builder = Builder()
                .setSession("Jkh")
                .setMtu(1500)
                .addAddress("172.28.57.1", 30)
                .addAddress("fd56:5348:4152::1", 64)
                .addDnsServer(DNS)
                .addRoute("0.0.0.0", 0)
                .addRoute("::", 0)
            // Kill switch: блокировать трафик, который не идёт через VPN,
            // чтобы при обрыве не утёк реальный IP.
            if (options.optBoolean("killSwitch")) {
                builder.setBlocking(true)
            }
            try {
                builder.addDisallowedApplication(packageName)
            } catch (e: PackageManager.NameNotFoundException) {
                throw IOException("Не удалось настроить сеть Jkh.")
            }
            val established = builder.establish()
            if (established == null) throw IOException("Android не создал VPN-интерфейс.")
            tun = established
            activeService = this

            val protector = DialerController { fd -> protect(fd.toInt()) }
            if (!protectorRegistered) {
                LibXray.registerDialerController { fd ->
                    val service = activeService
                    service != null && service.protect(fd.toInt())
                }
                protectorRegistered = true
            }
            LibXray.setDNS(protector, upstream)
            resolverRunning = true

            val env = JSONObject().put("xray.tun.fd", tun!!.fd.toString())
            val geodata = File(filesDir, "geodata")
            val profile = config.toString()
            val needsGeoIp = GEOIP.matcher(profile).find()
            val needsGeoSite = GEOSITE.matcher(profile).find()
            if (needsGeoIp || needsGeoSite) {
                if (needsGeoIp) copyGeoData(geodata, "geoip.dat")
                if (needsGeoSite) copyGeoData(geodata, "geosite.dat")
                env.put("xray.location.asset", geodata.absolutePath)
            }
            config.put("env", env)
            try {
                injectMemoryMetrics(config)
            } catch (e: Exception) {
                memoryPort = 0
                memoryPassword = ""
            }
            invoke("runXray", JSONObject().put("xrayJson", config.toString()))
            coreRunning = true
            activeName = options.getString("name")
            finishStart(null)
        } catch (e: Exception) {
            cleanup()
            finishStart(e.message ?: "Не удалось запустить Xray на Android.")
            stopSelf()
        }
    }

    private fun copyGeoData(directory: File, asset: String) {
        val target = File(directory, asset)
        if (target.isFile) return
        if (!directory.isDirectory && !directory.mkdirs()) {
            throw IOException("Не удалось подготовить базы маршрутизации Xray.")
        }
        val partial = File(directory, "$asset.part")
        assets.open(asset).use { source ->
            FileOutputStream(partial).use { output ->
                val buffer = ByteArray(32768)
                var count = source.read(buffer)
                while (count != -1) {
                    output.write(buffer, 0, count)
                    count = source.read(buffer)
                }
            }
        }
        if (!partial.renameTo(target)) throw IOException("Не удалось сохранить базу маршрутизации Xray.")
    }

    private fun injectMemoryMetrics(config: JSONObject) {
        val tag = "jkh-core-memory"
        val metricsTag = "jkh-local-metrics"
        val socket = ServerSocket()
        socket.bind(InetSocketAddress("127.0.0.1", 0))
        val port = socket.localPort
        socket.close()
        val password = UUID.randomUUID().toString()
        memoryPort = port
        memoryPassword = password

        config.getJSONArray("inbounds").put(
            JSONObject()
                .put("tag", tag)
                .put("listen", "127.0.0.1")
                .put("port", port)
                .put("protocol", "http")
                .put("settings", JSONObject().put("accounts", JSONArray()
                    .put(JSONObject().put("user", "jkh").put("pass", password)))),
        )
        config.put("metrics", JSONObject().put("tag", metricsTag))

        var routing = config.optJSONObject("routing")
        if (routing == null) {
            routing = JSONObject()
            config.put("routing", routing)
        }
        val existing = routing.optJSONArray("rules")
        val rules = JSONArray().put(
            JSONObject()
                .put("type", "field")
                .put("inboundTag", JSONArray().put(tag))
                .put("outboundTag", metricsTag),
        )
        if (existing != null) {
            for (i in 0 until existing.length()) rules.put(existing.get(i))
        }
        routing.put("rules", rules)
    }

    private fun invoke(method: String, payload: JSONObject?) {
        val request = JSONObject().put("apiVersion", 3).put("method", method)
        if (payload != null) request.put("payload", payload)
        val response = JSONObject(LibXray.invoke(request.toString()))
        if (!response.optBoolean("success")) throw IOException("Xray не принял конфигурацию сервера.")
    }

    private fun cleanup() {
        if (coreRunning) {
            try { invoke("stopXray", null) } catch (e: Exception) { }
            coreRunning = false
        }
        if (resolverRunning) {
            try { LibXray.resetDNS() } catch (e: Exception) { }
            resolverRunning = false
        }
        try { tun?.close() } catch (e: Exception) { }
        tun = null
        if (activeService === this) activeService = null
        memoryPort = 0
        memoryPassword = ""
    }

    private fun shutdown(error: String?) {
        cleanup()
        finishStop(error)
        stopSelf()
    }

    private fun notification(description: String?): Notification {
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(
                NotificationChannel("jkh-vpn", "VPN Jkh", NotificationManager.IMPORTANCE_LOW),
            )
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this, 1, Intent(this, JkhVpnService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(this, "jkh-vpn")
            .setSmallIcon(android.R.drawable.ic_lock_lock)
            .setContentTitle("Jkh")
            .setContentText(description ?: "VPN")
            .setContentIntent(open)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Отключить", stop).build())
            .build()
    }

    override fun onRevoke() {
        CORE.execute { shutdown("Android отозвал разрешение VPN.") }
    }

    override fun onDestroy() {
        CORE.execute { if (tun != null) shutdown("Системная служба VPN остановлена.") }
        super.onDestroy()
    }
}
