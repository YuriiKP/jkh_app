package ru.jkh.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.TrafficStats
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.SystemClock
import libXray.DialerController
import libXray.LibXray
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.util.Locale
import java.util.concurrent.Executors
import java.util.regex.Pattern

/// Системная VPN-служба: поднимает TUN-интерфейс и запускает Xray-core (libXray).
class JkhVpnService : VpnService() {
    companion object {
        private const val ACTION_START = "ru.jkh.vpn.START"
        private const val ACTION_STOP = "ru.jkh.vpn.STOP"
        private const val DNS = "1.1.1.1"
        private const val NOTIFICATION_ID = 5401

        /// Фирменный «ржавый» цвет иконки (Palette.rust из app_theme.dart).
        private const val COLOR_RUST = 0xFF8B6F47.toInt()

        private val GEOIP = Pattern.compile("geoip:|(?:ext|ext-ip):geoip\\.dat:")
        private val GEOSITE = Pattern.compile("geosite:|(?:ext|ext-domain|ext-site):geosite\\.dat:")

        private val CORE = Executors.newSingleThreadExecutor()

        @Volatile private var state = "idle"
        @Volatile private var activeName: String? = null
        @Volatile private var lastError: String? = null
        @Volatile private var activeService: JkhVpnService? = null
        @Volatile private var protectorRegistered = false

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

        /// Перед системным запросом разрешения на VPN: прошлую ошибку не
        /// показываем, иначе опрос статуса вернёт её во время диалога.
        @Synchronized
        fun resetError() {
            if (state == "idle") lastError = null
        }

        /// Пользователь отклонил системный запрос разрешения на VPN. Без этого
        /// статус навсегда остался бы «connecting», а кнопка — заблокированной.
        @Synchronized
        fun refuse(reason: String) {
            state = "idle"
            lastError = reason
            onConnect = null
            pending = null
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

    // Уведомление в шторке: сервер, скорость, кнопка «Отключить».
    private val notifier = Handler(Looper.getMainLooper())
    private var ticking = false
    private var noticeTitle: String? = null
    private var speedAt = 0L
    private var speedRx = 0L
    private var speedTx = 0L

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
            noticeTitle = options.optString("name").ifEmpty { null }
            // Сразу уходим во foreground: так система не убьёт службу во время
            // старта Xray, а пользователь видит, что происходит.
            startForegroundNotice("Подключение…")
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
            // Маршрутизация отдельных приложений. В режиме «только выбранные»
            // разрешающий список смешивать с запрещающим нельзя, а трафику
            // самого Xray нужен обход туннеля (не все его сокеты protect()-нуты,
            // иначе получился бы цикл TUN→Xray→TUN). Поэтому запрещаем всем,
            // кроме выбранных: выбранные идут через VPN, остальные (включая
            // наш процесс) — напрямую.
            val splitMode = options.optString("splitMode", "off")
            val splitApps = options.optJSONArray("splitApps") ?: JSONArray()
            // Только Android-приложения; наш собственный пакет исключаем всегда.
            val selected = (0 until splitApps.length())
                .map { splitApps.optString(it) }
                .filter { it.isNotEmpty() && it != packageName }
            try {
                builder.addDisallowedApplication(packageName)
            } catch (e: PackageManager.NameNotFoundException) {
                throw IOException("Не удалось настроить сеть Jkh.")
            }
            if (splitMode == "only" && selected.isNotEmpty()) {
                val allow = selected.toSet()
                for (app in packageManager.getInstalledApplications(0)) {
                    val pkg = app.packageName
                    if (pkg == packageName || pkg in allow) continue
                    try {
                        builder.addDisallowedApplication(pkg)
                    } catch (e: PackageManager.NameNotFoundException) {
                        // Приложение удалили — просто пропускаем.
                    }
                }
            } else if (splitMode == "except") {
                for (pkg in selected) {
                    try {
                        builder.addDisallowedApplication(pkg)
                    } catch (e: PackageManager.NameNotFoundException) {
                        // Приложение удалили — просто пропускаем.
                    }
                }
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
            // Геофайлы провайдера (профиль маршрутизации Happ/Incy): если
            // приложение их скачало, берём этот каталог вместо общих баз.
            val providerGeo = options.optString("assetDir", "")
            val providerDir = if (providerGeo.isNotEmpty()) File(providerGeo) else null
            val hasProviderGeo = providerDir != null &&
                File(providerDir, "geosite.dat").isFile &&
                File(providerDir, "geoip.dat").isFile
            val needsGeoIp = GEOIP.matcher(profile).find()
            val needsGeoSite = GEOSITE.matcher(profile).find()
            if (hasProviderGeo) {
                env.put("xray.location.asset", providerDir!!.absolutePath)
            } else if (needsGeoIp || needsGeoSite) {
                if (needsGeoIp) copyGeoData(geodata, "geoip.dat")
                if (needsGeoSite) copyGeoData(geodata, "geosite.dat")
                env.put("xray.location.asset", geodata.absolutePath)
            }
            config.put("env", env)
            invoke("runXray", JSONObject().put("xrayJson", config.toString()))
            coreRunning = true
            activeName = options.getString("name")
            finishStart(null)
            // Обновляем текст сразу (не ждём тик) и запускаем показ скорости.
            getSystemService(NotificationManager::class.java)
                .notify(NOTIFICATION_ID, buildNotification(null))
            startTicker()
        } catch (e: Exception) {
            val reason = e.message ?: "Не удалось запустить Xray на Android."
            cleanup()
            finishStart(reason)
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

    private fun invoke(method: String, payload: JSONObject?) {
        val request = JSONObject().put("apiVersion", 3).put("method", method)
        if (payload != null) request.put("payload", payload)
        val response = JSONObject(LibXray.invoke(request.toString()))
        if (!response.optBoolean("success")) throw IOException("Xray не принял конфигурацию сервера.")
    }

    private fun cleanup() {
        stopTicker()
        noticeTitle = null
        // Убираем уведомление из шторки вместе с остановкой службы.
        try { stopForeground(Service.STOP_FOREGROUND_REMOVE) } catch (e: Exception) { }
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
    }

    private fun shutdown(error: String?) {
        cleanup()
        finishStop(error)
        stopSelf()
    }

    /// Показывает службу в шторке (иначе Android может убить её в любой момент
    /// и пользователь не видит ни иконки, ни кнопки «Отключить»).
    private fun startForegroundNotice(connectingText: String?) {
        val notification = buildNotification(connectingText)
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun startTicker() {
        speedAt = 0
        ticking = true
        notifier.removeCallbacks(tick)
        notifier.post(tick)
    }

    private fun stopTicker() {
        ticking = false
        notifier.removeCallbacks(tick)
    }

    private val tick = object : Runnable {
        override fun run() {
            if (!ticking) return
            getSystemService(NotificationManager::class.java)
                .notify(NOTIFICATION_ID, buildNotification(null))
            notifier.postDelayed(this, 2000)
        }
    }

    private fun buildNotification(connectingText: String?): Notification {
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(
                NotificationChannel("jkh-vpn", "VPN Jkh", NotificationManager.IMPORTANCE_LOW)
                    .apply {
                        description = "Состояние подключения VPN"
                        setShowBadge(false)
                    },
            )
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this, 1, Intent(this, JkhVpnService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val text = when {
            connectingText != null -> connectingText
            state == "connected" -> speedLine()
            else -> "Подключение…"
        }
        val builder = Notification.Builder(this, "jkh-vpn")
            .setSmallIcon(R.drawable.ic_stat_jkh)
            .setContentTitle(noticeTitle ?: "Jkh VPN")
            .setContentText(text)
            .setSubText("Jkh VPN")
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setColor(COLOR_RUST)
            .addAction(Notification.Action.Builder(null, "Отключить", stop).build())
        if (Build.VERSION.SDK_INT >= 31) {
            builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        }
        return builder.build()
    }

    /// Скорость по счётчикам трафика процесса: Xray работает в нём же.
    private fun speedLine(): String {
        val uid = Process.myUid()
        val rx = TrafficStats.getUidRxBytes(uid)
        val tx = TrafficStats.getUidTxBytes(uid)
        if (rx < 0 || tx < 0) return ""
        val now = SystemClock.elapsedRealtime()
        var down = 0.0
        var up = 0.0
        if (speedAt > 0 && now > speedAt && rx >= speedRx && tx >= speedTx) {
            val seconds = (now - speedAt) / 1000.0
            down = (rx - speedRx) / seconds
            up = (tx - speedTx) / seconds
        }
        speedAt = now
        speedRx = rx
        speedTx = tx
        return "↓ ${formatSpeed(down)} · ↑ ${formatSpeed(up)}"
    }

    private fun formatSpeed(bps: Double): String = when {
        bps >= 1024 * 1024 -> String.format(Locale.ROOT, "%.1f МБ/с", bps / (1024 * 1024))
        bps >= 1024 -> "${Math.round(bps / 1024)} КБ/с"
        else -> "${Math.round(bps)} Б/с"
    }

    override fun onRevoke() {
        CORE.execute { shutdown("Android отозвал разрешение VPN.") }
    }

    override fun onDestroy() {
        CORE.execute { if (tun != null) shutdown("Системная служба VPN остановлена.") }
        super.onDestroy()
    }
}
