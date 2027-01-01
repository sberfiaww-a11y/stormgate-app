package app.stormgate.client

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ServiceInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.PowerManager
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.SystemProxyStatus
import java.net.InetAddress
import java.net.ServerSocket
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Туннель. Живёт отдельно от экрана: приложение можно закрыть, а соединение продолжит работать, пока видно уведомление.
 *
 * Всё, что касается ядра, выполняется в одном рабочем потоке по очереди. Поэтому запуск и остановка не пересекаются,
 * а главный поток никогда не ждёт.
 */
class TunnelService : VpnService(), CommandServerHandler {
    private lateinit var worker: ExecutorService
    private lateinit var network: NetworkWatch
    private lateinit var stored: SecretFile
    private var core: CommandServer? = null
    private var tunnel: ParcelFileDescriptor? = null
    private val shuttingDown = AtomicBoolean(false)
    private val optOutRequested = AtomicBoolean(false)

    /** Безопасный запуск задачи в рабочем потоке: не падает, если служба уже закрывается. */
    private fun runWorker(task: () -> Unit) {
        if (!worker.isShutdown) runCatching { worker.execute(task) }
    }

    /** Во сне система почти не даёт сети. Ядро на это время замолкает, а после пробуждения обновляет соединения. */
    private val idle = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val asleep = getSystemService(PowerManager::class.java).isDeviceIdleMode
            runWorker { core?.let { if (asleep) it.pause() else it.wake() } }
        }
    }

    override fun onCreate() {
        super.onCreate()
        worker = Executors.newSingleThreadExecutor { Thread(it, "stormgate-core") }
        network = NetworkWatch(this)
        stored = SecretFile(this, PLAN_FILE)
        Tunnel.redraw = ::redraw
        val asleep = IntentFilter(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(idle, asleep, RECEIVER_NOT_EXPORTED)
        } else {
            registerReceiver(idle, asleep)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Система ждёт уведомление сразу, ещё до того, как станет ясно, есть ли что запускать.
        enterForeground()
        when (intent?.action) {
            ACTION_STOP -> {
                close(null)
                return START_NOT_STICKY
            }
            ACTION_START -> Tunnel.plan?.let(::open) ?: close(null)
            // Respect the durable opt-out even for an OS always-on request:
            // a failed/deleted or signed-out account plan must never revive.
            SERVICE_INTERFACE -> if (wanted(this)) open(null) else close(null)
            // Процесс завершила система. Восстанавливаем соединение, только если его не выключал сам клиент.
            else -> if (wanted(this)) open(null) else close(null)
        }
        return START_STICKY
    }

    private fun open(given: Plan?) {
        if (shuttingDown.get()) return
        Tunnel.set(Phase.connecting, given)
        runWorker {
            if (shuttingDown.get()) return@runWorker
            try {
                val plan = given ?: run {
                    val restored = Plan.decode(stored.read())
                    if (restored == null) {
                        forget(this)
                        return@runWorker close(null)
                    }
                    val port = freePort()
                    try {
                        restored.onPort(port)
                    } catch (badPlan: Exception) {
                        // Never leave an incompatible recovery configuration to
                        // crash every sticky restart.
                        runCatching { forget(this) }
                        throw badPlan
                    }
                }
                if (prepare(this) != null) return@runWorker close("permission")
                // Без сохранённой копии соединение работает, система лишь не сможет восстановить его сама.
                val saved = if (given == null) true else runCatching { stored.write(given.encode()) }.onFailure {
                    // Do not leave the previous account/route as the recovery plan.
                    runCatching { stored.delete() }
                    Tunnel.log("Recovery plan was not saved")
                }.isSuccess
                Core.setup(this)
                network.start()
                val server = core ?: CommandServer(this, CorePlatform(this, network)).also { core = it }
                try {
                    if (shuttingDown.get()) return@runWorker
                    server.startOrReloadService(plan.config, OverrideOptions())
                } finally {
                    Core.forgetConfig(this)
                }
                Tunnel.onMain {
                    // Stop may have been tapped on the ongoing notification while start was
                    // completing. Never publish ON or revive the persisted opt-in after Stop.
                    if (!shuttingDown.get()) {
                        setWanted(this, saved)
                        Tunnel.set(Phase.on, plan)
                    }
                }
            } catch (error: Exception) {
                Tunnel.log("Ядро: ${error.message}")
                close("coreFailed")
            }
        }
    }

    /** Закрывает туннель и службу. [failure] называет причину, если об этом не просил клиент. */
    private fun close(failure: String?) {
        // Respect explicit Stop, revoked consent, and a denied VPN permission
        // even if the worker is already closing due to another error.
        val disableRecovery = failure == null || failure == "revoked" || failure == "permission"
        if (disableRecovery) optOutRequested.set(true)
        val first = shuttingDown.compareAndSet(false, true)
        if (disableRecovery) setWanted(this, false)
        if (!first) {
            // Stop can be requested while an earlier error is already closing.
            // The worker may have reached its last step, so persist here too.
            if (disableRecovery && !persistWantedOff(this)) Tunnel.log("Recovery opt-out was not saved")
            return
        }
        Tunnel.set(Phase.stopping)
        runWorker {
            // Адаптер закрывается первым: трафик сразу возвращается в обычную сеть и не ждёт остановки ядра.
            runCatching { tunnel?.close() }
            tunnel = null
            network.stop()
            core?.let { running ->
                runCatching { running.closeService() }.onFailure { Tunnel.log("Ядро: ${it.message}") }
                runCatching { running.close() }
            }
            core = null
            // The notification owns a Stop path too: it has no Dart callback.
            // Commit the opt-out after the queued writer and before completion.
            // On storage failure close the live tunnel but report the failure.
            val optedOut = !optOutRequested.get() || persistWantedOff(this)
            if (!optedOut) Tunnel.log("Recovery opt-out was not saved")
            Tunnel.onMain {
                Tunnel.set(Phase.off, failure = if (optedOut) failure else "coreFailed")
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
    }

    /** Другая программа включила свою VPN или клиент отозвал разрешение в настройках. */
    override fun onRevoke() = close("revoked")

    override fun onDestroy() {
        shuttingDown.set(true)
        runCatching { unregisterReceiver(idle) }
        Tunnel.redraw = null
        runWorker {
            // Обычно здесь уже пусто. Но если службу снимает сама система, адаптер не должен остаться открытым.
            runCatching { tunnel?.close() }
            runCatching { core?.close() }
            network.release()
            Tunnel.onMain {
                // If Android destroyed this service while its activity is still alive,
                // do not leave a stale confirmed state in Flutter. A replacement service
                // owns its own redraw callback and must not be overwritten by late cleanup.
                if (Tunnel.redraw == null && Tunnel.phase != Phase.off) Tunnel.set(Phase.off, failure = "coreFailed")
            }
        }
        worker.shutdown()
        super.onDestroy()
    }

    /** Новый адаптер открывается раньше, чем закрывается прежний: при смене настроек трафик не выходит наружу. */
    fun adopt(next: ParcelFileDescriptor): Int {
        val previous = tunnel
        tunnel = next
        runCatching { previous?.close() }
        return next.fd
    }

    // ---------------- обращения ядра ----------------
    override fun serviceStop() = close("coreFailed")
    override fun serviceReload() = Unit
    override fun getSystemProxyStatus() = SystemProxyStatus()
    override fun setSystemProxyEnabled(enabled: Boolean) = Unit
    override fun triggerNativeCrash() = Unit
    override fun writeDebugMessage(message: String) = Tunnel.log(message)
    override fun connectSSHAgent() = -1

    // ---------------- уведомление ----------------
    private fun enterForeground() {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            // Повторное создание обновляет только название: оно меняется вместе с языком.
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, label("channel", R.string.channel), NotificationManager.IMPORTANCE_LOW).apply { setShowBadge(false) },
            )
        }
        val notification = notification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION, notification)
        }
    }

    private fun redraw() {
        if (Tunnel.phase == Phase.on || Tunnel.phase == Phase.connecting || Tunnel.phase == Phase.stopping) {
            getSystemService(NotificationManager::class.java).notify(NOTIFICATION, notification())
        }
    }

    private fun notification(): Notification {
        val on = Tunnel.phase == Phase.on
        val confirmed = on && Tunnel.routeVerified
        val stop = PendingIntent.getService(
            this, 1, Intent(this, TunnelService::class.java).setAction(ACTION_STOP), PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION") // каналов до Android 8 нет
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        return builder
            .setSmallIcon(R.drawable.ic_mark)
            .setColor(getColor(R.color.ice))
            .setContentTitle(when (Tunnel.phase) {
                Phase.on -> label("on", R.string.on)
                Phase.stopping -> label("stopping", R.string.stopping)
                else -> label("connecting", R.string.connecting)
            })
            .setContentText(Tunnel.plan?.title.orEmpty())
            .setContentIntent(screen())
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(confirmed)
            .setUsesChronometer(confirmed)
            .setWhen(if (confirmed) Tunnel.since else 0L)
            .setCategory(Notification.CATEGORY_SERVICE)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(Notification.Action.Builder(null, label("disconnect", R.string.disconnect), stop).build())
            .build()
    }

    private fun label(name: String, fallback: Int) = Tunnel.labels[name]?.takeIf { it.isNotEmpty() } ?: getString(fallback)

    fun screen(): PendingIntent = PendingIntent.getActivity(
        this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP), PendingIntent.FLAG_IMMUTABLE,
    )

    companion object {
        private const val ACTION_START = "app.stormgate.client.START"
        private const val ACTION_STOP = "app.stormgate.client.STOP"
        private const val CHANNEL = "tunnel"
        private const val NOTIFICATION = 1
        private const val PLAN_FILE = "plan.bin"
        private const val STATE = "tunnel"
        private const val WANTED = "wanted"

        fun start(context: Context, plan: Plan) {
            Tunnel.set(Phase.connecting, plan)
            val intent = Intent(context, TunnelService::class.java).setAction(ACTION_START)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent) else context.startService(intent)
        }

        /** [done] вызывается, когда туннель действительно закрыт: до этого новое соединение начинать нельзя. */
        fun stop(context: Context, done: (Boolean) -> Unit) {
            // Always close a running tunnel even if disk persistence fails.
            // Confirm the opt-out after native cleanup, not before a worker
            // finishing an earlier start could re-enable it.
            setWanted(context, false)
            fun finished() = done(persistWantedOff(context))
            if (Tunnel.phase == Phase.off) return finished()
            context.startService(Intent(context, TunnelService::class.java).setAction(ACTION_STOP))
            Tunnel.whenOff { finished() }
        }

        /** Main-thread transaction after the core acknowledges a selector write.
         * The initial writer finishes before Phase.on; explicit Stop/Forget and this transaction
         * run on the main thread. Never allow a stale session to replace a new plan.
         */
        fun rememberSelection(context: Context, port: Int?, secret: String?, since: Long?,
                              group: String?, tag: String?, title: String?): Boolean {
            val current = Tunnel.plan ?: return false
            if (Tunnel.phase != Phase.on || current.port != port || current.secret != secret ||
                Tunnel.since != since || group == null || tag == null || title == null) return false
            val next = current.withSelection(group, tag, title) ?: return false
            val file = SecretFile(context, PLAN_FILE)
            return try {
                file.write(next.encode())
                setWanted(context, true)
                Tunnel.remember(next)
                true
            } catch (_: Exception) {
                // The live selector was acknowledged, but a stale recovery plan could restore
                // a different country. Disable restoration instead of retaining that stale plan.
                setWanted(context, false)
                runCatching { file.delete() }
                false
            }
        }

        fun forget(context: Context) {
            val disabled = state(context).edit().putBoolean(WANTED, false).commit()
            SecretFile(context, PLAN_FILE).delete()
            check(disabled) { "Recovery opt-out was not saved" }
        }

        private fun state(context: Context) = context.getSharedPreferences(STATE, Context.MODE_PRIVATE)
        private fun wanted(context: Context) = state(context).getBoolean(WANTED, false)
        private fun setWanted(context: Context, value: Boolean) = state(context).edit().putBoolean(WANTED, value).apply()
        private fun persistWantedOff(context: Context): Boolean = runCatching {
            state(context).edit().putBoolean(WANTED, false).commit()
        }.getOrDefault(false)

        private fun freePort() = ServerSocket(0, 1, InetAddress.getByName("127.0.0.1")).use { it.localPort }
    }
}
