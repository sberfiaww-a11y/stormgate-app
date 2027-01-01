package app.stormgate.client

import android.Manifest
import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors

/** Экран. Передаёт команды службе и её события интерфейсу, сам туннелем не управляет. */
class MainActivity : FlutterActivity() {
    private val background = Executors.newFixedThreadPool(8)
    private var permission: MethodChannel.Result? = null
    private var events: EventChannel.EventSink? = null
    // An intent may arrive while Flutter is still restoring the account.
    // EventChannel readiness alone does not mean the Dart link consumer is ready.
    private var pendingLink: String? = null
    private var linksReady = false
    private val relay: (Map<String, Any?>) -> Unit = { events?.success(it) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pendingLink = takeLink() ?: pendingLink
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "stormgate/engine").setMethodCallHandler(::handle)
        EventChannel(messenger, "stormgate/events").setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, sink: EventChannel.EventSink) {
                events = sink
                Tunnel.listener = relay
                flushLink()
            }

            override fun onCancel(arguments: Any?) {
                events = null
                linksReady = false
                leave()
            }
        })
    }

    override fun onDestroy() {
        events = null
        leave()
        background.shutdown()
        super.onDestroy()
    }

    /** Новый экран может открыться раньше, чем система закроет прежний: его подписку не снимаем. */
    private fun leave() {
        if (Tunnel.listener === relay) Tunnel.listener = null
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        takeLink()?.let { pendingLink = it }
        flushLink()
    }

    private fun flushLink() {
        val sink = events ?: return
        if (!linksReady) return
        val link = pendingLink ?: return
        pendingLink = null
        sink.success(mapOf("type" to "link", "url" to link))
    }

    // The controller subscribes to engine.links before it calls this method.
    // Only the latest pending code is useful; the earlier code was superseded.
    private fun initialLink(): String? {
        pendingLink = takeLink() ?: pendingLink
        val link = pendingLink
        pendingLink = null
        linksReady = true
        return link
    }

    /**
     * Ссылка отдаётся один раз: после поворота экрана или возврата тот же код не должен сработать снова. Из списка недавних
     * система открывает приложение с тем же намерением, поэтому такой запуск ссылкой не считается.
     */
    private fun takeLink(): String? {
        val link = intent?.takeIf {
            it.action == Intent.ACTION_VIEW && (it.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY) == 0
        }?.data?.takeIf { uri ->
            uri.scheme.equals("stormgate", ignoreCase = true) &&
                uri.host.equals("auth", ignoreCase = true) &&
                runCatching { uri.getQueryParameter("code")?.trim()?.uppercase()?.matches(Regex("[ACDEFGHJKMNPQRTUVWXY23456789]{6}")) == true }.getOrDefault(false)
        }?.toString()
        intent?.data = null
        return link
    }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "device" -> result.success(device())
            "link" -> result.success(initialLink())
            "attach" -> result.success(if (Tunnel.phase == Phase.off) null else Tunnel.snapshot())
            "prepare" -> prepare(result)
            "start" -> {
                val plan = Plan(
                    config = call.argument<String>("config")!!,
                    title = call.argument<String>("title")!!,
                    port = call.argument<Int>("port")!!,
                    secret = call.argument<String>("secret")!!,
                    configurationRevision = call.argument<String>("configurationRevision")
                        ?.takeIf { it.matches(Regex("[a-f0-9]{64}")) },
                )
                try {
                    TunnelService.start(this, plan)
                    result.success(null)
                } catch (error: RuntimeException) { // система не дала запустить службу
                    Tunnel.set(Phase.off)
                    result.error("coreFailed", error.javaClass.simpleName, null)
                }
            }
            "stop" -> try {
                TunnelService.stop(this) { saved ->
                    if (saved) result.success(null)
                    else result.error("coreFailed", "Recovery opt-out was not saved", null)
                }
            } catch (error: Exception) {
                result.error("coreFailed", "Unable to stop recovery", null)
            }
            "rememberSelection" -> result.success(TunnelService.rememberSelection(this,
                call.argument<Int>("port"), call.argument<String>("secret"), call.argument<Long>("sessionStart"),
                call.argument<String>("group"), call.argument<String>("tag"), call.argument<String>("title")))
            "describe" -> {
                val labels = LABELS.associateWith { call.argument<String>(it).orEmpty() }
                // Dart may have obtained evidence before the service restarted. Only accept
                // a status for this particular native session; the fallback claims no success.
                val sameSession = Tunnel.phase == Phase.on &&
                    call.argument<String>("state") == "on" &&
                    call.argument<String>("sessionStart")?.toLongOrNull() == Tunnel.since
                val sameNetwork = sameSession &&
                    call.argument<String>("networkRevision")?.toLongOrNull() == Tunnel.networkRevision
                val claimsVerified = call.argument<String>("route") == "verified"
                val checkedAt = call.argument<String>("routeCheckedAt")?.toLongOrNull()
                val age = checkedAt?.let { System.currentTimeMillis() - it }
                val fresh = sameNetwork && claimsVerified && age != null && age in 0L until 120_000L
                val safeLabels = if (sameNetwork && (!claimsVerified || fresh)) labels else labels - "on"
                Tunnel.describe(safeLabels, if (fresh) checkedAt!! + 120_000L else null)
                if (sameSession || Tunnel.phase != Phase.on) {
                    Tunnel.rename(call.argument<String>("title").orEmpty())
                } else {
                    // A late description must not relabel a newly running native plan.
                    Tunnel.redraw?.invoke()
                }
                result.success(null)
            }
            "reach" -> reach(call.argument<String>("host")!!, call.argument<Int>("port")!!, call.argument<Int>("timeout")!!, result)
            "open" -> {
                val uri = runCatching { Uri.parse(call.argument<String>("url").orEmpty()) }.getOrNull()
                if (uri != null && uri.scheme?.lowercase() in setOf("https", "tg")) {
                    open(Intent(Intent.ACTION_VIEW, uri))
                }
                result.success(null)
            }
            "export" -> {
                val text = Intent(Intent.ACTION_SEND).setType("text/plain")
                    .putExtra(Intent.EXTRA_SUBJECT, call.argument<String>("name"))
                    .putExtra(Intent.EXTRA_TEXT, call.argument<String>("text"))
                open(Intent.createChooser(text, null))
                result.success(null)
            }
            "forget" -> try {
                TunnelService.forget(this)
                result.success(null)
            } catch (error: Exception) {
                result.error("coreFailed", "Unable to remove recovery plan", null)
            }
            else -> result.notImplemented()
        }
    }

    private fun open(intent: Intent) {
        try {
            startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: ActivityNotFoundException) {
            // На устройстве нет программы для такой ссылки.
        }
    }

    // ---------------- разрешения ----------------
    private fun prepare(result: MethodChannel.Result) {
        // Без уведомлений туннель работает, поэтому ответа не ждём и повторно не спрашиваем: это решает система.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS)
        }
        val question = VpnService.prepare(this) ?: return result.success(true)
        permission?.success(false)
        permission = result
        @Suppress("DEPRECATION") // замена требует другого базового класса экрана
        startActivityForResult(question, VPN)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == VPN) {
            permission?.success(resultCode == RESULT_OK)
            permission = null
            return
        }
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }

    // ---------------- устройство ----------------
    private fun device() = mapOf(
        "id" to fingerprint(),
        "version" to Build.VERSION.RELEASE,
        "model" to if (Build.MODEL.startsWith(Build.MANUFACTURER, ignoreCase = true)) Build.MODEL else "${Build.MANUFACTURER} ${Build.MODEL}",
        "dir" to filesDir.path,
    )

    /** Номер, который Android выдаёт только этому приложению. Наружу уходит его необратимый отпечаток. */
    @SuppressLint("HardwareIds")
    private fun fingerprint(): String {
        val given = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID)
        val source = given?.takeIf { it.isNotEmpty() } ?: getSharedPreferences("device", MODE_PRIVATE).run {
            getString("id", null) ?: UUID.randomUUID().toString().also { edit().putString("id", it).apply() }
        }
        val digest = MessageDigest.getInstance("SHA-256").digest("stormgate:$source".toByteArray())
        return digest.take(16).joinToString("") { "%02x".format(it) }
    }

    private fun reach(host: String, port: Int, timeout: Int, result: MethodChannel.Result) = background.execute {
        val delay = try {
            Socket().use { socket ->
                val address = InetSocketAddress(host, port)
                val started = System.nanoTime()
                socket.connect(address, timeout)
                ((System.nanoTime() - started) / 1_000_000).toInt().coerceAtLeast(1)
            }
        } catch (_: IOException) {
            null
        } catch (_: IllegalArgumentException) {
            null
        }
        Tunnel.onMain { result.success(delay) }
    }

    private companion object {
        const val VPN = 1
        const val NOTIFICATIONS = 2
        val LABELS = listOf("on", "connecting", "stopping", "disconnect", "channel")
    }
}
